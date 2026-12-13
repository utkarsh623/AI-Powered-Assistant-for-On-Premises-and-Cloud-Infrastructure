import { lookup } from 'node:dns/promises';
import { isIP } from 'node:net';
import { extname } from 'node:path';
import { badRequest } from '../utils/errors.js';

export type SupportedDocType = 'pdf' | 'html' | 'markdown';

export const DEFAULT_ALLOWED_DOC_DOMAINS: readonly string[] = [
  'learn.microsoft.com',
  'docs.citrix.com',
  'datatracker.ietf.org',
  'www.rfc-editor.org',
  'kubernetes.io',
];

const EXTENSION_TO_DOC_TYPE: Record<string, SupportedDocType> = {
  '.pdf': 'pdf',
  '.html': 'html',
  '.htm': 'html',
  '.md': 'markdown',
  '.markdown': 'markdown',
};

const PDF_MAGIC = Buffer.from('%PDF-');
const BINARY_DISALLOWED_MAGIC: ReadonlyArray<readonly number[]> = [
  [0x4d, 0x5a], // PE/EXE ('MZ')
  [0x7f, 0x45, 0x4c, 0x46], // ELF
  [0x50, 0x4b, 0x03, 0x04], // ZIP/DOCX/JAR
  [0x89, 0x50, 0x4e, 0x47], // PNG
  [0xff, 0xd8, 0xff], // JPEG
  [0x1f, 0x8b], // GZIP
];

function startsWithBytes(buf: Buffer, prefix: readonly number[]): boolean {
  if (buf.length < prefix.length) return false;
  for (let i = 0; i < prefix.length; i += 1) {
    if (buf[i] !== prefix[i]) return false;
  }
  return true;
}

function isValidUtf8Text(buf: Buffer): boolean {
  if (buf.includes(0x00)) {
    return false;
  }
  const decoder = new TextDecoder('utf-8', { fatal: true });
  let text: string;
  try {
    text = decoder.decode(buf);
  } catch {
    return false;
  }

  let controlCount = 0;
  for (let i = 0; i < text.length; i += 1) {
    const code = text.charCodeAt(i);
    if (code < 0x20 && code !== 0x09 && code !== 0x0a && code !== 0x0d) {
      controlCount += 1;
    }
  }
  return text.length > 0 && controlCount / text.length < 0.01;
}

function looksLikeHtml(text: string): boolean {
  const sample = text.slice(0, 8192).trim().toLowerCase();
  return (
    sample.startsWith('<!doctype html') ||
    sample.includes('<html') ||
    /<(head|body|main|article|section|div|h1|h2|p|table)\b/.test(sample)
  );
}

export interface ValidatedUploadFile {
  docType: SupportedDocType;
  filename: string;
  sizeBytes: number;
  buffer: Buffer;
}

export function sanitizeFilename(rawName: string): string {
  const base = rawName.split(/[\\/]/).pop() ?? 'document';
  const cleaned = base.replace(/[^a-zA-Z0-9._-]/g, '_');
  return cleaned.length > 0 ? cleaned.slice(0, 180) : 'document';
}

export function detectAndValidateFile(input: {
  filename: string;
  mimeType?: string;
  buffer: Buffer;
  maxUploadMb: number;
}): ValidatedUploadFile {
  const safeName = sanitizeFilename(input.filename);
  const ext = extname(safeName).toLowerCase();
  const expectedType = EXTENSION_TO_DOC_TYPE[ext];
  if (!expectedType) {
    throw badRequest(
      'Unsupported file extension. Only PDF (.pdf), HTML (.html, .htm), and Markdown (.md, .markdown) are accepted.'
    );
  }

  const maxBytes = input.maxUploadMb * 1024 * 1024;
  if (input.buffer.length === 0) {
    throw badRequest('Uploaded file is empty');
  }
  if (input.buffer.length > maxBytes) {
    throw badRequest(`Uploaded file exceeds MAX_UPLOAD_MB (${input.maxUploadMb} MB)`);
  }

  for (const sig of BINARY_DISALLOWED_MAGIC) {
    if (startsWithBytes(input.buffer, sig)) {
      throw badRequest('Rejected unsupported or disguised binary file signature');
    }
  }

  if (expectedType === 'pdf') {
    const head = input.buffer.subarray(0, 64).toString('utf8').trimStart();
    if (!head.startsWith(PDF_MAGIC.toString('utf8'))) {
      throw badRequest(
        'File extension is .pdf but content does not start with a valid %PDF- header'
      );
    }
    if (
      input.mimeType &&
      !['application/pdf', 'application/octet-stream'].includes(input.mimeType.toLowerCase())
    ) {
      throw badRequest(`Unexpected MIME type ${input.mimeType} for PDF file`);
    }
    return {
      docType: 'pdf',
      filename: safeName,
      sizeBytes: input.buffer.length,
      buffer: input.buffer,
    };
  }

  if (!isValidUtf8Text(input.buffer)) {
    throw badRequest(`File content is not valid UTF-8 text for ${expectedType}`);
  }

  const text = input.buffer.toString('utf8').replace(/^\uFEFF/, '');
  if (expectedType === 'html') {
    if (!looksLikeHtml(text)) {
      throw badRequest('File extension is HTML but content lacks valid HTML structure');
    }
    if (
      input.mimeType &&
      !['text/html', 'application/xhtml+xml', 'text/plain', 'application/octet-stream'].includes(
        input.mimeType.toLowerCase()
      )
    ) {
      throw badRequest(`Unexpected MIME type ${input.mimeType} for HTML file`);
    }
    return {
      docType: 'html',
      filename: safeName,
      sizeBytes: input.buffer.length,
      buffer: Buffer.from(text, 'utf8'),
    };
  }

  if (looksLikeHtml(text) && /^\s*<!doctype\s+html/i.test(text)) {
    throw badRequest('File extension is Markdown but content appears to be a full HTML document');
  }

  if (
    input.mimeType &&
    !['text/markdown', 'text/x-markdown', 'text/plain', 'application/octet-stream'].includes(
      input.mimeType.toLowerCase()
    )
  ) {
    throw badRequest(`Unexpected MIME type ${input.mimeType} for Markdown file`);
  }

  return {
    docType: 'markdown',
    filename: safeName,
    sizeBytes: input.buffer.length,
    buffer: Buffer.from(text, 'utf8'),
  };
}

export function isPrivateOrReservedIp(ipAddress: string): boolean {
  const version = isIP(ipAddress);
  if (version === 4) {
    const parts = ipAddress.split('.').map((n) => Number.parseInt(n, 10));
    if (parts.length !== 4 || parts.some((n) => Number.isNaN(n))) return true;
    const [a = 0, b = 0] = parts;
    if (a === 0 || a === 10 || a === 127) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
    if (a >= 224) return true;
    return false;
  }

  if (version === 6) {
    const normalized = ipAddress.toLowerCase();
    if (
      normalized === '::' ||
      normalized === '::1' ||
      normalized.startsWith('fc') ||
      normalized.startsWith('fd') ||
      normalized.startsWith('fe80:') ||
      normalized.startsWith('::ffff:127.') ||
      normalized.startsWith('::ffff:10.') ||
      normalized.startsWith('::ffff:192.168.') ||
      normalized.startsWith('::ffff:169.254.')
    ) {
      return true;
    }
    return false;
  }

  return true;
}

export function validateAllowedSourceUrl(
  rawUrl: string,
  allowedDomains: readonly string[] = DEFAULT_ALLOWED_DOC_DOMAINS
): URL {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    throw badRequest('Invalid source URL');
  }

  if (parsed.protocol !== 'https:') {
    throw badRequest('Only HTTPS official documentation URLs are allowed');
  }
  if (parsed.username || parsed.password) {
    throw badRequest('URLs containing credentials are not permitted');
  }
  if (parsed.port && parsed.port !== '443') {
    throw badRequest('Non-standard URL ports are not permitted');
  }

  const hostname = parsed.hostname.toLowerCase();
  if (
    hostname === 'localhost' ||
    hostname.endsWith('.local') ||
    hostname.endsWith('.internal') ||
    isIP(hostname) !== 0
  ) {
    throw badRequest('Local, internal, or raw IP URLs are not permitted');
  }

  const normalizedAllowed = new Set(allowedDomains.map((d) => d.toLowerCase()));
  if (!normalizedAllowed.has(hostname)) {
    throw badRequest(
      `Domain "${hostname}" is not in the official documentation allow-list: ${Array.from(normalizedAllowed).join(', ')}`
    );
  }

  return parsed;
}

export async function assertPublicDnsResolution(
  url: URL,
  dnsLookup: typeof lookup = lookup
): Promise<void> {
  const records = await dnsLookup(url.hostname, { all: true });
  if (records.length === 0) {
    throw badRequest(`Could not resolve hostname ${url.hostname}`);
  }
  for (const record of records) {
    if (isPrivateOrReservedIp(record.address)) {
      throw badRequest(`Blocked non-public DNS resolution for ${url.hostname}`);
    }
  }
}
