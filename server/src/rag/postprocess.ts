export interface RetrievedChunk {
  chunkId: string;
  documentId: string;
  documentTitle: string;
  sourceUrl: string | null;
  product: string;
  version: string;
  docType: string;
  retrievedAt: string;
  position: number;
  headingPath: string;
  content: string;
  tokenCount: number;
  semanticScore: number | null;
  ftsScore: number | null;
  exactScore: number | null;
  rrfScore: number;
}

export interface VersionWarning {
  kind: 'version_mismatch' | 'conflicting_versions' | 'outdated_document';
  product: string;
  message: string;
  affectedDocumentIds: string[];
}

export interface PostprocessOptions {
  topK: number;
  maxContextTokens?: number;
  similarityThreshold?: number;
  maxPerDocument?: number;
  requestedProduct?: string | null;
  requestedVersion?: string | null;
  staleAfterDays?: number;
  now?: Date;
}

export interface ProcessedContext {
  chunks: RetrievedChunk[];
  totalTokens: number;
  duplicatesRemoved: number;
  evidenceScore: number;
  versionWarnings: VersionWarning[];
}

function buildShingles(text: string, shingleSize = 3): Set<string> {
  const tokens = text
    .toLowerCase()
    .replace(/[^a-z0-9_.\-/]+/g, ' ')
    .trim()
    .split(/\s+/)
    .filter(Boolean);

  if (tokens.length === 0) return new Set();
  if (tokens.length <= shingleSize) {
    return new Set([tokens.join(' ')]);
  }

  const shingles = new Set<string>();
  for (let i = 0; i <= tokens.length - shingleSize; i += 1) {
    shingles.add(tokens.slice(i, i + shingleSize).join(' '));
  }
  return shingles;
}

export function jaccardSimilarity(a: Set<string>, b: Set<string>): number {
  if (a.size === 0 || b.size === 0) return 0;
  let intersection = 0;
  const [smaller, larger] = a.size <= b.size ? [a, b] : [b, a];
  for (const item of smaller) {
    if (larger.has(item)) intersection += 1;
  }
  const union = a.size + b.size - intersection;
  return union === 0 ? 0 : intersection / union;
}

export function deduplicateChunks(
  candidates: readonly RetrievedChunk[],
  similarityThreshold = 0.78,
  maxPerDocument = 3
): { kept: RetrievedChunk[]; removedCount: number } {
  const kept: RetrievedChunk[] = [];
  const keptShingles: Array<Set<string>> = [];
  const perDocCount = new Map<string, number>();
  let removedCount = 0;

  for (const cand of candidates) {
    const docHits = perDocCount.get(cand.documentId) ?? 0;
    if (docHits >= maxPerDocument) {
      removedCount += 1;
      continue;
    }

    const candShingles = buildShingles(cand.content);
    const isNearDuplicate = keptShingles.some(
      (existing) => jaccardSimilarity(existing, candShingles) >= similarityThreshold
    );

    if (isNearDuplicate) {
      removedCount += 1;
      continue;
    }

    kept.push(cand);
    keptShingles.push(candShingles);
    perDocCount.set(cand.documentId, docHits + 1);
  }

  return { kept, removedCount };
}

export function selectWithinContextBudget(
  chunks: readonly RetrievedChunk[],
  topK: number,
  maxContextTokens = 3200
): { selected: RetrievedChunk[]; totalTokens: number } {
  const selected: RetrievedChunk[] = [];
  let totalTokens = 0;

  for (const chunk of chunks) {
    if (selected.length >= topK) break;
    const cost = Math.max(1, chunk.tokenCount);
    if (selected.length > 0 && totalTokens + cost > maxContextTokens) {
      continue;
    }
    selected.push(chunk);
    totalTokens += cost;
  }

  return { selected, totalTokens };
}

const LEGACY_VERSION_RE = /\b(2008|2012(?:\s*r2)?|2016|7\.\d+|tls\s*1\.0)\b/i;

function isNeutralVersion(version: string): boolean {
  const norm = version.trim().toLowerCase();
  return norm === '' || norm === 'unversioned' || norm === 'current' || norm === 'latest';
}

export function analyzeVersionWarnings(
  chunks: readonly RetrievedChunk[],
  options?: {
    requestedProduct?: string | null;
    requestedVersion?: string | null;
    staleAfterDays?: number;
    now?: Date;
  }
): VersionWarning[] {
  const warnings: VersionWarning[] = [];
  const nowMs = (options?.now ?? new Date()).getTime();
  const staleAfterMs = (options?.staleAfterDays ?? 180) * 24 * 60 * 60 * 1000;
  const requestedVer = options?.requestedVersion?.trim() ?? '';

  // 1. Check requested version mismatch
  if (requestedVer && !isNeutralVersion(requestedVer)) {
    const mismatched = chunks.filter(
      (c) => !isNeutralVersion(c.version) && c.version.toLowerCase() !== requestedVer.toLowerCase()
    );
    if (mismatched.length > 0) {
      warnings.push({
        kind: 'version_mismatch',
        product: options?.requestedProduct ?? mismatched[0]!.product,
        message: `Retrieved source(s) cover version ${Array.from(new Set(mismatched.map((m) => m.version))).join(', ')} rather than requested version ${requestedVer}. Verify commands before applying.`,
        affectedDocumentIds: Array.from(new Set(mismatched.map((m) => m.documentId))),
      });
    }
  }

  // 2. Check conflicting explicit versions within the same product
  const byProduct = new Map<string, RetrievedChunk[]>();
  for (const chunk of chunks) {
    const list = byProduct.get(chunk.product) ?? [];
    list.push(chunk);
    byProduct.set(chunk.product, list);
  }

  for (const [product, group] of byProduct.entries()) {
    const explicitVersions = Array.from(
      new Set(group.map((g) => g.version.trim()).filter((v) => !isNeutralVersion(v)))
    );
    if (explicitVersions.length > 1) {
      warnings.push({
        kind: 'conflicting_versions',
        product,
        message: `Multiple versions retrieved for ${product} (${explicitVersions.join(' vs. ')}). Confirm which release matches your target environment.`,
        affectedDocumentIds: Array.from(new Set(group.map((g) => g.documentId))),
      });
    }
  }

  // 3. Check outdated retrieved_at timestamp or legacy product release
  const outdatedDocs = new Map<string, RetrievedChunk>();
  for (const chunk of chunks) {
    const retrievedMs = Date.parse(chunk.retrievedAt);
    const isStaleByDate = !Number.isNaN(retrievedMs) && nowMs - retrievedMs > staleAfterMs;
    const isLegacyRelease =
      LEGACY_VERSION_RE.test(chunk.version) || LEGACY_VERSION_RE.test(chunk.documentTitle);

    if (isStaleByDate || isLegacyRelease) {
      outdatedDocs.set(chunk.documentId, chunk);
    }
  }

  if (outdatedDocs.size > 0) {
    const affected = Array.from(outdatedDocs.values());
    warnings.push({
      kind: 'outdated_document',
      product: affected[0]!.product,
      message: `One or more cited documents (${affected.map((d) => `${d.documentTitle} [${d.version}]`).join(', ')}) may be outdated or target legacy releases.`,
      affectedDocumentIds: affected.map((d) => d.documentId),
    });
  }

  return warnings;
}

export function computeEvidenceScore(chunks: readonly RetrievedChunk[]): number {
  if (chunks.length === 0) return 0;
  const top = chunks[0]!;

  // Combine top semantic score, lexical presence, and exact code match into [0, 1] confidence.
  const semanticPart = top.semanticScore !== null ? Math.max(0, Math.min(1, top.semanticScore)) : 0;
  const ftsPart = top.ftsScore !== null && top.ftsScore > 0 ? Math.min(1, top.ftsScore * 2.5) : 0;
  const exactPart = top.exactScore !== null && top.exactScore > 0 ? Math.min(1, top.exactScore) : 0;

  // RRF score for rank 1 across 3 legs with k=50 is ~0.063; single leg rank 1 is ~0.020.
  const rrfCeiling = top.semanticScore !== null ? 0.045 : 0.025;
  const rrfNorm = Math.min(1, top.rrfScore / rrfCeiling);

  const blendedSignal =
    top.semanticScore !== null
      ? semanticPart * 0.65 + ftsPart * 0.25 + exactPart * 0.35
      : ftsPart * 0.75 + exactPart * 0.45;

  const bestSignal = Math.max(semanticPart, exactPart, blendedSignal);
  const combined = Math.min(1, bestSignal * 0.75 + rrfNorm * 0.25);
  return Math.round(combined * 1000) / 1000;
}

export function postprocessRetrievedChunks(
  rawCandidates: readonly RetrievedChunk[],
  options: PostprocessOptions
): ProcessedContext {
  const { kept, removedCount } = deduplicateChunks(
    rawCandidates,
    options.similarityThreshold ?? 0.78,
    options.maxPerDocument ?? 3
  );

  const { selected, totalTokens } = selectWithinContextBudget(
    kept,
    options.topK,
    options.maxContextTokens ?? 3200
  );

  const versionWarnings = analyzeVersionWarnings(selected, {
    ...(options.requestedProduct !== undefined
      ? { requestedProduct: options.requestedProduct }
      : {}),
    ...(options.requestedVersion !== undefined
      ? { requestedVersion: options.requestedVersion }
      : {}),
    ...(options.staleAfterDays !== undefined ? { staleAfterDays: options.staleAfterDays } : {}),
    ...(options.now !== undefined ? { now: options.now } : {}),
  });

  const evidenceScore = computeEvidenceScore(selected);

  return {
    chunks: selected,
    totalTokens,
    duplicatesRemoved: removedCount,
    evidenceScore,
    versionWarnings,
  };
}
