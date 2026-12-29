import { pathToFileURL } from 'node:url';
import express from 'express';
import mongoose from 'mongoose';
import cors from 'cors';

export const app = express();
app.disable('x-powered-by');
app.use(cors());
app.use(express.json());

const MONGO_URI = process.env.MONGO_URI || '';
const RETRY_DELAY_MS = 5000;
let retryTimer = null;

export function escapeRegex(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function asNonEmptyString(value) {
  if (typeof value !== 'string') return '';
  return value.trim();
}

export function buildPerformanceFilter(query = {}) {
  const filter = {};
  const genre = asNonEmptyString(query.genre);
  const venue = asNonEmptyString(query.venue);
  const district = asNonEmptyString(query.district);
  const q = asNonEmptyString(query.q);
  const stdate = asNonEmptyString(query.stdate);
  const eddate = asNonEmptyString(query.eddate);

  if (genre && genre !== '전체') {
    filter.genre = { $regex: escapeRegex(genre), $options: 'i' };
  }

  if (venue) {
    filter.venue = { $regex: escapeRegex(venue), $options: 'i' };
  }

  if (district && district !== '전체') {
    filter.district = { $regex: escapeRegex(district), $options: 'i' };
  }

  if (q) {
    const escapedQuery = escapeRegex(q);
    filter.$or = [
      { title: { $regex: escapedQuery, $options: 'i' } },
      { venue: { $regex: escapedQuery, $options: 'i' } },
    ];
  }

  if (stdate && eddate) {
    filter.endDate = { $gte: stdate };
    filter.startDate = { $lte: eddate };
  }

  return filter;
}

export function connectMongo() {
  if (!MONGO_URI) {
    console.error(
      'MONGO_URI environment variable is not set; skipping MongoDB connection.',
    );
    return Promise.resolve(false);
  }

  console.log('Connecting to MongoDB...');
  return mongoose
    .connect(MONGO_URI, {
      serverSelectionTimeoutMS: 10000,
    })
    .then(() => {
      console.log('MongoDB connected successfully.');
      return true;
    })
    .catch((err) => {
      console.error('MongoDB connection error:', err.message);
      if (!retryTimer) {
        retryTimer = setTimeout(() => {
          retryTimer = null;
          connectMongo();
        }, RETRY_DELAY_MS);
        retryTimer.unref?.();
      }
      return false;
    });
}

// Flexible Performance Schema (rich detail fields populated by crawler)
const performanceSchema = new mongoose.Schema(
  {
    id: { type: String, unique: true, index: true },
    kopisId: { type: String, sparse: true, index: true },
    title: { type: String, required: true, index: true },
    normTitle: { type: String, index: true },
    startDate: { type: String, index: true },
    endDate: { type: String, index: true },
    venue: { type: String, index: true },
    posterUrl: String,
    genre: String,
    price: String,
    cast: String,
    runtime: String,
    timeGuidance: String,
    ageLimit: String,
    state: String,
    district: String,
    source: String, // "KOPIS" or "CRAWLED"
    bookingLinks: [{ name: String, url: String }],
    detailImages: [String],
    updatedAt: { type: Date, default: Date.now },
  },
  { strict: false },
);

export const Performance =
  mongoose.models.Performance ||
  mongoose.model('Performance', performanceSchema);

// Health check (sanitized: never exposes connection URI or internal error details)
app.get('/api/health', (_req, res) => {
  const states = ['disconnected', 'connected', 'connecting', 'disconnecting'];
  res.json({
    status: 'OK',
    timestamp: new Date().toISOString(),
    mongo: states[mongoose.connection.readyState] || 'unknown',
    configured: Boolean(MONGO_URI),
  });
});

// List performances with optional safe filtering
app.get('/api/performances', async (req, res) => {
  if (mongoose.connection.readyState !== 1) {
    return res.status(503).json({ error: 'Database unavailable' });
  }
  const filter = buildPerformanceFilter(req.query);
  const performances = await Performance.find(filter)
    .sort({ startDate: 1 })
    .lean();
  res.json(performances);
});

// Single performance detail
app.get('/api/performances/:id', async (req, res) => {
  if (mongoose.connection.readyState !== 1) {
    return res.status(503).json({ error: 'Database unavailable' });
  }
  const perfId = asNonEmptyString(req.params.id);
  if (!perfId) {
    return res.status(400).json({ error: 'Invalid performance id' });
  }
  const perf = await Performance.findOne({
    $or: [{ id: perfId }, { kopisId: perfId }],
  }).lean();
  if (!perf) {
    return res.status(404).json({ error: 'Performance not found' });
  }
  res.json(perf);
});

// Express 5 centralized error handler (also handles async route rejections)
app.use((err, _req, res, _next) => {
  console.error('Unhandled API error:', err?.message || err);
  res.status(500).json({ error: 'Internal server error' });
});

const PORT = Number(process.env.PORT) || 3000;
const isMainModule =
  Boolean(process.argv[1]) &&
  import.meta.url === pathToFileURL(process.argv[1]).href;

if (isMainModule) {
  connectMongo();
  const server = app.listen(PORT, () => {
    console.log(`U-Art API Server running on port ${PORT}`);
  });

  const shutdown = () => {
    if (retryTimer) {
      clearTimeout(retryTimer);
      retryTimer = null;
    }
    server.close(async () => {
      await mongoose.disconnect().catch(() => {});
      process.exit(0);
    });
  };
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}
