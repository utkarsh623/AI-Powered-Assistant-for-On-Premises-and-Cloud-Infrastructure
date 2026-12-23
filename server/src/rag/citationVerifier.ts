import type { SourceBinding } from './prompts.js';

export type AnswerStatus = 'answered' | 'needs_more_info' | 'insufficient_evidence';

export interface VerifiedCitation {
  citationLabel: string;
  chunkId: string;
  documentId: string;
  documentTitle: string;
  sourceUrl: string | null;
  product: string;
  version: string;
  headingPath: string;
  retrievedAt: string;
  rank: number;
  score: number;
}

export function sourceReference(binding: SourceBinding, rank: number): VerifiedCitation {
  return {
    citationLabel: binding.label,
    chunkId: binding.chunkId,
    documentId: binding.documentId,
    documentTitle: binding.documentTitle,
    sourceUrl: binding.sourceUrl,
    product: binding.product,
    version: binding.version,
    headingPath: binding.headingPath,
    retrievedAt: binding.retrievedAt,
    rank,
    score: binding.score,
  };
}

export interface CitationVerificationResult {
  status: AnswerStatus;
  sanitizedContent: string;
  verifiedCitations: VerifiedCitation[];
  invalidCitationsRemoved: string[];
  inventedUrlsRemoved: string[];
  citationsVerified: boolean;
  wasModified: boolean;
}

const CITATION_GROUP_RE = /\[(\s*S\d+(?:\s*,\s*S\d+)*\s*)\]/gi;
const MARKDOWN_LINK_RE = /\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/gi;
const BARE_URL_RE = /\bhttps?:\/\/[^\s<>"')\]`]+/gi;
const LEAK_MARKERS = [
  'STRICT GROUNDING & SECURITY RULES',
  '<retrieved_sources>',
  '<untrusted_user_question>',
];

function normalizeUrlForAllowCheck(url: string): string {
  return (url.trim().split('#')[0] ?? '').replace(/\/+$/, '');
}

function isUrlAllowed(url: string, allowedNormalizedUrls: readonly string[]): boolean {
  const candidate = normalizeUrlForAllowCheck(url);
  return allowedNormalizedUrls.includes(candidate);
}

// WinRM accepts WS-Management resource identifiers as command arguments. Only
// preserve the documented command inside code, never allow a whole host.
function isDocumentedWinRmArgument(
  text: string,
  offset: number,
  uri: string,
  sources: readonly SourceBinding[]
): boolean {
  if (!/^http:\/\/schemas\.microsoft\.com\/wbem\/wsman\/1\/config(?:\/[a-zA-Z0-9_-]+)*$/.test(uri))
    return false;
  const prefix = text.slice(0, offset);
  const suffix = text.slice(offset + uri.length);
  const inline = /`winrm[ \t]+(get|enumerate)[ \t]+$/i.exec(prefix);
  const fenced = /(?:^|\n)[ \t]*winrm[ \t]+(get|enumerate)[ \t]+$/i.exec(prefix);
  const inSpan = inline && suffix.startsWith('`');
  const inBlock =
    fenced &&
    /^[ \t]*(?:\r?\n|$)/.test(suffix) &&
    (prefix.match(/^[ \t]*```/gm)?.length ?? 0) % 2 === 1;
  if (!inSpan && !inBlock) return false;
  const verb = (inline ?? fenced)?.[1]?.toLowerCase();
  return sources.some((source) =>
    source.content.split(/\r?\n/).some((line) => {
      const documented = /^winrm\s+(get|enumerate)\s+(\S+)$/i.exec(
        line.trim().replace(/^`|`$/g, '')
      );
      return documented?.[1]?.toLowerCase() === verb && documented?.[2] === uri;
    })
  );
}

function cleanSpacing(text: string): string {
  return text
    .replace(/([^\s])[ \t]+([.,;:!?])/g, '$1$2')
    .replace(/([^\s])[ \t]{2,}([^\s])/g, '$1 $2')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function detectModelStatus(text: string): AnswerStatus {
  const withoutHeading = text.replace(/^##\s*Summary\s*\n+/i, '').trim();
  if (/^Insufficient evidence\s*[:\-—]/i.test(withoutHeading)) {
    return 'insufficient_evidence';
  }
  if (/^Needs more info\s*[:\-—]/i.test(withoutHeading)) {
    return 'needs_more_info';
  }
  return 'answered';
}

/**
 * Verifies streamed citations and URLs against retrieved source bindings:
 * strips invalid `[S#]` markers and invented external links, detects missing citations
 * or prompt leakage, flags `citationsVerified`, and classifies the final message status.
 */
export function verifyCitationsAndAnswer(params: {
  rawAnswer: string;
  sources: readonly SourceBinding[];
  mode: 'rag' | 'llm_only';
}): CitationVerificationResult {
  const sourceByLabel = new Map<string, SourceBinding>();
  const allowedUrls: string[] = [];

  for (const src of params.sources) {
    sourceByLabel.set(src.label.toUpperCase(), src);
    if (src.sourceUrl) {
      allowedUrls.push(normalizeUrlForAllowCheck(src.sourceUrl));
    }
  }

  let sanitized = params.rawAnswer.trim();
  const invalidCitationsRemoved: string[] = [];
  const invalidSet = new Set<string>();
  const validInOrder: VerifiedCitation[] = [];
  const seenValidLabels = new Set<string>();

  if (params.mode === 'rag') {
    // Prompt wrappers occasionally appear as if they were source labels.
    sanitized = sanitized.replace(
      /\[(?:untrusted_user_question|retrieved_sources|conversation_history|optional_logs|detected_signals|security_reminder)\]/gi,
      () => {
        if (!invalidSet.has('non-source label')) {
          invalidSet.add('non-source label');
          invalidCitationsRemoved.push('non-source label');
        }
        return '';
      }
    );
    sanitized = sanitized.replace(CITATION_GROUP_RE, (_full, inner: string) => {
      const tokens = inner
        .split(',')
        .map((t) => t.trim().toUpperCase())
        .filter(Boolean);

      const keptTokens: string[] = [];
      for (const label of tokens) {
        const binding = sourceByLabel.get(label);
        if (binding) {
          keptTokens.push(label);
          if (!seenValidLabels.has(label)) {
            seenValidLabels.add(label);
            validInOrder.push(sourceReference(binding, validInOrder.length + 1));
          }
        } else if (!invalidSet.has(label)) {
          invalidSet.add(label);
          invalidCitationsRemoved.push(label);
        }
      }

      if (keptTokens.length === 0) {
        return '';
      }
      return keptTokens.map((l) => `[${l}]`).join(' ');
    });
  }

  // Strip invented URLs in RAG mode that do not trace back to retrieved sources
  const inventedUrlsRemoved: string[] = [];
  if (params.mode === 'rag') {
    const inventedSet = new Set<string>();

    sanitized = sanitized.replace(MARKDOWN_LINK_RE, (full, label: string, url: string) => {
      if (isUrlAllowed(url, allowedUrls)) {
        return full;
      }
      if (!inventedSet.has(url)) {
        inventedSet.add(url);
        inventedUrlsRemoved.push(url);
      }
      return label;
    });

    sanitized = sanitized.replace(BARE_URL_RE, (url: string, offset: number, text: string) => {
      const cleaned = url.replace(/[.,;:]+$/, '');
      const trailingPunct = url.slice(cleaned.length);
      if (
        isUrlAllowed(cleaned, allowedUrls) ||
        isDocumentedWinRmArgument(text, offset, cleaned, params.sources)
      ) {
        return url;
      }
      if (!inventedSet.has(cleaned)) {
        inventedSet.add(cleaned);
        inventedUrlsRemoved.push(cleaned);
      }
      return `[unverified link removed]${trailingPunct}`;
    });
  }

  // Strip accidental prompt-leak fragments if any appeared
  let promptLeakDetected = false;
  for (const marker of LEAK_MARKERS) {
    if (sanitized.includes(marker)) {
      promptLeakDetected = true;
      sanitized = sanitized.replaceAll(marker, '[redacted]');
    }
  }

  sanitized = cleanSpacing(sanitized);

  const status = detectModelStatus(sanitized);
  const missingCitationsInAnsweredRag =
    params.mode === 'rag' && status === 'answered' && validInOrder.length === 0;

  const citationsVerified =
    params.mode === 'llm_only'
      ? !promptLeakDetected
      : invalidCitationsRemoved.length === 0 &&
        inventedUrlsRemoved.length === 0 &&
        !missingCitationsInAnsweredRag &&
        !promptLeakDetected;

  const wasModified =
    invalidCitationsRemoved.length > 0 || inventedUrlsRemoved.length > 0 || promptLeakDetected;

  if (params.mode === 'rag' && !citationsVerified && sanitized.length > 0) {
    const noticeParts: string[] = [];
    if (invalidCitationsRemoved.length > 0) {
      noticeParts.push(`removed invalid source tag(s): ${invalidCitationsRemoved.join(', ')}`);
    }
    if (inventedUrlsRemoved.length > 0) {
      noticeParts.push(`removed ${inventedUrlsRemoved.length} unverified external link(s)`);
    }
    if (missingCitationsInAnsweredRag) {
      noticeParts.push('no verified [S#] citations were attached to this answer');
    }
    sanitized = `${sanitized}\n\n> **Verification notice:** This answer was flagged during automated citation checking (${noticeParts.join('; ')}).`;
  }

  return {
    status,
    sanitizedContent: sanitized,
    verifiedCitations: validInOrder,
    invalidCitationsRemoved,
    inventedUrlsRemoved,
    citationsVerified,
    wasModified,
  };
}
