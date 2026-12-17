import { test } from 'node:test';
import assert from 'node:assert/strict';
import { rate, parseTransfer } from './meter.mjs';

test('four parallel downloads over one shared interval', () => {
  assert.equal(rate(Array(4).fill(25_000_000), 1600), 500);
});
test('rejects empty or incomplete downloads', () => {
  assert.throws(() => rate([], 500));
  assert.throws(() => rate([25_000_000, 42], 500));
});
test('rejects invalid duration', () => {
  assert.throws(() => rate([25_000_000], 0));
});
test('checks the HTTP response and both pinned addresses', () => {
  const dst = '192.0.2.1', src = '192.0.2.2';
  const reply = '25000000|200|' + dst + '|' + src;
  assert.equal(parseTransfer(reply, dst, src), 25000000);
  assert.throws(() => parseTransfer(reply, src, src));
  assert.throws(() => parseTransfer(reply, dst, dst));
  assert.throws(() => parseTransfer(reply.replace('|200|', '|302|')));
});
test('quick mode counts four 1 MB responses and rejects truncation', () => {
  assert.equal(rate(Array(4).fill(1_000_000), 2000, 1_000_000), 16);
  assert.throws(() => rate([999_999], 2000, 1_000_000));
});
