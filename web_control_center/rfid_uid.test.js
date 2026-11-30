'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { normalizeUid } = require('./rfid_uid.js');

test('normalizes colon, space, lowercase, and contiguous UID forms', () => {
  assert.equal(normalizeUid('63:24:CB:F5'), '63:24:CB:F5');
  assert.equal(normalizeUid('63:24:cb:f5'), '63:24:CB:F5');
  assert.equal(normalizeUid('63 24 CB F5'), '63:24:CB:F5');
  assert.equal(normalizeUid('6324CBF5'), '63:24:CB:F5');
});

test('supports 4-byte, 7-byte, and 10-byte UIDs', () => {
  assert.equal(normalizeUid('00112233445566').split(':').length, 7);
  assert.equal(normalizeUid('00112233445566778899').split(':').length, 10);
});

test('rejects malformed, incomplete, and unsupported UID lengths', () => {
  for (const value of ['63::24:CB:F5', '63:2:CB:F5', '63:24-GG-F5', '6324CB', '001122334455']) {
    assert.throws(() => normalizeUid(value), TypeError);
  }
});
