const { test, describe } = require('node:test');
const assert = require('node:assert');
const request = require('supertest');
const { app, escapeRegex, buildPerformanceFilter } = require('./server');

describe('U-Art Node.js API Integration & Security Tests', () => {
  test('GET /api/health returns sanitized status without leaking URI or X-Powered-By', async () => {
    const res = await request(app).get('/api/health');
    assert.strictEqual(res.status, 200);
    assert.strictEqual(res.body.status, 'OK');
    assert.ok(res.body.timestamp);
    assert.ok(res.body.mongo);
    assert.strictEqual(typeof res.body.configured, 'boolean');
    assert.strictEqual(res.body.uriPreview, undefined);
    assert.strictEqual(res.body.mongoError, undefined);
    assert.strictEqual(res.headers['x-powered-by'], undefined);
  });

  test('GET /api/performances/:id returns 503 when DB is disconnected', async () => {
    const res = await request(app).get('/api/performances/NON_EXISTENT_ID_99999');
    assert.strictEqual(res.status, 503);
    assert.strictEqual(res.body.error, 'Database unavailable');
  });

  test('GET /api/performances returns 503 quickly when DB is disconnected', async () => {
    const res = await request(app)
      .get('/api/performances')
      .query({ genre: '뮤지컬', district: '중구', q: '테스트' });
    assert.strictEqual(res.status, 503);
    assert.strictEqual(res.body.error, 'Database unavailable');
  });

  test('escapeRegex neutralizes regex metacharacters', () => {
    assert.strictEqual(escapeRegex('a.*+?^${}()|[]\\b'), 'a\\.\\*\\+\\?\\^\\$\\{\\}\\(\\)\\|\\[\\]\\\\b');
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

    assert.strictEqual(filter.genre, undefined);
    assert.deepStrictEqual(filter.district, { $regex: '중구', $options: 'i' });
    assert.deepStrictEqual(filter.venue, { $regex: '문예\\(회관\\)', $options: 'i' });
    assert.deepStrictEqual(filter.$or, [
      { title: { $regex: '콘서트\\.\\*', $options: 'i' } },
      { venue: { $regex: '콘서트\\.\\*', $options: 'i' } },
    ]);
    assert.strictEqual(filter.startDate, undefined);
    assert.strictEqual(filter.endDate, undefined);
  });

  test('buildPerformanceFilter sets date range when both stdate and eddate are strings', () => {
    const filter = buildPerformanceFilter({
      stdate: '2026.12.29',
      eddate: '2027.01.12',
    });
    assert.deepStrictEqual(filter.endDate, { $gte: '2026.12.29' });
    assert.deepStrictEqual(filter.startDate, { $lte: '2027.01.12' });
  });
});
