import { createHash } from 'node:crypto';
import { Readability } from '@mozilla/readability';
import { parseHTML } from 'linkedom';
import TurndownService from 'turndown';
import { extractText, getDocumentProxy } from 'unpdf';
import { badRequest } from '../utils/errors.js';
import {
  assertPublicDnsResolution,
  DEFAULT_ALLOWED_DOC_DOMAINS,
  detectAndValidateFile,
  type SupportedDocType,
  validateAllowedSourceUrl,
} from './validation.js';

export interface ExtractedDocument {
  title: string;
  docType: SupportedDocType;
  markdown: string;
  contentHash: string;
  pageCount?: number;
}

export function computeContentHash(normalizedContent: string): string {
  return createHash('sha256').update(normalizedContent, 'utf8').digest('hex');
}

export function normalizeMarkdownText(raw: string): string {
  const withoutZeroWidth = raw.replace(/^\uFEFF/, '').replace(/[\u200B-\u200D\uFEFF]/g, '');
  const lf = withoutZeroWidth.replace(/\r\n/g, '\n').replace(/\r/g, '\n');

  const lines = lf.split('\n');
  const out: string[] = [];
  let inFence = false;
  let blankRun = 0;

  for (const line of lines) {
    const trimmed = line.trim();
    if (/^(```|~~~)/.test(trimmed)) {
      inFence = !inFence;
      blankRun = 0;
      out.push(line.replace(/\s+$/, ''));
      continue;
    }
    if (inFence) {
      out.push(line.replace(/\s+$/, ''));
      continue;
    }

    const cleanedLine = line.replace(/[ \t]+$/g, '');
    if (cleanedLine.trim() === '') {
      blankRun += 1;
      if (blankRun <= 2) {
        out.push('');
      }
    } else {
      blankRun = 0;
      out.push(cleanedLine);
    }
  }

  return out.join('\n').trim();
}

export function extractFirstHeading(markdown: string): string | null {
  const match = /^#{1,3}\s+(.+)$/m.exec(markdown);
  return match?.[1]?.trim() || null;
}

function normalizeHeaderFooterCandidate(line: string): string {
  return line
    .trim()
    .replace(/\bpage\s+\d+(\s+of\s+\d+)?\b/gi, 'page #')
    .replace(/\b\d+\b/g, '#')
    .toLowerCase();
}

function stripRepeatedPdfHeadersFooters(pages: string[]): string[] {
  if (pages.length < 3) {
    return pages;
  }

  const edgeLineCounts = new Map<string, number>();
  const splitPages = pages.map((page) =>
    page
      .replace(/\r\n/g, '\n')
      .split('\n')
      .map((l) => l.trim())
      .filter((l) => l.length > 0)
  );

  for (const lines of splitPages) {
    const candidates = new Set<string>();
    for (const line of [...lines.slice(0, 2), ...lines.slice(-2)]) {
      const normalized = normalizeHeaderFooterCandidate(line);
      if (normalized.length > 0 && normalized.length <= 120) {
        candidates.add(normalized);
      }
    }
    for (const cand of candidates) {
      edgeLineCounts.set(cand, (edgeLineCounts.get(cand) ?? 0) + 1);
    }
  }

  const threshold = Math.max(3, Math.ceil(pages.length * 0.5));
  const repeatedEdges = new Set<string>();
  for (const [cand, count] of edgeLineCounts.entries()) {
    if (count >= threshold) {
      repeatedEdges.add(cand);
    }
  }

  return splitPages.map((lines) => {
    const filtered = lines.filter((line, idx) => {
      const isEdge = idx < 2 || idx >= lines.length - 2;
      if (!isEdge) return true;
      return !repeatedEdges.has(normalizeHeaderFooterCandidate(line));
    });
    return filtered.join('\n');
  });
}

export async function extractPdfToMarkdown(
  buffer: Buffer,
  fallbackTitle = 'PDF Document'
): Promise<ExtractedDocument> {
  const data = new Uint8Array(buffer);
  const proxy = await getDocumentProxy(data);
  try {
    const { totalPages, text } = await extractText(proxy, { mergePages: false });
    const pages = Array.isArray(text) ? text : [String(text ?? '')];
    const cleanedPages = stripRepeatedPdfHeadersFooters(pages);
    const markdown = normalizeMarkdownText(cleanedPages.join('\n\n'));

    if (!markdown) {
      throw badRequest('No extractable text found in PDF document');
    }

    const title = extractFirstHeading(markdown) ?? fallbackTitle;
    return {
      title,
      docType: 'pdf',
      markdown,
      contentHash: computeContentHash(markdown),
      pageCount: totalPages,
    };
  } finally {
    await proxy.cleanup();
    await proxy.loadingTask.destroy();
  }
}

function createMarkdownConverter(): TurndownService {
  const turndown = new TurndownService({
    headingStyle: 'atx',
    codeBlockStyle: 'fenced',
    bulletListMarker: '-',
    emDelimiter: '*',
  });

  // Preserve fenced code blocks and language classes cleanly
  turndown.addRule('fencedCodeWithLang', {
    filter(node) {
      return node.nodeName === 'PRE';
    },
    replacement(_content, node) {
      const el = node as unknown as {
        querySelector?: (sel: string) => {
          getAttribute?: (name: string) => string | null;
          textContent?: string | null;
        } | null;
        firstElementChild?: {
          nodeName?: string;
          getAttribute?: (name: string) => string | null;
          textContent?: string | null;
        } | null;
        textContent?: string | null;
      };
      const codeEl =
        el.querySelector?.('code') ??
        (el.firstElementChild?.nodeName === 'CODE' ? el.firstElementChild : null);
      const classAttr = codeEl?.getAttribute?.('class') ?? '';
      const langMatch = /(?:language|lang)-([a-zA-Z0-9_+-]+)/i.exec(classAttr);
      const lang = langMatch?.[1]?.toLowerCase() ?? '';
      const rawCode = (codeEl?.textContent ?? el.textContent ?? '').replace(/\n+$/, '');
      if (!rawCode.trim()) return '';
      return `\n\n\`\`\`${lang}\n${rawCode}\n\`\`\`\n\n`;
    },
  });

  // Preserve GFM Markdown tables cleanly
  turndown.addRule('gfmTables', {
    filter(node) {
      return node.nodeName === 'TABLE';
    },
    replacement(_content, node) {
      const tableEl = node as unknown as {
        querySelectorAll?: (sel: string) => ArrayLike<{
          querySelectorAll?: (sel: string) => ArrayLike<{ textContent?: string | null }>;
        }>;
      };
      const rowNodes = Array.from(tableEl.querySelectorAll?.('tr') ?? []);
      if (rowNodes.length === 0) return '';

      const rows: string[][] = [];
      for (const tr of rowNodes) {
        const cellNodes = Array.from(tr.querySelectorAll?.('th, td') ?? []);
        if (cellNodes.length === 0) continue;
        const cells = cellNodes.map((cell) =>
          (cell.textContent ?? '').replace(/\s+/g, ' ').trim().replace(/\|/g, '\\|')
        );
        rows.push(cells);
      }

      if (rows.length === 0) return '';
      const colCount = Math.max(...rows.map((r) => r.length));
      if (colCount === 0) return '';

      const normalizeRow = (r: string[]) => {
        const padded = [...r];
        while (padded.length < colCount) padded.push('');
        return `| ${padded.join(' | ')} |`;
      };

      const header = normalizeRow(rows[0] ?? []);
      const separator = `| ${Array.from({ length: colCount }, () => '---').join(' | ')} |`;
      const body = rows.slice(1).map(normalizeRow);
      return `\n\n${[header, separator, ...body].join('\n')}\n\n`;
    },
  });

  return turndown;
}

const NOISE_SELECTORS = [
  'script',
  'style',
  'noscript',
  'svg',
  'iframe',
  'nav',
  'header',
  'footer',
  'aside',
  'form',
  '[role="navigation"]',
  '[role="banner"]',
  '[role="contentinfo"]',
  '[aria-hidden="true"]',
  '.breadcrumb',
  '.breadcrumbs',
  '.sidebar',
  '.toc',
  '.table-of-contents',
  '.feedback-section',
  '.page-actions',
  '.site-header',
  '.site-footer',
].join(', ');

export function extractHtmlToMarkdown(
  rawHtml: string,
  fallbackTitle = 'HTML Document'
): ExtractedDocument {
  // Parse both complete vendor pages and uploaded HTML fragments.
  const html = /<html[\s>]/i.test(rawHtml)
    ? rawHtml
    : `<html><head></head><body>${rawHtml}</body></html>`;
  const { document } = parseHTML(html);
  for (const element of document.querySelectorAll(NOISE_SELECTORS)) {
    element.remove();
  }

  // Preserve vendor callouts as blockquotes, including nested commands.
  const labels = ['WARNING', 'CAUTION', 'IMPORTANT', 'TIP', 'NOTE'];
  for (const element of document.querySelectorAll('[class], [role="alert"], [role="note"]')) {
    const classes = (element.getAttribute('class') ?? '').toUpperCase().split(/\s+/);
    const label = labels.find((name) => classes.includes(name));
    if (!label || element.tagName === 'BLOCKQUOTE') continue;
    const quote = document.createElement('blockquote');
    const heading = document.createElement('p');
    const strong = document.createElement('strong');
    strong.textContent = `${label}:`;
    heading.appendChild(strong);
    quote.appendChild(heading);
    while (element.firstChild) quote.appendChild(element.firstChild);
    element.replaceWith(quote);
  }

  // Readability mutates its input. Snapshot the fallback first.
  const pageTitle = document.querySelector('title')?.textContent?.trim();
  const fallbackMain =
    document.querySelector('main')?.innerHTML ||
    document.querySelector('article')?.innerHTML ||
    document.body.innerHTML;
  const reader = new Readability(
    document as unknown as ConstructorParameters<typeof Readability>[0],
    { keepClasses: true }
  );
  const article = reader.parse();

  const targetHtml =
    article?.content && article.content.trim().length > 0 ? article.content : fallbackMain;

  const turndown = createMarkdownConverter();
  const rawMarkdown = turndown.turndown(targetHtml);
  const markdown = normalizeMarkdownText(rawMarkdown);

  if (!markdown) {
    throw badRequest('No extractable readable content found in HTML document');
  }

  const title =
    article?.title?.trim() || pageTitle || extractFirstHeading(markdown) || fallbackTitle;

  return {
    title,
    docType: 'html',
    markdown,
    contentHash: computeContentHash(markdown),
  };
}

export function extractMarkdownDocument(
  rawMarkdown: string,
  fallbackTitle = 'Markdown Document'
): ExtractedDocument {
  const markdown = normalizeMarkdownText(rawMarkdown);
  if (!markdown) {
    throw badRequest('Markdown document contains no readable text');
  }
  const title = extractFirstHeading(markdown) ?? fallbackTitle;
  return {
    title,
    docType: 'markdown',
    markdown,
    contentHash: computeContentHash(markdown),
  };
}

export async function extractDocumentFromBuffer(input: {
  filename: string;
  mimeType?: string;
  buffer: Buffer;
  maxUploadMb: number;
  titleOverride?: string;
}): Promise<ExtractedDocument> {
  const validated = detectAndValidateFile({
    filename: input.filename,
    ...(input.mimeType !== undefined ? { mimeType: input.mimeType } : {}),
    buffer: input.buffer,
    maxUploadMb: input.maxUploadMb,
  });

  const fallbackTitle = input.titleOverride?.trim() || validated.filename;
  if (validated.docType === 'pdf') {
    const extracted = await extractPdfToMarkdown(validated.buffer, fallbackTitle);
    return input.titleOverride?.trim()
      ? { ...extracted, title: input.titleOverride.trim() }
      : extracted;
  }
  if (validated.docType === 'html') {
    const extracted = extractHtmlToMarkdown(validated.buffer.toString('utf8'), fallbackTitle);
    return input.titleOverride?.trim()
      ? { ...extracted, title: input.titleOverride.trim() }
      : extracted;
  }
  const extracted = extractMarkdownDocument(validated.buffer.toString('utf8'), fallbackTitle);
  return input.titleOverride?.trim()
    ? { ...extracted, title: input.titleOverride.trim() }
    : extracted;
}

export async function fetchOfficialDocFromUrl(input: {
  sourceUrl: string;
  maxUploadMb: number;
  allowedDomains?: readonly string[];
  fetchImpl?: typeof fetch;
  skipDnsCheck?: boolean;
}): Promise<{ finalUrl: string; filename: string; mimeType: string; buffer: Buffer }> {
  const allowedDomains = input.allowedDomains ?? DEFAULT_ALLOWED_DOC_DOMAINS;
  const fetchFn = input.fetchImpl ?? fetch;
  const maxBytes = input.maxUploadMb * 1024 * 1024;

  let currentUrl = validateAllowedSourceUrl(input.sourceUrl, allowedDomains);
  const maxRedirects = 3;

  for (let hop = 0; hop <= maxRedirects; hop += 1) {
    if (!input.skipDnsCheck) {
      await assertPublicDnsResolution(currentUrl);
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 20_000);
    let response: Response;
    try {
      response = await fetchFn(currentUrl.toString(), {
        method: 'GET',
        redirect: 'manual',
        signal: controller.signal,
        headers: {
          'User-Agent':
            'InfraAssist-Ingestion/1.0 (+https://github.com/upkar-chaudhary/infraassist)',
          Accept: 'text/html,application/pdf,text/markdown,text/plain;q=0.9',
        },
      });
    } finally {
      clearTimeout(timer);
    }

    if (response.status >= 300 && response.status < 400) {
      const location = response.headers.get('location');
      if (!location || hop === maxRedirects) {
        throw badRequest('Official documentation URL exceeded redirect limits or lacked Location');
      }
      const nextUrl = new URL(location, currentUrl);
      currentUrl = validateAllowedSourceUrl(nextUrl.toString(), allowedDomains);
      continue;
    }

    if (!response.ok) {
      throw badRequest(
        `Failed to fetch documentation URL (HTTP ${response.status} ${response.statusText})`
      );
    }

    const contentLengthHeader = response.headers.get('content-length');
    if (contentLengthHeader) {
      const declaredBytes = Number.parseInt(contentLengthHeader, 10);
      if (!Number.isNaN(declaredBytes) && declaredBytes > maxBytes) {
        controller.abort();
        throw badRequest(`Remote document exceeds MAX_UPLOAD_MB (${input.maxUploadMb} MB)`);
      }
    }

    let buffer: Buffer;
    if (response.body) {
      const reader = response.body.getReader();
      const chunks: Uint8Array[] = [];
      let totalBytes = 0;

      try {
        while (true) {
          const { done, value } = await reader.read();
          if (done) {
            break;
          }
          if (value && value.byteLength > 0) {
            totalBytes += value.byteLength;
            if (totalBytes > maxBytes) {
              await reader.cancel().catch(() => {});
              controller.abort();
              throw badRequest(`Remote document exceeds MAX_UPLOAD_MB (${input.maxUploadMb} MB)`);
            }
            chunks.push(value);
          }
        }
      } finally {
        reader.releaseLock();
      }

      buffer = Buffer.concat(chunks, totalBytes);
    } else {
      const arrayBuf = await response.arrayBuffer();
      buffer = Buffer.from(arrayBuf);
      if (buffer.length > maxBytes) {
        throw badRequest(`Remote document exceeds MAX_UPLOAD_MB (${input.maxUploadMb} MB)`);
      }
    }

    const contentType = (response.headers.get('content-type') ?? 'text/html')
      .split(';')[0]!
      .trim()
      .toLowerCase();

    const rawPath = currentUrl.pathname.split('/').pop() || 'document';
    let filename = rawPath;
    if (!/\.(pdf|html|htm|md|markdown)$/i.test(filename)) {
      if (contentType === 'application/pdf') filename = `${rawPath}.pdf`;
      else if (contentType.includes('markdown')) filename = `${rawPath}.md`;
      else filename = `${rawPath}.html`;
    }

    return {
      finalUrl: currentUrl.toString(),
      filename,
      mimeType: contentType,
      buffer,
    };
  }

  throw badRequest('Failed to resolve documentation URL');
}
