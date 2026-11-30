const test = require('node:test');
const assert = require('node:assert/strict');
const {
  MAX_FILE_SIZE_BYTES,
  MIME_TYPES,
  getUploadSpec
} = require('./document_upload.js');

test('accepts the documented document formats and derives MIME from the extension', () => {
  for (const [extension, contentType] of Object.entries(MIME_TYPES)) {
    assert.equal(
      getUploadSpec({ name: `record.${extension}`, size: 1, type: '' }).contentType,
      contentType
    );
  }
});

test('accepts a file at the exact size limit and rejects an oversized or empty file', () => {
  assert.equal(
    getUploadSpec({ name: 'record.pdf', size: MAX_FILE_SIZE_BYTES }).contentType,
    'application/pdf'
  );
  assert.throws(
    () => getUploadSpec({ name: 'record.pdf', size: MAX_FILE_SIZE_BYTES + 1 }),
    /1 byte and 25 MB/
  );
  assert.throws(() => getUploadSpec({ name: 'record.pdf', size: 0 }), /1 byte and 25 MB/);
});

test('rejects unsupported extensions and unsafe names', () => {
  assert.throws(() => getUploadSpec({ name: 'payload.exe', size: 1 }), /not supported/);
  assert.throws(() => getUploadSpec({ name: '../record.pdf', size: 1 }), /file name is invalid/);
  assert.throws(() => getUploadSpec({ name: `a${'x'.repeat(255)}.pdf`, size: 1 }), /file name is invalid/);
});
