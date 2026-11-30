(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.DigiRfidUid = api;
})(typeof globalThis === 'undefined' ? this : globalThis, function () {
  'use strict';

  function normalizeUid(value) {
    if (typeof value !== 'string') {
      throw new TypeError('RFID UID must be text.');
    }

    const input = value.trim();
    let bytes;
    if (input.includes(':') || input.includes(' ')) {
      const separator = input.includes(':') ? ':' : ' ';
      if (input.includes(':') && input.includes(' ')) {
        throw new TypeError('Use one UID separator style.');
      }
      bytes = input.split(separator);
      if (bytes.some((part) => !/^[0-9a-fA-F]{2}$/.test(part))) {
        throw new TypeError('RFID UID must contain complete hexadecimal bytes.');
      }
    } else {
      if (!/^(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{14}|[0-9a-fA-F]{20})$/.test(input)) {
        throw new TypeError('RFID UID must contain 4, 7, or 10 bytes.');
      }
      bytes = input.match(/.{2}/g);
    }

    if (![4, 7, 10].includes(bytes.length)) {
      throw new TypeError('RFID UID must contain 4, 7, or 10 bytes.');
    }
    return bytes.map((part) => part.toUpperCase()).join(':');
  }

  return { normalizeUid };
});
