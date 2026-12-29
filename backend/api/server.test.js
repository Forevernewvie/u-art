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

describe('U-Art Node.js API (ESM / Express 5 / Mongoose 9)', () => {
  test('GET /api/health returns sanitized status without leaking URI or X-Powered-By', async () => {
    const res = await request(app).get('/api/health');
    assert.equal(res.status, 200);
    assert.equal(res.body.status, 'OK');
    assert.ok(res.body.timestamp);
    assert.ok(res.body.mongo);
    assert.equal(typeof res.body.configured, 'boolean');
    assert.equal(res.body.uriPreview, undefined);
    assert.equal(res.body.mongoError, undefined);
    assert.equal(res.headers['x-powered-by'], undefined);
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

  test('GET /api/performances returns sorted filtered records end-to-end when DB is connected', async (t) => {
    let capturedFilter;
    let capturedSort;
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
          sort: (sortObj) => {
            capturedSort = sortObj;
            return {
              lean: async () => sampleDocs,
            };
          },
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
      });

    assert.equal(res.status, 200);
    assert.deepEqual(res.body, sampleDocs);
    assert.deepEqual(capturedSort, { startDate: 1 });
    assert.deepEqual(capturedFilter.genre, { $regex: '뮤지컬', $options: 'i' });
    assert.deepEqual(capturedFilter.$or, [
      { title: { $regex: '백설\\(공주\\)', $options: 'i' } },
      { venue: { $regex: '백설\\(공주\\)', $options: 'i' } },
    ]);
    assert.deepEqual(capturedFilter.endDate, { $gte: '2026.12.29' });
    assert.deepEqual(capturedFilter.startDate, { $lte: '2027.01.31' });
  });

  test('GET /api/performances/:id returns 200 for hit and 404 for miss', async (t) => {
    const sampleDoc = {
      id: 'PF305766',
      kopisId: 'PF305766',
      title: '백설공주 [울산]',
      price: '전석 20,000원',
      cast: '홍길동',
      runtime: '60분',
      detailImages: ['https://kopis.or.kr/upload/detail.jpg'],
      bookingLinks: [{ name: '인터파크', url: 'https://tickets.interpark.com' }],
    };

    withMockedConnectedDb(t, {
      findOneImpl: (query) => ({
        lean: async () =>
          query.$or.some((clause) => clause.id === 'PF305766')
            ? sampleDoc
            : null,
      }),
    });

    const hit = await request(app).get('/api/performances/PF305766');
    assert.equal(hit.status, 200);
    assert.deepEqual(hit.body, sampleDoc);

    const miss = await request(app).get('/api/performances/MISSING_ID');
    assert.equal(miss.status, 404);
    assert.equal(miss.body.error, 'Performance not found');
  });

  test('GET /api/performances/:id returns 400 for whitespace id', async (t) => {
    withMockedConnectedDb(t, {
      findOneImpl: () => {
        throw new Error('Should not query DB for blank id');
      },
    });

    const res = await request(app).get('/api/performances/%20%20');
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'Invalid performance id');
  });

  test('Express 5 error middleware sanitizes unexpected DB errors as 500 JSON', async (t) => {
    withMockedConnectedDb(t, {
      findImpl: () => ({
        sort: () => ({
          lean: async () => {
            throw new Error('secret-mongo-stack-trace');
          },
        }),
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

  test('buildPerformanceFilter escapes regex and drops non-string query operators', () => {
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
    assert.equal(filter.startDate, undefined);
    assert.equal(filter.endDate, undefined);
  });

  test('buildPerformanceFilter sets date range when both stdate and eddate are strings', () => {
    const filter = buildPerformanceFilter({
      stdate: '2026.12.29',
      eddate: '2027.01.12',
    });
    assert.deepEqual(filter.endDate, { $gte: '2026.12.29' });
    assert.deepEqual(filter.startDate, { $lte: '2027.01.12' });
  });
});
