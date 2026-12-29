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

    withMockedConnectedDb(t, {});
    const up = await request(app).get('/api/health');
    assert.equal(up.status, 200);
    assert.equal(up.body.status, 'OK');
    assert.equal(up.body.mongo, 'connected');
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
