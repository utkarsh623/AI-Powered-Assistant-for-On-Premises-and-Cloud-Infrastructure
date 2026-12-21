export interface RedactionBreakdown {
  passwords: number;
  keysAndTokens: number;
  emails: number;
  ips: number;
  hostnames: number;
}

export interface LogRedactionResult {
  redactedText: string;
  redactionCount: number;
  breakdown: RedactionBreakdown;
}

const KNOWN_SAFE_HOST_LITERALS = new Set([
  'localhost',
  '127.0.0.1',
  '0.0.0.0',
  'unknown',
  'none',
  'null',
  'n/a',
  'default',
  'local',
]);

const PRIVATE_KEY_BLOCK_RE =
  /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/g;

// Provider keys & tokens (aligned with Gitleaks ruleset + Gemini AQ. authorization keys)
const GEMINI_KEY_RE = /\b(?:AIza[0-9A-Za-z_-]{30,}|AQ\.[0-9A-Za-z_-]{25,})\b/g;
const AWS_ACCESS_KEY_RE = /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/g;
const GITHUB_TOKEN_RE = /\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/g;
const SUPABASE_KEY_RE = /\b(?:sb_secret_|sb_publishable_|sbp_)[A-Za-z0-9_-]{10,}\b/g;
const SK_PREFIX_KEY_RE = /\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{12,}|\bsk-[A-Za-z0-9_-]{18,}\b/g;
const BEARER_HEADER_RE = /\b(Authorization\s*:\s*Bearer|Bearer)\s+[A-Za-z0-9\-._~+/]+=*/gi;
const JWT_TOKEN_RE = /\beyJ[A-Za-z0-9_-]{6,}\.[A-Za-z0-9_-]{6,}\.[A-Za-z0-9_-]{6,}\b/g;
const AZURE_STORAGE_OR_SAS_RE =
  /\b(SharedAccessKey|AccountKey|sig|sv|client_secret|shared_secret)\s*=\s*([^\s;&"']+)/gi;

// URI user:password@ credentials
const URI_CREDENTIALS_RE = /([a-zA-Z][a-zA-Z0-9+.-]*:\/\/)([^:/\s@]+):([^@\s]+)@/g;

// Key-value password & secret assignments (CLI flags, env lines, XML/JSON, key=val, key: val)
const KV_PASSWORD_RE =
  /(["']?\b(?:password|passwd|pwd|passphrase|user_pass|admin_pass|bind_pw|secret_password)\b["']?\s*(?:[:=]|=>)\s*)(["']?)([^"'\r\n,;\s}{]+(?:\s+[^"'\r\n,;}{]+)?)\2(?=$|[\s,;\r\n}{])/gi;

const KV_PASSWORD_SIMPLE_RE =
  /(["']?(?:--?password|-pwd|-p|password|passwd|pwd|pass)\b["']?(?:\s*[:=]\s*|\s+))(["'])([^"'\r\n]+)\2|(["']?\b(?:password|passwd|pwd|passphrase)\b["']?\s*[:=]\s*)([^\s"'\r\n,;}{]+)/gi;

const KV_TOKEN_KEY_RE =
  /(["']?\b(?:api[_-]?key|apikey|secret[_-]?key|secret|client[_-]?secret|access[_-]?token|refresh[_-]?token|auth[_-]?token|session[_-]?token|private[_-]?key|token|x-api-key)\b["']?\s*[:=]\s*)(["']?)([^\s"'\r\n,;}{]+)\2/gi;

// Email addresses
const EMAIL_RE = /\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,24}\b/g;

// IPv4 addresses (validates 0-255 octets, preserves optional :port suffix)
const IPV4_RE =
  /\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b(?=(?::\d{1,5})?(?:$|[^0-9.]))/g;

// IPv6 literals (full or compressed with `::` or >=3 colons so HH:MM:SS timestamps never match)
const IPV6_RE =
  /(?<![A-Za-z0-9:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,6}(?::[0-9a-fA-F]{1,4}){1,6}|(?:[0-9a-fA-F]{1,4}:){1,7}:|:(?::[0-9a-fA-F]{1,4}){1,7}|::(?:[0-9a-fA-F]{1,4}:){0,5}[0-9a-fA-F]{1,4})(?![A-Za-z0-9:])/g;

// Hostnames: UNC \\HOST\share, XML <Computer>HOST</Computer>, explicit Host/Server/ComputerName fields, and FQDNs
const UNC_HOST_RE = /(\\\\)([A-Za-z0-9][A-Za-z0-9._-]{1,100})(?=\\)/g;
const XML_COMPUTER_TAG_RE =
  /(<(?:Computer|MachineName|HostName|TargetServerName)>)([^<\r\n]+)(<\/(?:Computer|MachineName|HostName|TargetServerName)>)/gi;
const KV_HOSTNAME_RE =
  /\b(host(?:name)?|computer(?:name)?|server(?:name)?|target[_-]?host|client[_-]?host|machine(?:name)?|ddc|node(?:name)?|fqdn)\s*([:=])\s*(?!\[REDACTED)([A-Za-z0-9][A-Za-z0-9._-]{1,120})(?=$|[\s,;\r\n)'"\]}>])/gi;

const FQDN_RE =
  /\b(?:[a-zA-Z0-9-]{1,63}\.)+(?:internal|local|corp|lan|intranet|home|arpa|ad|com|net|org|edu|gov|io|co|uk|de|in|msft|citrix|cloud|azure)\b(?=(?::\d{1,5})?(?:$|[\s:/,;)'"\]}>]))/gi;

/**
 * Redacts passwords, API keys/tokens, emails, IPv4/IPv6 addresses, and hostnames
 * in-memory before any external retrieval or LLM call.
 */
export function redactLogContent(rawContent: string): LogRedactionResult {
  const breakdown: RedactionBreakdown = {
    passwords: 0,
    keysAndTokens: 0,
    emails: 0,
    ips: 0,
    hostnames: 0,
  };

  let text = rawContent;

  const track = (
    bucket: keyof RedactionBreakdown,
    re: RegExp,
    replacer: string | ((...args: string[]) => string)
  ): void => {
    if (typeof replacer === 'string') {
      text = text.replace(re, () => {
        breakdown[bucket] += 1;
        return replacer;
      });
    } else {
      text = text.replace(re, (...matches) => {
        const result = replacer(...(matches as string[]));
        if (result !== matches[0]) {
          breakdown[bucket] += 1;
        }
        return result;
      });
    }
  };

  // 1. Private key PEM blocks and provider credentials
  track('keysAndTokens', PRIVATE_KEY_BLOCK_RE, '[REDACTED_PRIVATE_KEY]');
  track('keysAndTokens', GEMINI_KEY_RE, '[REDACTED_API_KEY]');
  track('keysAndTokens', AWS_ACCESS_KEY_RE, '[REDACTED_KEY]');
  track('keysAndTokens', GITHUB_TOKEN_RE, '[REDACTED_TOKEN]');
  track('keysAndTokens', SUPABASE_KEY_RE, '[REDACTED_KEY]');
  track('keysAndTokens', SK_PREFIX_KEY_RE, '[REDACTED_API_KEY]');
  track('keysAndTokens', BEARER_HEADER_RE, (_m, prefix) => `${prefix} [REDACTED_TOKEN]`);
  track('keysAndTokens', JWT_TOKEN_RE, '[REDACTED_TOKEN]');
  track('keysAndTokens', AZURE_STORAGE_OR_SAS_RE, (_m, keyName) => `${keyName}=[REDACTED_KEY]`);

  // 2. Passwords inside URIs and key-value flags/JSON
  track(
    'passwords',
    URI_CREDENTIALS_RE,
    (_m, scheme) => `${scheme}[REDACTED_USER]:[REDACTED_PASSWORD]@`
  );
  track('passwords', KV_PASSWORD_SIMPLE_RE, (_m, qPrefix, quote, _qVal, uPrefix, _uVal) => {
    if (qPrefix !== undefined) {
      return `${qPrefix}${quote}[REDACTED_PASSWORD]${quote}`;
    }
    return `${uPrefix}[REDACTED_PASSWORD]`;
  });
  track('passwords', KV_PASSWORD_RE, (_m, prefix, quote, val) => {
    if (val.startsWith('[REDACTED')) return _m;
    return `${prefix}${quote}[REDACTED_PASSWORD]${quote}`;
  });

  // 3. Generic API keys / secrets / tokens
  track('keysAndTokens', KV_TOKEN_KEY_RE, (_m, prefix, quote, val) => {
    if (val.startsWith('[REDACTED')) return _m;
    return `${prefix}${quote}[REDACTED_TOKEN]${quote}`;
  });

  // 4. Email addresses
  track('emails', EMAIL_RE, '[REDACTED_EMAIL]');

  // 5. IPv4 and IPv6 addresses
  track('ips', IPV4_RE, '[REDACTED_IP]');
  track('ips', IPV6_RE, '[REDACTED_IP]');

  // 6. Hostnames, UNC paths, Event Log Computer tags, and FQDNs
  track('hostnames', UNC_HOST_RE, (_m, slashes) => `${slashes}[REDACTED_HOST]`);
  track(
    'hostnames',
    XML_COMPUTER_TAG_RE,
    (_m, open, _host, close) => `${open}[REDACTED_HOST]${close}`
  );
  track('hostnames', KV_HOSTNAME_RE, (full, key, sep, value) => {
    if (KNOWN_SAFE_HOST_LITERALS.has(value.toLowerCase())) {
      return full;
    }
    // Preserve product names like "Windows Server 2022" if somehow matched via "server:" without host-like token
    if (/^\d+$/.test(value)) {
      return full;
    }
    return `${key}${sep}[REDACTED_HOST]`;
  });
  track('hostnames', FQDN_RE, (host) => {
    if (KNOWN_SAFE_HOST_LITERALS.has(host.toLowerCase())) {
      return host;
    }
    return '[REDACTED_HOST]';
  });

  const redactionCount =
    breakdown.passwords +
    breakdown.keysAndTokens +
    breakdown.emails +
    breakdown.ips +
    breakdown.hostnames;

  return {
    redactedText: text,
    redactionCount,
    breakdown,
  };
}
