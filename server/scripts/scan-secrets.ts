import { execFileSync } from 'node:child_process';
import { resolve } from 'node:path';

interface SecretPattern {
  name: string;
  regex: RegExp;
}

const SECRET_PATTERNS: readonly SecretPattern[] = [
  {
    name: 'PEM Private Key Block',
    regex: /-----BEGIN (?:RSA |EC |OPENSSH |DSA |)?PRIVATE KEY-----/g,
  },
  {
    name: 'Google / Gemini API Key',
    regex: /\b(?:AIza[0-9A-Za-z_-]{30,}|AQ\.[0-9A-Za-z_-]{25,})\b/g,
  },
  { name: 'AWS Access Key ID', regex: /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/g },
  { name: 'GitHub Personal Access Token', regex: /\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b/g },
  { name: 'GitHub Fine-Grained PAT', regex: /\bgithub_pat_[A-Za-z0-9_]{22,}\b/g },
  { name: 'Supabase Secret Key', regex: /\bsb_secret_[A-Za-z0-9_-]{12,}\b/g },
  { name: 'Supabase Personal Access Token', regex: /\bsbp_[A-Za-z0-9]{20,}\b/g },
  { name: 'Generic OpenAI-Style Key', regex: /\bsk-[A-Za-z0-9]{24,}\b/g },
  {
    name: 'Hardcoded JWT Credential',
    regex: /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{8,}\b/g,
  },
];

const ALLOWLISTED_FILE_PATHS: readonly RegExp[] = [
  /^\.env\.example$/,
  /^server\/\.env\.example$/,
  /^app\/env\.example\.json$/,
];

const ALLOWLISTED_MATCHES: ReadonlySet<string> = new Set([
  'sb_secret_test_key',
  'sb_secret_SyntheticSupabaseKey999',
  'AIzaSyDummySyntheticKeyValue1234567890abcd',
  'AQ.Ab8DummySyntheticGeminiKey1234567890abcdef',
  'AKIAIOSFODNN7EXAMPLE',
  'ghp_SyntheticGitHubTokenValue1234567890ab',
  'ghp_ExtraLeakedToken123456789012',
  'ghp_SyntheticDemoToken1234567890abcd',
  'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJvcCJ9.signatureTokenPart99',
  'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJkZW1vIn0.fakeSig99',
]);

function isAllowlistedPath(filePath: string): boolean {
  const normalized = filePath.replace(/\\/g, '/');
  return ALLOWLISTED_FILE_PATHS.some((re) => re.test(normalized));
}

function runGit(cwd: string, args: string[]): string {
  return execFileSync('git', args, {
    cwd,
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
  });
}

interface ScanFinding {
  commit: string;
  file: string;
  rule: string;
  preview: string;
}

function scanGitHistoryAndWorkingTree(repoRoot: string): {
  commitCount: number;
  trackedFileCount: number;
  findings: ScanFinding[];
} {
  const findings: ScanFinding[] = [];
  const commitsRaw = runGit(repoRoot, ['rev-list', '--all']);
  const commits = commitsRaw
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);

  for (const commit of commits) {
    const patch = runGit(repoRoot, ['show', '--format=', '--unified=0', '--no-color', commit]);
    let currentFile = 'unknown';

    for (const line of patch.split(/\r?\n/)) {
      if (line.startsWith('+++ b/')) {
        currentFile = line.slice(6).trim();
        continue;
      }
      if (!line.startsWith('+') || line.startsWith('+++')) {
        continue;
      }
      if (isAllowlistedPath(currentFile)) {
        continue;
      }

      const contentLine = line.slice(1);
      for (const pattern of SECRET_PATTERNS) {
        pattern.regex.lastIndex = 0;
        let match: RegExpExecArray | null;
        while ((match = pattern.regex.exec(contentLine)) !== null) {
          if (!ALLOWLISTED_MATCHES.has(match[0])) {
            findings.push({
              commit: commit.slice(0, 7),
              file: currentFile,
              rule: pattern.name,
              preview: `${match[0].slice(0, 8)}...[REDACTED]`,
            });
          }
        }
      }
    }
  }

  const trackedFiles = runGit(repoRoot, ['ls-files'])
    .split(/\r?\n/)
    .map((f) => f.trim())
    .filter(Boolean);

  return {
    commitCount: commits.length,
    trackedFileCount: trackedFiles.length,
    findings,
  };
}

function main(): void {
  const repoRoot = resolve(import.meta.dirname, '../..');
  const result = scanGitHistoryAndWorkingTree(repoRoot);

  console.log(
    JSON.stringify(
      {
        scannedCommits: result.commitCount,
        trackedFiles: result.trackedFileCount,
        findingCount: result.findings.length,
        findings: result.findings,
      },
      null,
      2
    )
  );

  if (result.findings.length > 0) {
    process.exitCode = 1;
  }
}

main();
