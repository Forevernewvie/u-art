import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import mongoose from 'mongoose';
import request from 'supertest';
import {
  app,
  Performance,
  escapeRegex,
  buildPerformanceFilter,
} from './server.js';

function withMockedConnectedDb(t, { findImpl, findOneImpl }) {
  const originalReadyState = Object.getOwnPropertyDescriptor(
    mongoose.connection,
    'readyState',
  );
  Object.defineProperty(mongoose.connection, 'readyState', {
    configurable: true,
    get: () => 1,
  });

  if (findImpl) {
    t.mock.method(Performance, 'find', findImpl);
  }
  if (findOneImpl) {
    t.mock.method(Performance, 'findOne', findOneImpl);
  }

  t.after(() => {
    if (originalReadyState) {
      Object.defineProperty(
        mongoose.connection,
        'readyState',
        originalReadyState,
      );
    } else {
      delete mongoose.connection.readyState;
    }
  });
}

function makeQueryChain(result) {
  return {
    sort() {
      return this;
    },
    skip() {
      return this;
    },
    limit() {
      return this;
    },
    maxTimeMS() {
      return this;
    },
    lean: async () => result,
  };
}

describe('U-Art Node.js API (ESM / Express 5 / Mongoose 9)', () => {
  test('GET /api/health returns 503 DEGRADED when disconnected and 200 OK when connected', async (t) => {
    const down = await request(app).get('/api/health');
    assert.equal(down.status, 503);
    assert.equal(down.body.status, 'DEGRADED');
    assert.equal(down.body.mongo, 'disconnected');
    assert.equal(down.headers['x-powered-by'], undefined);
    assert.equal(down.headers['x-content-type-options'], 'nosniff');
    assert.equal(down.headers['x-frame-options'], 'DENY');
    assert.equal(down.headers['cache-control'], 'no-store');
    assert.equal(down.body.uriPreview, undefined);

    withMockedConnectedDb(t, {
      findOneImpl: () => ({
        sort() {
          return this;
        },
        select() {
          return this;
        },
        maxTimeMS() {
          return this;
        },
        lean: async () => ({ updatedAt: new Date(Date.now() - 2 * 3600000) }),
      }),
    });
    const up = await request(app).get('/api/health');
    assert.equal(up.status, 200);
    assert.equal(up.body.status, 'OK');
    assert.equal(up.body.mongo, 'connected');
    assert.equal(up.body.dataStale, false);
    assert.ok(up.body.dataAgeHours <= 2.2);
    assert.ok(up.body.latestUpdatedAt);
  });

  test('GET /api/health flags stale (>18h), missing updatedAt, and tolerates probe failure', async (t) => {
    t.mock.method(console, 'warn', () => {});
    const originalReadyState = Object.getOwnPropertyDescriptor(
      mongoose.connection,
      'readyState',
    );
    Object.defineProperty(mongoose.connection, 'readyState', {
      configurable: true,
      get: () => 1,
    });
    t.after(() => {
      if (originalReadyState) {
        Object.defineProperty(mongoose.connection, 'readyState', originalReadyState);
      } else {
        delete mongoose.connection.readyState;
      }
    });

    let mode = 'stale';
    t.mock.method(Performance, 'findOne', () => ({
      sort() {
        return this;
      },
      select() {
        return this;
      },
      maxTimeMS() {
        return this;
      },
      lean: async () => {
        if (mode === 'stale') {
          return { updatedAt: new Date(Date.now() - 24 * 3600000) };
        }
        if (mode === 'missing') {
          return null;
        }
        throw new Error('freshness probe timeout');
      },
    }));

    const stale = await request(app).get('/api/health');
    assert.equal(stale.status, 200);
    assert.equal(stale.body.dataStale, true);
    assert.ok(stale.body.dataAgeHours >= 23.9);

    mode = 'missing';
    const missing = await request(app).get('/api/health');
    assert.equal(missing.status, 200);
    assert.equal(missing.body.dataStale, true);
    assert.equal(missing.body.latestUpdatedAt, null);

    mode = 'error';
    const errRes = await request(app).get('/api/health');
    assert.equal(errRes.status, 200);
    assert.equal(errRes.body.dataStale, null);
  });

  test('GET /api/performances/:id returns 503 when DB is disconnected', async () => {
    const res = await request(app).get('/api/performances/NON_EXISTENT_ID_99999');
    assert.equal(res.status, 503);
    assert.equal(res.body.error, 'Database unavailable');
  });

  test('GET /api/performances returns 503 quickly when DB is disconnected', async () => {
    const res = await request(app)
      .get('/api/performances')
      .query({ genre: '뮤지컬', district: '중구', q: '테스트' });
    assert.equal(res.status, 503);
    assert.equal(res.body.error, 'Database unavailable');
  });

  test('GET /api/live returns 200 OK even when DB is disconnected', async () => {
    const res = await request(app).get('/api/live');
    assert.equal(res.status, 200);
    assert.equal(res.body.status, 'OK');
    assert.equal(res.headers['cache-control'], 'no-store');
  });

  test('GET /api/performances?ids=... performs validated batch lookup across id/kopisId/aliases', async (t) => {
    let capturedFilter;
    let capturedLimit;
    const sampleDocs = [
      { id: 'PF1', title: '공연 1', aliases: ['crawled_old'] },
      { id: 'PF2', title: '공연 2' },
    ];
    withMockedConnectedDb(t, {
      findImpl: (filter) => {
        capturedFilter = filter;
        return {
          sort() {
            return this;
          },
          skip() {
            return this;
          },
          limit(n) {
            capturedLimit = n;
            return this;
          },
          maxTimeMS() {
            return this;
          },
          lean: async () => sampleDocs,
        };
      },
    });

    const ok = await request(app).get(
      '/api/performances?ids=crawled_old,PF2,PF2',
    );
    assert.equal(ok.status, 200);
    assert.equal(ok.body.length, 2);
    assert.equal(capturedLimit, 2);
    assert.deepEqual(capturedFilter.$or, [
      { id: { $in: ['crawled_old', 'PF2'] } },
      { kopisId: { $in: ['crawled_old', 'PF2'] } },
      { aliases: { $in: ['crawled_old', 'PF2'] } },
    ]);

    for (const bad of [
      '/api/performances?ids=',
      '/api/performances?ids=bad%00id',
      '/api/performances?ids=bad/id',
      `/api/performances?ids=${Array.from({ length: 101 }, (_, i) => `PF${i}`).join(',')}`,
    ]) {
      const res = await request(app).get(bad);
      assert.equal(res.status, 400, `Expected 400 for ${bad}`);
    }
  });

  test('GET /api/performances/:id searches aliases as well as id and kopisId', async (t) => {
    let capturedQuery;
    withMockedConnectedDb(t, {
      findOneImpl: (query) => {
        capturedQuery = query;
        return {
          maxTimeMS() {
            return this;
          },
          lean: async () => ({ id: 'PF1', aliases: ['crawled_old'] }),
        };
      },
    });
    const res = await request(app).get('/api/performances/crawled_old');
    assert.equal(res.status, 200);
    assert.equal(res.body.id, 'PF1');
    assert.deepEqual(capturedQuery.$or, [
      { id: 'crawled_old' },
      { kopisId: 'crawled_old' },
      { aliases: 'crawled_old' },
    ]);
  });

  test('GET /api/performances returns sorted filtered records with pagination & maxTimeMS', async (t) => {
    let capturedFilter;
    let capturedSort;
    let capturedSkip;
    let capturedLimit;
    let capturedMaxTime;
    const sampleDocs = [
      {
        id: 'PF305766',
        title: '백설공주 [울산]',
        startDate: '2027.01.02',
        endDate: '2027.01.03',
        venue: '울산문화예술회관',
        price: '전석 20,000원',
        bookingLinks: [{ name: '인터파크', url: 'https://tickets.interpark.com' }],
      },
    ];

    withMockedConnectedDb(t, {
      findImpl: (filter) => {
        capturedFilter = filter;
        return {
          sort(sortObj) {
            capturedSort = sortObj;
            return this;
          },
          skip(n) {
            capturedSkip = n;
            return this;
          },
          limit(n) {
            capturedLimit = n;
            return this;
          },
          maxTimeMS(n) {
            capturedMaxTime = n;
            return this;
          },
          lean: async () => sampleDocs,
        };
      },
    });

    const res = await request(app)
      .get('/api/performances')
      .query({
        genre: '뮤지컬',
        q: '백설(공주)',
        stdate: '2026.12.29',
        eddate: '2027.01.31',
        limit: '10',
        page: '2',
      });

    assert.equal(res.status, 200);
    assert.deepEqual(res.body, sampleDocs);
    assert.deepEqual(capturedSort, { startDate: 1, id: 1 });
    assert.equal(capturedSkip, 10);
    assert.equal(capturedLimit, 10);
    assert.equal(capturedMaxTime, 5000);
    assert.deepEqual(capturedFilter.genre, { $regex: '뮤지컬', $options: 'i' });
    assert.deepEqual(capturedFilter.$or, [
      { title: { $regex: '백설\\(공주\\)', $options: 'i' } },
      { venue: { $regex: '백설\\(공주\\)', $options: 'i' } },
    ]);
    assert.deepEqual(capturedFilter.endDate, { $gte: '2026.12.29' });
    assert.deepEqual(capturedFilter.startDate, { $lte: '2027.01.31' });
  });

  test('GET /api/performances rejects null bytes, array params, long strings, invalid/reversed dates, bad limit', async (t) => {
    withMockedConnectedDb(t, {
      findImpl: () => makeQueryChain([]),
    });

    const badCases = [
      '/api/performances?q=foo%00bar',
      '/api/performances?genre=a%00b',
      '/api/performances?q=a&q=b',
      `/api/performances?q=${'a'.repeat(200)}`,
      '/api/performances?stdate=2026.02.31',
      '/api/performances?stdate=2026-12-29',
      '/api/performances?stdate=2027.02.01&eddate=2027.01.01',
      '/api/performances?limit=0',
      '/api/performances?limit=9999',
      '/api/performances?page=0',
      '/api/performances?state=INVALID',
      '/api/performances?q=%FF%FE',
    ];

    for (const url of badCases) {
      const res = await request(app).get(url);
      assert.equal(res.status, 400, `Expected 400 for ${url}, got ${res.status}`);
      assert.ok(res.body.error);
    }
  });

  test('GET /api/performances/:id validates id format, handles malformed UTF-8 as 400, and returns JSON 404 for unknown routes', async (t) => {
    const sampleDoc = { id: 'PF305766', kopisId: 'PF305766', title: '백설공주 [울산]' };

    withMockedConnectedDb(t, {
      findOneImpl: (query) => ({
        maxTimeMS() {
          return this;
        },
        lean: async () =>
          query.$or.some((clause) => clause.id === 'PF305766') ? sampleDoc : null,
      }),
    });

    assert.equal((await request(app).get('/api/performances/PF305766')).status, 200);
    assert.equal((await request(app).get('/api/performances/MISSING_ID')).status, 404);
    assert.equal((await request(app).get('/api/performances/%20%20')).status, 400);
    assert.equal((await request(app).get('/api/performances/foo%00bar')).status, 400);
    assert.equal((await request(app).get('/api/performances/%E0%A4%A')).status, 400);

    const unknown = await request(app).get('/api/does-not-exist');
    assert.equal(unknown.status, 404);
    assert.deepEqual(unknown.body, { error: 'Not found' });
  });

  test('Express 5 error middleware sanitizes unexpected DB errors as 500 JSON', async (t) => {
    t.mock.method(console, 'error', () => {});
    withMockedConnectedDb(t, {
      findImpl: () => ({
        sort() {
          return this;
        },
        skip() {
          return this;
        },
        limit() {
          return this;
        },
        maxTimeMS() {
          return this;
        },
        lean: async () => {
          throw new Error('secret-mongo-stack-trace');
        },
      }),
    });

    const res = await request(app).get('/api/performances');
    assert.equal(res.status, 500);
    assert.deepEqual(res.body, { error: 'Internal server error' });
  });

  test('escapeRegex neutralizes regex metacharacters', () => {
    assert.equal(
      escapeRegex('a.*+?^${}()|[]\\b'),
      'a\\.\\*\\+\\?\\^\\$\\{\\}\\(\\)\\|\\[\\]\\\\b',
    );
  });

  test('buildPerformanceFilter escapes regex, drops invalid operators, supports one-sided dates', () => {
    const filter = buildPerformanceFilter({
      genre: '전체',
      district: '중구',
      venue: '문예(회관)',
      q: '콘서트.*',
      stdate: { $ne: '' },
      eddate: '2027.01.31',
    });

    assert.equal(filter.genre, undefined);
    assert.deepEqual(filter.district, { $regex: '중구', $options: 'i' });
    assert.deepEqual(filter.venue, { $regex: '문예\\(회관\\)', $options: 'i' });
    assert.deepEqual(filter.$or, [
      { title: { $regex: '콘서트\\.\\*', $options: 'i' } },
      { venue: { $regex: '콘서트\\.\\*', $options: 'i' } },
    ]);
    assert.equal(filter.endDate, undefined);
    assert.deepEqual(filter.startDate, { $lte: '2027.01.31' });
  });
});
