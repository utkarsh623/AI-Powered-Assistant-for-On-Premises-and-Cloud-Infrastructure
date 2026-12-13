export interface QuerySignals {
  rawQuery: string;
  normalizedQuery: string;
  detectedProduct: string | null;
  detectedVersion: string | null;
  errorCodes: string[];
  eventIds: string[];
  ports: string[];
  hostRoles: string[];
  exactTerms: string[];
}

const PRODUCT_RULES: ReadonlyArray<{ product: string; patterns: readonly RegExp[] }> = [
  {
    product: 'Citrix',
    patterns: [
      /\bcitrix\b/i,
      /\bvda\b/i,
      /\blistofddcs\b/i,
      /\blistofsids\b/i,
      /\bworkstationagent\b/i,
      /\bdelivery controller\b/i,
      /\bcloud connector\b/i,
    ],
  },
  {
    product: 'Azure',
    patterns: [
      /\bazure\b/i,
      /\bnsg\b/i,
      /\bnetwork security group\b/i,
      /\bprivate endpoint\b/i,
      /\bprivate link\b/i,
      /\bprivatelink\./i,
      /\bnetwork watcher\b/i,
      /\bip flow verify\b/i,
      /\bbastion\b/i,
      /\bvnet\b/i,
    ],
  },
  {
    product: 'Virtualization',
    patterns: [/\bhyper-v\b/i, /\bhypervisor\b/i, /\bvirtual machine\b/i, /\bvm integration\b/i],
  },
  {
    product: 'Windows Server',
    patterns: [
      /\bwindows server\b/i,
      /\bwinrm\b/i,
      /\bactive directory\b/i,
      /\bdomain controller\b/i,
      /\bresolve-dnsname\b/i,
      /\bdns server\b/i,
      /\bcertutil\b/i,
      /\broot ca\b/i,
      /\benterprise ca\b/i,
      /\b0xa8b\b/i,
      /\b0x80090322\b/i,
      /\b0x80070005\b/i,
    ],
  },
  {
    product: 'Networking',
    patterns: [
      /\btcp\/ip\b/i,
      /\bthree-way handshake\b/i,
      /\bnslookup\b/i,
      /\btest-netconnection\b/i,
      /\bipconfig\b/i,
      /\bdns\b/i,
    ],
  },
];

const VERSION_RULES: ReadonlyArray<{ canonical: string; pattern: RegExp }> = [
  { canonical: '2402 LTSR', pattern: /\b2402(?:\s*ltsr)?\b/i },
  { canonical: '2203 LTSR', pattern: /\b2203(?:\s*ltsr)?\b/i },
  { canonical: '2025', pattern: /\bwindows\s+server\s+2025\b|\bserver\s+2025\b|\b2025\b/i },
  { canonical: '2022', pattern: /\bwindows\s+server\s+2022\b|\bserver\s+2022\b|\b2022\b/i },
  { canonical: '2019', pattern: /\bwindows\s+server\s+2019\b|\bserver\s+2019\b|\b2019\b/i },
  { canonical: '2016', pattern: /\bwindows\s+server\s+2016\b|\bserver\s+2016\b|\b2016\b/i },
  { canonical: '2012 R2', pattern: /\b2012\s*r2\b/i },
  { canonical: '2012', pattern: /\bwindows\s+server\s+2012\b|\bserver\s+2012\b/i },
];

const HOST_ROLE_RULES: ReadonlyArray<{ role: string; pattern: RegExp }> = [
  { role: 'Delivery Controller', pattern: /\bdelivery\s+controller\b|\bddc\b/i },
  { role: 'Virtual Delivery Agent (VDA)', pattern: /\bvirtual\s+delivery\s+agent\b|\bvda\b/i },
  { role: 'Cloud Connector', pattern: /\bcloud\s+connector\b/i },
  { role: 'Domain Controller', pattern: /\bdomain\s+controller\b/i },
  { role: 'DNS Server', pattern: /\bdns\s+server\b|\bnameserver\b/i },
  { role: 'DNS Forwarder', pattern: /\bforwarder(?:s)?\b/i },
  { role: 'Azure Bastion', pattern: /\bbastion\b/i },
  { role: 'Private Endpoint', pattern: /\bprivate\s+endpoint\b/i },
  { role: 'Network Security Group', pattern: /\bnetwork\s+security\s+group\b|\bnsg\b/i },
  {
    role: 'Certification Authority',
    pattern:
      /\b(?:enterprise|root|subordinate)?\s*certification\s+authority\b|\broot\s+ca\b|\benterprise\s+ca\b/i,
  },
  { role: 'Hyper-V Host', pattern: /\bhyper-v\s+host\b|\bhyper-v\b/i },
  { role: 'WinRM Host', pattern: /\bwinrm\b/i },
];

const TECHNICAL_IDENTIFIERS: readonly RegExp[] = [
  /\bListOfDDCs\b/gi,
  /\bListOfSIDs\b/gi,
  /\bWorkstationAgent\b/gi,
  /\bResolve-DnsName\b/gi,
  /\bTest-NetConnection\b/gi,
  /\bTest-ComputerSecureChannel\b/gi,
  /\bClear-DnsServerCache\b/gi,
  /\bTLS\s+1\.[0-3]\b/gi,
];

function uniqueStrings(items: readonly string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const item of items) {
    const trimmed = item.trim();
    if (!trimmed) continue;
    const key = trimmed.toLowerCase();
    if (!seen.has(key)) {
      seen.add(key);
      out.push(trimmed);
    }
  }
  return out;
}

export function analyzeQuery(
  rawQuery: string,
  explicitFilters?: { product?: string; version?: string }
): QuerySignals {
  const normalizedQuery = rawQuery.replace(/\s+/g, ' ').trim();

  // 1. Detect error codes (hex, NTSTATUS/browser TLS codes, DNS RCODEs, Citrix states, HTTP errors)
  const errorCodesRaw: string[] = [];
  for (const match of normalizedQuery.matchAll(/\b0x[0-9a-fA-F]{3,16}\b/g)) {
    errorCodesRaw.push(match[0]);
  }
  for (const match of normalizedQuery.matchAll(
    /\b(?:ERR_[A-Z0-9_]+|STATUS_[A-Z0-9_]+|ERROR_[A-Z0-9_]+|NXDOMAIN|SERVFAIL|REFUSED|FORMERR|StuckOnBoot|LastDeregistrationReason)\b/g
  )) {
    errorCodesRaw.push(match[0]);
  }
  for (const match of normalizedQuery.matchAll(
    /\b(?:HTTP|status(?:\s+code)?|error(?:\s+code)?)\s*[:#]?\s*([45]\d{2})\b/gi
  )) {
    if (match[1]) errorCodesRaw.push(match[1]);
  }

  // 2. Detect Windows / system Event IDs
  const eventIdsRaw: string[] = [];
  for (const match of normalizedQuery.matchAll(/\bevent(?:\s+id)?\s*[:#]?\s*(\d{2,5})\b/gi)) {
    if (match[1]) eventIdsRaw.push(match[1]);
  }

  // 3. Detect TCP/UDP port numbers
  const portsRaw: string[] = [];
  for (const match of normalizedQuery.matchAll(
    /\b(?:port|tcp|udp|tcp\/udp|udp\/tcp)\s*[:/#]?\s*(\d{1,5})\b/gi
  )) {
    const num = Number.parseInt(match[1] ?? '', 10);
    if (num >= 1 && num <= 65535) {
      portsRaw.push(String(num));
    }
  }
  for (const match of normalizedQuery.matchAll(/[A-Za-z0-9.-]+:(\d{2,5})\b/g)) {
    const num = Number.parseInt(match[1] ?? '', 10);
    if (num >= 1 && num <= 65535) {
      portsRaw.push(String(num));
    }
  }

  // 4. Detect host roles
  const hostRolesRaw: string[] = [];
  for (const rule of HOST_ROLE_RULES) {
    if (rule.pattern.test(normalizedQuery)) {
      hostRolesRaw.push(rule.role);
    }
  }

  // 5. Detect product & product version (explicit filter wins if provided)
  let detectedProduct = explicitFilters?.product?.trim() || null;
  if (!detectedProduct) {
    for (const rule of PRODUCT_RULES) {
      if (rule.patterns.some((p) => p.test(normalizedQuery))) {
        detectedProduct = rule.product;
        break;
      }
    }
  }

  let detectedVersion = explicitFilters?.version?.trim() || null;
  if (!detectedVersion) {
    for (const rule of VERSION_RULES) {
      if (rule.pattern.test(normalizedQuery)) {
        detectedVersion = rule.canonical;
        break;
      }
    }
  }

  // 6. Preserve exact identifiers for hybrid_search exact_terms leg
  const techMatches: string[] = [];
  for (const regex of TECHNICAL_IDENTIFIERS) {
    for (const m of normalizedQuery.matchAll(regex)) {
      techMatches.push(m[0]);
    }
  }

  const errorCodes = uniqueStrings(errorCodesRaw);
  const eventIds = uniqueStrings(eventIdsRaw);
  const ports = uniqueStrings(portsRaw);
  const hostRoles = uniqueStrings(hostRolesRaw);
  const exactTerms = uniqueStrings([...errorCodes, ...eventIds, ...ports, ...techMatches]);

  return {
    rawQuery,
    normalizedQuery,
    detectedProduct,
    detectedVersion,
    errorCodes,
    eventIds,
    ports,
    hostRoles,
    exactTerms,
  };
}
