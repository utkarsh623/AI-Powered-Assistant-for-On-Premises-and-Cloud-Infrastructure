import { analyzeQuery } from '../rag/queryAnalyzer.js';

export interface ExtractedLogSignals {
  timestamps: string[];
  levels: string[];
  errorCodes: string[];
  eventIds: string[];
  nearbyLines: string[];
  totalLines: number;
}

const TIMESTAMP_PATTERNS: readonly RegExp[] = [
  /\b\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?\b/g,
  /\b\d{1,2}\/\d{1,2}\/\d{4}\s+\d{1,2}:\d{2}:\d{2}(?:\s*(?:AM|PM))?\b/gi,
  /\b(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\b/g,
];

const LEVEL_RE =
  /\b(CRITICAL|FATAL|ERROR|ERR|WARN(?:ING)?|INFO|INFORMATION|DEBUG|VERBOSE|FAILED)\b/gi;

const EVENT_ID_EXTRA_RE =
  /(?:<EventID[^>]*>|\bEvent\s*(?:ID)?\s*[:=#]?\s*)(\d{2,5})(?:<\/EventID>|\b)/gi;

const SIGNAL_LINE_RE =
  /\b(CRITICAL|FATAL|ERROR|ERR|WARN(?:ING)?|FAILED|EXCEPTION|TIMEOUT|REFUSED|UNREGISTERED|DENIED|0x[0-9a-fA-F]{3,16}|ERR_[A-Z0-9_]+|STATUS_[A-Z0-9_]+|NXDOMAIN|SERVFAIL|ORA-\d+|SEC_ERROR_[A-Z0-9_]+)\b|<EventID|\bEvent\s*ID\b/i;

function dedupeOrdered(items: readonly string[], limit: number): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const item of items) {
    const trimmed = item.trim();
    if (!trimmed) continue;
    const key = trimmed.toLowerCase();
    if (!seen.has(key)) {
      seen.add(key);
      out.push(trimmed);
      if (out.length >= limit) break;
    }
  }
  return out;
}

/**
 * Extracts timestamps, severity levels, error codes, event IDs, and nearby context lines
 * strictly from the ALREADY-REDACTED log text so unredacted secrets can never leak.
 */
export function extractLogSignalsFromRedacted(redactedText: string): ExtractedLogSignals {
  const lines = redactedText.split(/\r?\n/);

  const rawTimestamps: string[] = [];
  const rawLevels: string[] = [];
  const rawEventIds: string[] = [];
  const matchedLineIndexes = new Set<number>();

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i]!;

    for (const pat of TIMESTAMP_PATTERNS) {
      for (const m of line.matchAll(pat)) {
        rawTimestamps.push(m[0]);
      }
    }

    for (const m of line.matchAll(LEVEL_RE)) {
      rawLevels.push(m[1]!.toUpperCase());
    }

    for (const m of line.matchAll(EVENT_ID_EXTRA_RE)) {
      if (m[1]) {
        rawEventIds.push(m[1]);
      }
    }

    if (SIGNAL_LINE_RE.test(line)) {
      const start = Math.max(0, i - 1);
      const end = Math.min(lines.length - 1, i + 1);
      for (let ctxIdx = start; ctxIdx <= end; ctxIdx += 1) {
        if (lines[ctxIdx]!.trim().length > 0) {
          matchedLineIndexes.add(ctxIdx);
        }
      }
    }
  }

  const querySignals = analyzeQuery(redactedText);
  const combinedEventIds = dedupeOrdered([...rawEventIds, ...querySignals.eventIds], 20);

  // Extract up to 30 redacted context lines preserving chronological order
  const sortedIndexes = Array.from(matchedLineIndexes)
    .sort((a, b) => a - b)
    .slice(0, 30);

  const nearbyLines =
    sortedIndexes.length > 0
      ? sortedIndexes.map((idx) => `L${idx + 1}: ${lines[idx]!.trim()}`)
      : lines
          .map((l, idx) => ({ line: l.trim(), idx }))
          .filter((entry) => entry.line.length > 0)
          .slice(0, 12)
          .map((entry) => `L${entry.idx + 1}: ${entry.line}`);

  return {
    timestamps: dedupeOrdered(rawTimestamps, 25),
    levels: dedupeOrdered(rawLevels, 12),
    errorCodes: dedupeOrdered(querySignals.errorCodes, 25),
    eventIds: combinedEventIds,
    nearbyLines,
    totalLines: lines.length,
  };
}

export function buildTroubleshootingQueryFromSignals(params: {
  signals: ExtractedLogSignals;
  userNote?: string;
  productFilter?: string;
  versionFilter?: string;
}): string {
  const parts: string[] = [];
  if (params.userNote?.trim()) {
    parts.push(params.userNote.trim());
  } else {
    parts.push('Troubleshoot the issue shown in this redacted infrastructure log');
  }
  if (params.productFilter) {
    parts.push(`Product: ${params.productFilter}`);
  }
  if (params.versionFilter) {
    parts.push(`Version: ${params.versionFilter}`);
  }
  if (params.signals.errorCodes.length > 0) {
    parts.push(`Error codes: ${params.signals.errorCodes.join(', ')}`);
  }
  if (params.signals.eventIds.length > 0) {
    parts.push(`Event IDs: ${params.signals.eventIds.map((id) => `Event ID ${id}`).join(', ')}`);
  }
  if (params.signals.nearbyLines.length > 0) {
    parts.push(`Redacted excerpt:\n${params.signals.nearbyLines.slice(0, 8).join('\n')}`);
  }
  return parts.join('\n');
}
