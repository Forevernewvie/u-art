import fs from 'node:fs';
import { pathToFileURL } from 'node:url';
import express from 'express';
import mongoose from 'mongoose';
import cors from 'cors';

export const app = express();
app.disable('x-powered-by');

const allowedOrigins = (process.env.CORS_ORIGIN || '')
  .split(',')
  .map((s) => s.trim())
  .filter(Boolean);

app.use(
  cors({
    origin: allowedOrigins.length > 0 ? allowedOrigins : '*',
    methods: ['GET', 'HEAD', 'OPTIONS'],
  }),
);

// Baseline security headers for API responses
app.use((_req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('X-DNS-Prefetch-Control', 'off');
  next();
});

const MONGO_URI = (process.env.MONGO_URI || '').trim();
const MONGO_DB_NAME = (process.env.MONGO_DB_NAME || 'uart').trim();
const BASE_RETRY_DELAY_MS = 5000;
const MAX_RETRY_DELAY_MS = 60000;
const MAX_QUERY_LEN = 120;
const MAX_BATCH_IDS = 100;
const MAX_LIMIT = 500;
const DEFAULT_LIMIT = 500;
const QUERY_TIMEOUT_MS = 5000;
const STALE_DATA_HOURS = 18;
const CONTROL_CHAR_RE = /[\x00-\x1f\x7f\ufffd]/;
const DATE_RE = /^\d{4}\.\d{2}\.\d{2}$/;
const PERF_ID_RE = /^[A-Za-z0-9._-]{1,128}$/;
const VALID_STATES = new Set(['공연예정', '공연중', '공연완료', '매진', '공연취소']);

let retryTimer = null;
let retryAttempt = 0;
let isConnecting = false;
let isShuttingDown = false;

function sanitizeLog(value) {
  return String(value ?? '')
    .replace(/mongodb(\+srv)?:\/\/[^\s'"]+/gi, 'mongodb$1://[REDACTED]')
    .replace(/[\r\n]+/g, ' ')
    .slice(0, 500);
}

export function escapeRegex(value) {
  if (typeof value !== 'string') return '';
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function asNonEmptyString(value) {
  if (typeof value !== 'string') return '';
  return value.trim();
}

function isValidCalendarDate(value) {
  if (!DATE_RE.test(value)) return false;
  const [y, m, d] = value.split('.').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  return (
    dt.getUTCFullYear() === y &&
    dt.getUTCMonth() === m - 1 &&
    dt.getUTCDate() === d
  );
}

export function buildPerformanceFilter(query = {}) {
  const filter = {};
  const genre = asNonEmptyString(query.genre);
  const venue = asNonEmptyString(query.venue);
  const district = asNonEmptyString(query.district);
  const state = asNonEmptyString(query.state);
  const q = asNonEmptyString(query.q);
  const stdate = asNonEmptyString(query.stdate);
  const eddate = asNonEmptyString(query.eddate);

  if (genre && genre !== '전체' && !CONTROL_CHAR_RE.test(genre)) {
    filter.genre = { $regex: escapeRegex(genre.slice(0, MAX_QUERY_LEN)), $options: 'i' };
  }

  if (venue && !CONTROL_CHAR_RE.test(venue)) {
    filter.venue = { $regex: escapeRegex(venue.slice(0, MAX_QUERY_LEN)), $options: 'i' };
  }

  if (district && district !== '전체' && !CONTROL_CHAR_RE.test(district)) {
    filter.district = {
      $regex: escapeRegex(district.slice(0, MAX_QUERY_LEN)),
      $options: 'i',
    };
  }

  if (state && VALID_STATES.has(state)) {
    filter.state = state;
  }

  if (q && !CONTROL_CHAR_RE.test(q)) {
    const escapedQuery = escapeRegex(q.slice(0, MAX_QUERY_LEN));
    filter.$or = [
      { title: { $regex: escapedQuery, $options: 'i' } },
      { venue: { $regex: escapedQuery, $options: 'i' } },
    ];
  }

  const hasValidStart = stdate && isValidCalendarDate(stdate);
  const hasValidEnd = eddate && isValidCalendarDate(eddate);
  if (hasValidStart) {
    filter.endDate = { $gte: stdate };
  }
  if (hasValidEnd) {
    filter.startDate = { $lte: eddate };
  }

  return filter;
}

function parsePerformanceQuery(query = {}) {
  if (query.ids !== undefined) {
    if (typeof query.ids !== 'string') {
      return { error: 'Invalid query parameter: ids' };
    }
    if (CONTROL_CHAR_RE.test(query.ids)) {
      return { error: 'Invalid characters in query parameter: ids' };
    }
    const rawParts = query.ids
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);
    if (rawParts.length === 0) {
      return { error: 'ids parameter must contain at least one id' };
    }
    if (rawParts.length > MAX_BATCH_IDS) {
      return { error: `ids parameter cannot exceed ${MAX_BATCH_IDS} items` };
    }
    const uniqueIds = [...new Set(rawParts)];
    for (const id of uniqueIds) {
      if (!PERF_ID_RE.test(id)) {
        return { error: `Invalid performance id in ids: ${id.slice(0, 32)}` };
      }
    }
    return {
      filter: {
        $or: [
          { id: { $in: uniqueIds } },
          { kopisId: { $in: uniqueIds } },
          { aliases: { $in: uniqueIds } },
        ],
      },
      limit: uniqueIds.length,
      skip: 0,
      error: null,
    };
  }

  const textKeys = ['genre', 'venue', 'district', 'state', 'q', 'stdate', 'eddate'];
  for (const key of textKeys) {
    const val = query[key];
    if (val === undefined) continue;
    if (typeof val !== 'string') {
      return { error: `Invalid query parameter: ${key}` };
    }
    if (CONTROL_CHAR_RE.test(val)) {
      return { error: `Invalid characters in query parameter: ${key}` };
    }
    if (val.length > MAX_QUERY_LEN) {
      return { error: `Query parameter too long: ${key}` };
    }
  }

  const state = asNonEmptyString(query.state);
  if (state && !VALID_STATES.has(state)) {
    return { error: 'Invalid state parameter' };
  }

  const stdate = asNonEmptyString(query.stdate);
  const eddate = asNonEmptyString(query.eddate);
  if (stdate && !isValidCalendarDate(stdate)) {
    return { error: 'Invalid stdate format (expected YYYY.MM.DD)' };
  }
  if (eddate && !isValidCalendarDate(eddate)) {
    return { error: 'Invalid eddate format (expected YYYY.MM.DD)' };
  }
  if (stdate && eddate && stdate > eddate) {
    return { error: 'stdate must be less than or equal to eddate' };
  }

  let limit = DEFAULT_LIMIT;
  if (query.limit !== undefined) {
    if (typeof query.limit !== 'string' || !/^\d+$/.test(query.limit)) {
      return { error: 'Invalid limit parameter' };
    }
    const parsedLimit = Number(query.limit);
    if (parsedLimit < 1 || parsedLimit > MAX_LIMIT) {
      return { error: `limit must be between 1 and ${MAX_LIMIT}` };
    }
    limit = parsedLimit;
  }

  let page = 1;
  if (query.page !== undefined) {
    if (typeof query.page !== 'string' || !/^\d+$/.test(query.page)) {
      return { error: 'Invalid page parameter' };
    }
    const parsedPage = Number(query.page);
    if (parsedPage < 1 || parsedPage > 10000) {
      return { error: 'page must be between 1 and 10000' };
    }
    page = parsedPage;
  }

  return {
    filter: buildPerformanceFilter(query),
    limit,
    skip: (page - 1) * limit,
    error: null,
  };
}

function scheduleReconnect() {
  if (isShuttingDown || retryTimer) return;
  const exp = Math.min(BASE_RETRY_DELAY_MS * 2 ** retryAttempt, MAX_RETRY_DELAY_MS);
  const jitter = Math.floor(Math.random() * 1000);
  retryAttempt += 1;
  retryTimer = setTimeout(() => {
    retryTimer = null;
    connectMongo();
  }, exp + jitter);
  retryTimer.unref?.();
}

mongoose.connection.on('error', (err) => {
  console.error('MongoDB runtime error:', sanitizeLog(err?.message || err));
});
mongoose.connection.on('disconnected', () => {
  if (!isShuttingDown) {
    console.warn('MongoDB disconnected.');
  }
});
mongoose.connection.on('reconnected', () => {
  retryAttempt = 0;
  console.log('MongoDB reconnected.');
});

export function connectMongo() {
  if (isShuttingDown) return Promise.resolve(false);
  if (!MONGO_URI) {
    console.error(
      'MONGO_URI environment variable is not set; skipping MongoDB connection.',
    );
    return Promise.resolve(false);
  }
  if (
    isConnecting ||
    mongoose.connection.readyState === 1 ||
    mongoose.connection.readyState === 2
  ) {
    return Promise.resolve(mongoose.connection.readyState === 1);
  }

  isConnecting = true;
  console.log('Connecting to MongoDB...');
  return mongoose
    .connect(MONGO_URI, {
      dbName: MONGO_DB_NAME,
      serverSelectionTimeoutMS: 10000,
      connectTimeoutMS: 10000,
      socketTimeoutMS: 30000,
      autoIndex: process.env.MONGO_AUTO_INDEX === 'true',
    })
    .then(() => {
      retryAttempt = 0;
      console.log('MongoDB connected successfully.');
      return true;
    })
    .catch((err) => {
      console.error('MongoDB connection error:', sanitizeLog(err?.message || err));
      scheduleReconnect();
      return false;
    })
    .finally(() => {
      isConnecting = false;
    });
}

// Flexible Performance Schema (rich detail fields populated by crawler)
const performanceSchema = new mongoose.Schema(
  {
    id: { type: String, unique: true },
    kopisId: { type: String, sparse: true, index: true },
    aliases: { type: [String], sparse: true, index: true },
    title: { type: String, required: true, index: true },
    normTitle: { type: String, index: true },
    startDate: { type: String, index: true },
    endDate: { type: String, index: true },
    venue: { type: String, index: true },
    posterUrl: String,
    genre: { type: String, index: true },
    price: String,
    cast: String,
    runtime: String,
    timeGuidance: String,
    ageLimit: String,
    state: { type: String, index: true },
    district: { type: String, index: true },
    source: String, // "KOPIS" or "CRAWLED"
    bookingLinks: [{ name: String, url: String }],
    detailImages: [String],
    updatedAt: { type: Date, default: Date.now },
  },
  { strict: false, bufferCommands: false },
);

export const Performance =
  mongoose.models.Performance ||
  mongoose.model('Performance', performanceSchema);

Performance.on('index', (err) => {
  if (err) {
    console.error('Performance index error:', sanitizeLog(err.message));
  }
});

// Liveness probe: returns 200 whenever the Node process is accepting traffic
app.get('/api/live', (_req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  const alive = !isShuttingDown;
  res.status(alive ? 200 : 503).json({
    status: alive ? 'OK' : 'SHUTTING_DOWN',
    timestamp: new Date().toISOString(),
  });
});

// Readiness check: returns 503 when DB disconnected or server is shutting down
app.get('/api/health', async (_req, res) => {
  const states = ['disconnected', 'connected', 'connecting', 'disconnecting'];
  const isHealthy = !isShuttingDown && mongoose.connection.readyState === 1;
  let latestUpdatedAt = null;
  let dataAgeHours = null;
  let dataStale = null;

  if (isHealthy) {
    try {
      const latestDoc = await Performance.findOne({
        updatedAt: { $exists: true },
      })
        .sort({ updatedAt: -1 })
        .select({ updatedAt: 1, _id: 0 })
        .maxTimeMS(QUERY_TIMEOUT_MS)
        .lean();
      const parsed = latestDoc?.updatedAt ? new Date(latestDoc.updatedAt) : null;
      if (parsed && !Number.isNaN(parsed.getTime())) {
        latestUpdatedAt = parsed.toISOString();
        const ageHours = Math.max(0, (Date.now() - parsed.getTime()) / 3600000);
        dataAgeHours = Math.round(ageHours * 10) / 10;
        dataStale = ageHours > STALE_DATA_HOURS;
      } else {
        dataStale = true;
      }
    } catch (err) {
      console.warn('Health freshness probe failed:', sanitizeLog(err?.message || err));
    }
  }

  res.setHeader('Cache-Control', 'no-store');
  res.status(isHealthy ? 200 : 503).json({
    status: isHealthy ? 'OK' : 'DEGRADED',
    timestamp: new Date().toISOString(),
    mongo: states[mongoose.connection.readyState] || 'unknown',
    configured: Boolean(MONGO_URI),
    latestUpdatedAt,
    dataAgeHours,
    dataStale,
  });
});

// List performances with strict safe filtering & bounded pagination
app.get('/api/performances', async (req, res) => {
  if (isShuttingDown || mongoose.connection.readyState !== 1) {
    return res.status(503).json({ error: 'Database unavailable' });
  }
  const { filter, limit, skip, error } = parsePerformanceQuery(req.query);
  if (error) {
    return res.status(400).json({ error });
  }
  const performances = await Performance.find(filter)
    .sort({ startDate: 1, id: 1 })
    .skip(skip)
    .limit(limit)
    .maxTimeMS(QUERY_TIMEOUT_MS)
    .lean();
  res.setHeader('Cache-Control', 'public, max-age=60');
  res.json(performances);
});

// Single performance detail
app.get('/api/performances/:id', async (req, res) => {
  if (isShuttingDown || mongoose.connection.readyState !== 1) {
    return res.status(503).json({ error: 'Database unavailable' });
  }
  const perfId = asNonEmptyString(req.params.id);
  if (!perfId || !PERF_ID_RE.test(perfId)) {
    return res.status(400).json({ error: 'Invalid performance id' });
  }
  const perf = await Performance.findOne({
    $or: [{ id: perfId }, { kopisId: perfId }, { aliases: perfId }],
  })
    .maxTimeMS(QUERY_TIMEOUT_MS)
    .lean();
  if (!perf) {
    return res.status(404).json({ error: 'Performance not found' });
  }
  res.setHeader('Cache-Control', 'public, max-age=60');
  res.json(perf);
});

// JSON 404 for unknown routes/methods
app.use((_req, res) => {
  res.status(404).json({ error: 'Not found' });
});

// Express 5 centralized error handler (preserves 4xx client errors, sanitizes 5xx)
app.use((err, _req, res, next) => {
  if (res.headersSent) {
    return next(err);
  }
  const candidateStatus = err?.statusCode ?? err?.status;
  const isClientError =
    Number.isInteger(candidateStatus) &&
    candidateStatus >= 400 &&
    candidateStatus < 500;
  const isUriError = err instanceof URIError;
  const status = isUriError ? 400 : isClientError ? candidateStatus : 500;

  if (
    err?.name === 'MongoNotConnectedError' ||
    err?.name === 'MongoServerSelectionError' ||
    err?.name === 'MongooseServerSelectionError'
  ) {
    console.warn('MongoDB unavailable during request:', sanitizeLog(err?.message || err));
    return res.status(503).json({ error: 'Database unavailable' });
  }
  if (status >= 500) {
    console.error('Unhandled API error:', sanitizeLog(err?.message || err));
    return res.status(500).json({ error: 'Internal server error' });
  }
  const message =
    status === 413
      ? 'Payload too large'
      : status === 400
        ? 'Bad request'
        : 'Client error';
  return res.status(status).json({ error: message });
});

function parsePort(rawPort) {
  if (rawPort === undefined || rawPort === '') return 3000;
  const parsed = Number(rawPort);
  if (!Number.isInteger(parsed) || parsed < 1 || parsed > 65535) {
    throw new Error(`Invalid PORT environment variable: ${rawPort}`);
  }
  return parsed;
}

function checkIsMainModule() {
  if (!process.argv[1]) return false;
  try {
    return import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
  } catch {
    return import.meta.url === pathToFileURL(process.argv[1]).href;
  }
}

if (checkIsMainModule()) {
  const PORT = parsePort(process.env.PORT);
  connectMongo();
  const server = app.listen(PORT, () => {
    console.log(`U-Art API Server running on port ${PORT}`);
  });
  server.keepAliveTimeout = 65000;
  server.headersTimeout = 66000;
  server.requestTimeout = 30000;
  server.on('error', (err) => {
    console.error('Server listen error:', sanitizeLog(err?.message || err));
    process.exit(1);
  });

  const shutdown = () => {
    if (isShuttingDown) return;
    isShuttingDown = true;
    if (retryTimer) {
      clearTimeout(retryTimer);
      retryTimer = null;
    }
    const forceExit = setTimeout(() => {
      console.error('Forced shutdown after timeout.');
      server.closeAllConnections?.();
      process.exit(1);
    }, 10000);
    forceExit.unref?.();

    server.closeIdleConnections?.();
    server.close(async () => {
      await mongoose.disconnect().catch(() => {});
      clearTimeout(forceExit);
      process.exit(0);
    });
  };
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}
