import { extname } from 'node:path';
import { sanitizeFilename } from '../ingestion/validation.js';
import { badRequest } from '../utils/errors.js';

export const MAX_LOG_FILE_BYTES = 256 * 1024; // 256 KB small log upload cap
export const MAX_LOG_TEXT_CHARS = 200_000;

const ALLOWED_LOG_EXTENSIONS = new Set(['.log', '.txt']);

const BINARY_MAGIC_PREFIXES: ReadonlyArray<readonly number[]> = [
  [0x4d, 0x5a], // PE / EXE
  [0x7f, 0x45, 0x4c, 0x46], // ELF
  [0x50, 0x4b, 0x03, 0x04], // ZIP / DOCX / JAR
  [0x25, 0x50, 0x44, 0x46, 0x2d], // %PDF-
  [0x89, 0x50, 0x4e, 0x47], // PNG
  [0xff, 0xd8, 0xff], // JPEG
  [0x1f, 0x8b], // GZIP
];

function startsWithMagic(buf: Buffer, prefix: readonly number[]): boolean {
  if (buf.length < prefix.length) return false;
  for (let i = 0; i < prefix.length; i += 1) {
    if (buf[i] !== prefix[i]) return false;
  }
  return true;
}

export function assertValidLogText(text: string): string {
  if (text.includes('\u0000')) {
    throw badRequest('Rejected log payload containing binary null bytes.');
  }
  const trimmed = text.trim();
  if (!trimmed) {
    throw badRequest('Log content is empty.');
  }
  if (text.length > MAX_LOG_TEXT_CHARS) {
    throw badRequest(`Log text exceeds maximum limit of ${MAX_LOG_TEXT_CHARS} characters.`);
  }

  let controlCount = 0;
  for (let i = 0; i < text.length; i += 1) {
    const code = text.charCodeAt(i);
    if (code < 0x20 && code !== 0x09 && code !== 0x0a && code !== 0x0d) {
      controlCount += 1;
    }
  }
  if (controlCount / text.length > 0.01) {
    throw badRequest('Log text contains unsupported control characters.');
  }

  return text;
}

/**
 * Validates small `.log` and `.txt` uploads by filename, size, magic bytes, and UTF-8 content
 * following OWASP File Upload Cheat Sheet defenses. Zeroes the raw input buffer on exit.
 */
export function validateAndDecodeLogUpload(input: {
  filename: string;
  buffer: Buffer;
  maxBytes?: number;
}): { filename: string; text: string } {
  const safeName = sanitizeFilename(input.filename);
  const ext = extname(safeName).toLowerCase();
  if (!ALLOWED_LOG_EXTENSIONS.has(ext)) {
    throw badRequest('Only small .log and .txt log files are accepted.');
  }

  const maxBytes = Math.min(input.maxBytes ?? MAX_LOG_FILE_BYTES, MAX_LOG_FILE_BYTES);
  if (input.buffer.length === 0) {
    throw badRequest('Uploaded log file is empty.');
  }
  if (input.buffer.length > maxBytes) {
    throw badRequest(`Log file exceeds maximum allowed size (${Math.round(maxBytes / 1024)} KB).`);
  }

  for (const sig of BINARY_MAGIC_PREFIXES) {
    if (startsWithMagic(input.buffer, sig)) {
      throw badRequest('Rejected disguised binary file inside log upload.');
    }
  }

  if (input.buffer.includes(0x00)) {
    throw badRequest('Rejected binary payload containing null bytes.');
  }

  let decoded: string;
  try {
    decoded = new TextDecoder('utf-8', { fatal: true }).decode(input.buffer);
  } catch {
    throw badRequest('Uploaded log file must be valid UTF-8 plain text.');
  } finally {
    // Delete/scrub raw uploaded bytes from memory buffer by default
    input.buffer.fill(0);
  }

  return {
    filename: safeName,
    text: assertValidLogText(decoded),
  };
}
