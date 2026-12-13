import { runLiveSmokeChecks } from '../src/utils/smoke.js';

function getArg(flag: string): string | undefined {
  const idx = process.argv.indexOf(flag);
  if (idx === -1 || idx + 1 >= process.argv.length) {
    return undefined;
  }
  const value = process.argv[idx + 1]?.trim();
  return value && value.length > 0 ? value : undefined;
}

async function main(): Promise<void> {
  const apiBaseUrl = getArg('--api') ?? process.env.SMOKE_API_URL;
  if (!apiBaseUrl) {
    console.error(
      'Usage: npm run smoke -- --api https://<service>.onrender.com [--web https://<app>.web.app] [--question "..."]'
    );
    process.exitCode = 1;
    return;
  }

  const webBaseUrl = getArg('--web') ?? process.env.SMOKE_WEB_URL;
  const supabaseUrl = getArg('--supabase-url') ?? process.env.SUPABASE_URL;
  const supabasePublishableKey = getArg('--supabase-key') ?? process.env.SUPABASE_PUBLISHABLE_KEY;
  const email = getArg('--email') ?? process.env.SMOKE_EMAIL;
  const password = getArg('--password') ?? process.env.SMOKE_PASSWORD;
  const question = getArg('--question');

  const summary = await runLiveSmokeChecks({
    apiBaseUrl,
    ...(webBaseUrl !== undefined ? { webBaseUrl } : {}),
    ...(supabaseUrl !== undefined ? { supabaseUrl } : {}),
    ...(supabasePublishableKey !== undefined ? { supabasePublishableKey } : {}),
    ...(email !== undefined ? { email } : {}),
    ...(password !== undefined ? { password } : {}),
    ...(question !== undefined ? { question } : {}),
  });

  console.log(JSON.stringify(summary, null, 2));
  if (!summary.passed) {
    process.exitCode = 1;
  }
}

void main();
