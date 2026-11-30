(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.DigiDocumentUploads = api;
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  const MAX_FILE_SIZE_BYTES = 25 * 1024 * 1024;
  const MIME_TYPES = Object.freeze({
    pdf: 'application/pdf',
    doc: 'application/msword',
    docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    xls: 'application/vnd.ms-excel',
    xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    ppt: 'application/vnd.ms-powerpoint',
    pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    txt: 'text/plain',
    csv: 'text/csv',
    jpg: 'image/jpeg',
    jpeg: 'image/jpeg',
    png: 'image/png',
    webp: 'image/webp',
    rtf: 'application/rtf',
    odt: 'application/vnd.oasis.opendocument.text',
    ods: 'application/vnd.oasis.opendocument.spreadsheet',
    odp: 'application/vnd.oasis.opendocument.presentation'
  });

  function getUploadSpec(file) {
    if (!file || typeof file.name !== 'string' || !file.name.trim()) {
      throw new Error('Choose a file with a valid name.');
    }
    if (file.name.length > 255 || /[\\/\u0000-\u001f\u007f]/.test(file.name)) {
      throw new Error('The file name is invalid or longer than 255 characters.');
    }
    const extension = file.name.split('.').pop().toLowerCase();
    const contentType = MIME_TYPES[extension];
    if (!contentType) throw new Error('This document format is not supported.');
    if (!Number.isSafeInteger(file.size) || file.size < 1 || file.size > MAX_FILE_SIZE_BYTES) {
      throw new Error('Files must be between 1 byte and 25 MB.');
    }
    return { contentType, maxFileSizeBytes: MAX_FILE_SIZE_BYTES };
  }

  function putOnce(url, file, contentType, onProgress) {
    return new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest();
      xhr.open('PUT', url, true);
      xhr.timeout = 600000;
      xhr.setRequestHeader('Content-Type', contentType);
      xhr.upload.addEventListener('progress', event => {
        if (event.lengthComputable && typeof onProgress === 'function') {
          onProgress(event.loaded, event.total);
        }
      });
      xhr.onload = () => {
        if (xhr.status >= 200 && xhr.status < 300) {
          resolve();
        } else {
          const error = new Error(`S3 upload rejected (${xhr.status}).`);
          error.status = xhr.status;
          reject(error);
        }
      };
      xhr.onerror = () => reject(new Error('Network error while uploading to the private vault.'));
      xhr.ontimeout = () => reject(new Error('Upload timed out.'));
      xhr.onabort = () => reject(new Error('Upload was cancelled.'));
      xhr.send(file);
    });
  }

  async function uploadWithRetry(url, file, contentType, onProgress) {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        await putOnce(url, file, contentType, onProgress);
        return;
      } catch (error) {
        if (attempt === 1 || (error.status && error.status < 500)) throw error;
        await new Promise(resolve => setTimeout(resolve, 500));
      }
    }
  }

  return { MAX_FILE_SIZE_BYTES, MIME_TYPES, getUploadSpec, uploadWithRetry };
});
