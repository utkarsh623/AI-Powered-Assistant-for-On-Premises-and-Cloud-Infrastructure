import type { RetrievedChunk } from './postprocess.js';

// Search vocabulary only. The answer must come from retrieved text, never from a synonym.
const concepts: Array<[RegExp, string[]]> = [
  [/\b(?:mtu|pmtud|fragmentation|fragmented)\b/i, ['mtu', 'fragmented', 'fragmentation']],
  [
    /\b(?:root ca|root cert(?:ificate)?s?|certification authority)\b/i,
    ['certification authority', 'root ca', 'root certificate'],
  ],
  [
    /\b(?:bindings?|sslcert|thumbprint|root ca|certification authority)\b/i,
    ['thumbprint', 'sslcert', 'binding'],
  ],
  [/\b(?:hostname|san|common name)\b/i, ['common name', 'subject alternative name', 'hostname']],
  [/\b(?:kerberos|domain trust|vda registration|controller sids?)\b/i, ['kerberos']],
  [/\b(?:time sync\w*|clock skew)\b/i, ['clock skew', 'time synchronization']],
  [/\b(?:blobs?|blob storage)\b/i, ['privatelink.blob', 'blob']],
  [/\b(?:key vault|vaultcore)\b/i, ['vaultcore', 'key vault']],
  [
    /\b(?:default rules?|default security rules?|nsg|network security groups?)\b/i,
    ['default security rules', 'default rules'],
  ],
  [/\b(?:retransmi\w+|duplicate ack\w*)\b/i, ['retransmission', 'duplicate ack']],
  [/\b(?:firewall|port[s]?)\b/i, ['firewall', 'ports']],
  [
    /\b(?:dns forwarding|forwarders?|on-premises DNS|on-premises workloads?)\b/i,
    ['conditional forwarder', 'dns forwarder', 'forwarding'],
  ],
  [/\bprivate endpoints?\b/i, ['zone group']],
  [/\b(?:bastion|azurebastionsubnet)\b/i, ['azurebastionsubnet']],
];

export function queryAspects(query: string): string[][] {
  const aspects = concepts
    .filter(([pattern]) => pattern.test(query))
    .slice(0, 6)
    .map(([, terms]) => terms);
  if (
    /\bdns\b/i.test(query) &&
    /\b(?:timeouts?|timed out|unresponsive|unreachable|resolution failures?)\b/i.test(query)
  ) {
    aspects.push(['nslookup', 'resolve-dnsname'], ['port 53']);
  }
  if (/\bbastion\b/i.test(query) && /\b(?:nsg|rules?|ports?|firewall)\b/i.test(query)) {
    aspects.push(['inbound traffic', 'ingress traffic'], ['outbound traffic', 'egress traffic']);
  }
  if (
    /\b(?:nsg|network security groups?)\b/i.test(query) &&
    /\b(?:associat(?:e|ing|ion)|attach(?:ing)?)\b/i.test(query)
  ) {
    aspects.push(['same region', 'same location']);
  }
  return aspects.slice(0, 8);
}

export function matchingAspects(content: string, aspects: string[][]): string[] {
  const text = content.toLowerCase();
  return aspects.flatMap((terms) => terms.find((term) => text.includes(term)) ?? []);
}

// Retain the leading result for evidence gating. Promote at most one passage per
// previously uncovered technical aspect, then keep the remaining fusion order.
export function promoteCoverage<T extends Pick<RetrievedChunk, 'content' | 'product'>>(
  rows: T[],
  aspects: string[][],
  product: string | null,
  topK: number
): T[] {
  const head = rows[0];
  if (!head || !aspects.length || topK < 2) return rows;
  const ordered = new Set([head]);
  let missing = aspects.filter((group) => !matchingAspects(head.content, [group]).length);
  const cap = Math.min(1 + Math.ceil(topK / 2), topK);
  while (missing.length && ordered.size < cap) {
    let best: T | undefined;
    let bestScore = 0;
    for (const candidate of rows) {
      if (
        ordered.has(candidate) ||
        (product && candidate.product.toLowerCase() !== product.toLowerCase())
      )
        continue;
      const hits = matchingAspects(candidate.content, missing);
      const score = hits.length + hits.reduce((n, h) => n + Math.min(0.2, h.length / 100), 0);
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    if (!best) break;
    ordered.add(best);
    const selected = best;
    missing = missing.filter((group) => !matchingAspects(selected.content, [group]).length);
  }
  return [...ordered, ...rows.filter((r) => !ordered.has(r))];
}
