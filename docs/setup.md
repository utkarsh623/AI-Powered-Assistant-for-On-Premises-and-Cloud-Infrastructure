# Local Setup Guide

## Prerequisites
- **Node.js:** `22.x` or newer (verified locally on `v24.18.0`) and `npm`
- **Flutter SDK:** `3.38.x` stable (Dart SDK included)
- **Git:** `2.x` or newer
- **Optional CLIs (later phases / local checks):** `supabase`, `gitleaks`, `firebase-tools`, OpenJDK 21 + Android SDK

## 1. Environment Configuration
1. Copy the server template and fill in real values locally (never commit `.env`):
   ```powershell
   Copy-Item server/.env.example server/.env
   ```
2. Copy the Flutter define template for local runs:
   ```powershell
   Copy-Item app/env.example.json app/env.json
   ```

## 2. Server (`/server`) Verification Commands
```powershell
cd server
npm ci
npm run format:check
npm run lint
npm run typecheck
npm test
npm run build
```

## 3. Flutter App (`/app`) Verification Commands
```powershell
cd app
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter build web --no-pub
```

## 4. Supabase Migrations & Live RLS Tests (`/supabase` & `/server`)

Apply all migrations through `20261224230539_shared_ai_daily_usage.sql` before the API rollout. Chat and approved log analysis reserve one daily slot using the same PostgreSQL profile lock. The private counter stores only the account ID, UTC day and total. The next day's first reservation replaces that row. Deleting a conversation does not restore quota. Previously unpersisted log counts cannot be imported during the first rollout.

Each API process admits six active interactive requests by default, with room for twelve more to wait up to six seconds. Each user may have two active or waiting. Saturation returns HTTP 429 and Retry-After before charging the daily quota. Set `AI_MAX_ACTIVE` between 1 and 64 to tune capacity after load testing. Minute limits and queue capacity remain per process. Account for all replicas and background evaluations when budgeting provider capacity.

Hybrid retrieval prioritizes passages for distinct technical concepts while keeping the highest-ranked result for evidence gating. A short provider-directed rate-limit delay of up to 15 seconds can be retried once on the original model before any text is emitted, within the existing generation deadline. Daily quota exhaustion without a short retry window still returns a provider error.

Apply `20261223012000_chat_turns.sql` before deploying the API. Chat uses `begin_chat_turn` for quota checks, recent context and the question, and `save_chat_answer` to save the reply with its citations. Both functions run with the signed-in user's permissions. From `server`, run `npm run test:rls -- tests/chatTurns.integration.test.ts` to check isolation, concurrent quota use and rollback. This test creates and removes two temporary users.

Also apply `20261223091500_current_profile.sql` before deploying the API. Each authenticated request checks the session and fetches the caller's profile in parallel. The API rejects mismatched identities and never caches roles.

Each API process can keep the last verified first answer per user in memory for 90 seconds, for up to 64 users. Only identical questions in new grounded chats with the same model, filters, prompt and sources can reuse an answer. The API still checks quota, retrieves current sources, verifies citations and saves a separate turn. Feedback and conversation deletion clear the user's entry on the handling instance. The streamed `done` event includes `reused` for generated and reused answers.

Once your free Supabase project is created and `server/.env` is populated with `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, and `SUPABASE_SECRET_KEY`:

```powershell
# Link project and push migrations
cd "c:\Users\3pm20\OneDrive\Documents\upkar project"
.\server\node_modules\.bin\supabase.cmd --workdir . link --project-ref <your-project-ref>
.\server\node_modules\.bin\supabase.cmd --workdir . db push --remote

# Sign up your admin account first, then promote in Supabase SQL Editor using supabase/seed.sql

# Run live RLS isolation and hybrid_search verification tests
cd server
npm run test:rls
```

*(Note: If `supabase db push` encounters a managed ownership error on `storage.objects` policies, run the `storage.objects` policy block directly in the Supabase Dashboard SQL Editor.)*

## 5. Bulk Document Ingestion & Coverage CLI (`/server`)
```powershell
cd server

# Preview curated 20-document corpus manifest offline
npm run coverage -- --manifest

# Dry-run extraction and chunking without DB/Gemini calls (e.g. first 3 URLs)
npm run ingest -- --dry-run --limit 3

# Live bulk ingestion into Supabase + Gemini (requires server/.env)
npm run ingest
npm run ingest   # Second run skips unchanged documents by content_hash
npm run coverage
```

## 6. Retrieval Benchmark CLI (`/server`)
```powershell
cd server

# Compare keyword, semantic, and hybrid modes across the 12-query set
# (fetches the 20 curated docs and uses deterministic local projection when offline)
npm run benchmark:retrieval

# Run live against Supabase hybrid_search + Gemini embeddings (requires server/.env)
npm run benchmark:retrieval -- --live
```

## 7. Flutter Web & Android App (`/app`)
Create a local untracked `app/env.json` copied from `app/env.example.json`:
```json
{
  "SUPABASE_URL": "https://your-project-ref.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_...",
  "API_BASE_URL": "http://localhost:8080"
}
```
*(When testing Android emulator against local Express, set `API_BASE_URL` to `http://10.0.2.2:8080`.)*

Add these **Redirect URLs** in **Supabase Dashboard -> Authentication -> URL Configuration**:
- Local Web: `http://localhost:3000/` and `http://localhost:3000/auth/update-password` (matching `flutter run -d chrome --web-port=3000`)
- Production Web: `https://<your-firebase-site>.web.app/` and `https://<your-firebase-site>.web.app/auth/update-password`
- Android deep links: `io.infraassist.app://confirm-email` and `io.infraassist.app://reset-password`

Use the production web root as the Site URL. Keep the Supabase confirmation URL in the email templates so the service can verify the link before redirecting. Web signup and resend use the web root. Android signup and resend use `io.infraassist.app://confirm-email`. Only a verified recovery session opens the password update screen. Verify both Android URLs in the hosted allowlist. A missing confirmation URL can send Android users to the website even if the installed app handles the link. Keep existing production redirects when adding an entry.

### Confirmation emails and rate limits

For a public release, configure a [verified SMTP sender](https://supabase.com/docs/guides/auth/auth-smtp) in the hosted project's Authentication settings. Keep credentials in the provider settings. Disable link tracking for sign-in emails, keep email confirmation enabled, and review **Authentication → Rate Limits → Emails sent** after saving. The built-in sender has a shared project limit and recipient restrictions. Editing the local development configuration will not raise its hosted limit.

The app waits 60 seconds after sending a link to an address. A rejected email request with a specific wait time uses that countdown. A request with no retry time pauses email sends across screens for at least a minute. The countdown controls when the user can retry. The provider may still be at capacity. There are no automatic retries. For a blocked resend, use the last delivered link on the device that requested it.

To verify Android signup, create a fresh account in the signed app, open the delivered confirmation link in Chrome on that Android device and check that InfraAssist shows Chat. Test password recovery separately. A signup error with code `over_email_send_rate_limit` appears in the project's Auth logs. Keep links, tokens and account details out of logs and issue reports.

Run tests and platform builds:
```powershell
cd app
flutter analyze
flutter test
flutter run -d chrome --dart-define-from-file=env.json
flutter build web --dart-define-from-file=env.json
flutter build apk --debug --dart-define-from-file=env.json
```

## 8. Production Deployment (Phase 12)
For live cloud deployment (**Supabase**, **Render**, **Firebase Hosting**, **Signed Android APK**), test-gated CI/CD (`.github/workflows/deploy.yml`), manual free-tier database backups/rollbacks, cold-start/pausing protections, live smoke testing (`npm run smoke`), and the demo-day checklist, see [docs/deployment.md](./deployment.md).
