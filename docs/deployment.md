# InfraAssist Production Deployment, Backup, Rollback & Demo-Day Guide

This guide covers end-to-end free-tier deployment across **Supabase**, **Render**, **Firebase Hosting**, and **Signed Android APK**, alongside backup, rollback, cold-start/pausing protections, and the live **Demo-Day Checklist**.

### Live Production Endpoints (Deployed & Smoke-Verified 22 December 2026)
- **Web App (Firebase Hosting `infraassist-5fa92`):** `https://infraassist-5fa92.web.app`
- **API (Render `infraassist-api`):** `https://infraassist-api.onrender.com` (`GET /api/v1/health`)
- **Database / Auth / Storage (Supabase `gpxvvpdzplauknvnugbt`):** `https://gpxvvpdzplauknvnugbt.supabase.co`
- **Smoke verification:** `4/4` checks passed (`API /health` HTTP `200`, `Auth Guard` HTTP `401`, Firebase root & `/chat` SPA rewrite HTTP `200`, CORS `204` allowed / `403` untrusted) plus live browser check (`18/18` HTTP `200`, `0` console errors).

---

## 1. Free-Tier Warnings: Cold Starts, Project Pausing & Email Limits

> [!WARNING]
> **Understand all three free-tier limits before viva/demo day:**
> 1. **Supabase Database Pausing (7 Days):** Free-tier Supabase projects pause automatically after ~7 days without database activity. A paused database rejects all logins and API calls until manually unpaused in the Supabase Dashboard (which takes 1–3 minutes). Run a quick login or `npm run smoke` at least 2 days before and 1 hour before any evaluation/demo.
> 2. **Render Web Service Cold Starts (15 Minutes Idle):** Free Render Node services spin down after 15 minutes of inactivity. The first request after idle takes **25–60 seconds** while Express boots. InfraAssist's Flutter client displays `"Server is waking up"` banners during long cold-start requests, and `npm run smoke` retries `/api/v1/health` automatically for up to `75s`. Always wake the Render `/api/v1/health` URL 10 minutes before a live demo.
> 3. **Supabase Built-In Auth Email Rate Limit (2 Emails/Hour):** Without custom SMTP configured, hosted Supabase projects allow only **2 transactional auth emails per hour** (sign-up confirmations + password resets). Pre-create demo user and admin accounts before demo day, or attach a custom SMTP provider (e.g., Resend) in **Supabase Dashboard -> Project Settings -> Auth -> SMTP Settings**.
> 4. **Zero Automatic Database Backups on Supabase Free Plan:** Supabase Free tier includes **no automated daily snapshots or Point-in-Time Recovery (PITR)**. Follow Section 5 regularly before schema changes or major corpus updates.

---

## 2. Step-by-Step Deployment Setup

### 2.1 Supabase (Database, Migrations, Storage & Auth Redirects)
1. Create a Supabase project in the nearest region (`ap-south-1` Mumbai recommended for India).
2. Authenticate Supabase CLI interactively (never store personal access tokens in the repo) and push migrations:
   ```powershell
   cd "c:\Users\3pm20\OneDrive\Documents\upkar project"
   .\server\node_modules\.bin\supabase.cmd login
   .\server\node_modules\.bin\supabase.cmd --workdir . link --project-ref <your-project-ref>
   .\server\node_modules\.bin\supabase.cmd --workdir . db push --remote
   ```
   *(If managed permissions block `storage.objects` policies from CLI, copy lines 431–482 of `supabase/migrations/20261213151344_rls_grants_and_storage.sql` into the Supabase SQL Editor and run once.)*
3. Configure **Supabase Dashboard -> Authentication -> URL Configuration**:
   - **Site URL:** `https://<your-firebase-project-id>.web.app`
   - **Redirect URLs:**
     - `https://<your-firebase-project-id>.web.app/`
     - `https://<your-firebase-project-id>.web.app/auth/update-password`
     - `io.infraassist.app://confirm-email`
     - `io.infraassist.app://reset-password`
     - `http://localhost:3000/` *(optional local dev)*
     - `http://localhost:3000/auth/update-password` *(optional local dev)*
4. Sign up your admin account via the app or Auth dashboard, then promote it using `supabase/seed.sql` in SQL Editor.
5. Verify live RLS isolation and populate corpus + held-out eval baseline:
   ```powershell
   cd server
   npm run test:rls
   npm run ingest
   npm run eval
   ```

### 2.2 Render (Express 5 API via `render.yaml`)
The root [render.yaml](../render.yaml) blueprint configures `infraassist-api`:
- Root directory: `server`
- Build & start: `npm ci --include=dev && npm run build` -> `npm start` (`0.0.0.0:$PORT`, graceful `SIGTERM` shutdown, `trust proxy = 1` when `NODE_ENV=production`)
- Health check: `/api/v1/health`
- `autoDeploy: false` so pushes to `main` deploy **only after** GitHub Actions tests/audits succeed (via `RENDER_DEPLOY_HOOK_URL`).

**Setup steps:**
1. Create a **Blueprint** or **Web Service** in Render connected to your GitHub repo (`main`).
2. Populate secret environment variables (`sync: false` in `render.yaml`):
   - `SUPABASE_URL`: `https://<your-project-ref>.supabase.co`
   - `SUPABASE_PUBLISHABLE_KEY`: `sb_publishable_...`
   - `SUPABASE_SECRET_KEY`: `sb_secret_...`
   - `GEMINI_API_KEY`: `<your-gemini-api-key>`
   - `ALLOWED_ORIGINS`: `https://<your-firebase-project-id>.web.app,https://<your-firebase-project-id>.firebaseapp.com`
3. Copy Render's **Deploy Hook URL** into GitHub Repository Secrets as `RENDER_DEPLOY_HOOK_URL`.

### 2.3 Firebase Hosting (Flutter Web SPA)
Root [firebase.json](../firebase.json) serves `app/build/web` with an SPA rewrite (`** -> /index.html` for `go_router` routes such as `/auth/update-password`, `/chat`, `/admin`, `/evaluation`, `/logs`) and `no-cache` headers on bootstrap files.

**Manual first-time deploy:**
```powershell
firebase login
firebase projects:create <your-firebase-project-id>   # or use an existing Firebase project
Copy-Item .firebaserc.example .firebaserc              # set your Firebase project ID (keep .firebaserc local if desired)

# Create untracked app/env.prod.json with production Render API & Supabase public values
cd app
flutter build web --release --no-pub --dart-define-from-file=env.prod.json
cd ..
firebase deploy --only hosting
```

### 2.4 Android App (App Name, Icon & Signed Release APK)
- Manifest label (`InfraAssist`), `INTERNET` permission, and deep-link `<intent-filter>` (`io.infraassist.app://confirm-email` and `io.infraassist.app://reset-password`) live in [AndroidManifest.xml](../app/android/app/src/main/res/../../AndroidManifest.xml).
- Branded launcher icons (`mipmap-*` PNGs + `mipmap-anydpi-v26/ic_launcher.xml` adaptive icon) are configured in `app/android/app/src/main/res/`.
- [build.gradle.kts](../app/android/app/build.gradle.kts) reads untracked `app/android/key.properties` OR `INFRAASSIST_KEYSTORE_*` CI env vars and **refuses release builds if signing credentials are missing** so debug keys never sign production APKs.

**Generate your upload keystore outside the repository (`key.properties` & `*.jks` are gitignored):**
```powershell
keytool -genkey -v -keystore "$env:USERPROFILE\infraassist-upload-keystore.jks" `
  -alias infraassist -keyalg RSA -keysize 2048 -validity 10000

Copy-Item app/android/key.properties.example app/android/key.properties
# Edit app/android/key.properties with your local path and passwords (NEVER commit this file)

cd app
flutter build apk --release --dart-define-from-file=env.prod.json
```
Install on a real Android phone over USB (`adb install build/app/outputs/flutter-apk/app-release.apk` or direct APK file transfer) and verify login, streaming answers, source citations, and password reset deep link (`io.infraassist.app://reset-password`).

---

## 3. Test-Gated Continuous Deployment (`.github/workflows/deploy.yml`)

Deployment jobs depend on `verify` (`uses: ./.github/workflows/ci.yml`), which runs `secret-scan` (Gitleaks over full history), `server-ci` (`prettier`, `eslint`, `tsc`, Vitest, `npm audit --audit-level=moderate`, `npm run audit:secrets`, `tsc` build), and `app-ci` (`dart format`, `flutter analyze`, `flutter test`, headless `integration_test`, Web build). **Nothing deploys if any check fails.**

To enable automatic deployment on push to `main`:
1. GitHub **Repository Variables** (`Settings -> Secrets and variables -> Actions -> Variables`):
   - `ENABLE_AUTO_DEPLOY`: `true`
   - `SUPABASE_PROJECT_REF`, `FIREBASE_PROJECT_ID`, `PROD_SUPABASE_URL`, `PROD_API_BASE_URL`, `PROD_WEB_URL`
2. GitHub **Repository Secrets**:
   - `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD`, `RENDER_DEPLOY_HOOK_URL`, `FIREBASE_SERVICE_ACCOUNT`, `PROD_SUPABASE_PUBLISHABLE_KEY`
   - Android signing: `ANDROID_KEYSTORE_BASE64` (base64 of `.jks`), `INFRAASSIST_KEYSTORE_PASSWORD`, `INFRAASSIST_KEY_ALIAS`, `INFRAASSIST_KEY_PASSWORD`

---

## 4. Live URL & Real Phone Smoke Verification

Run the automated cold-start-aware deployment smoke suite:
```powershell
cd server
npm run smoke -- `
  --api "https://<your-render-service>.onrender.com" `
  --web "https://<your-firebase-project>.web.app" `
  --supabase-url "https://<your-project-ref>.supabase.co" `
  --supabase-key "<sb_publishable_...>" `
  --email "<demo-user@example.com>" `
  --password "<demo-password>" `
  --question "How do I troubleshoot DNS Event ID 1014 on Windows Server 2022?"
```
Verify exit code `0` and all 6 checks (`API /health`, `Auth Guard`, `Firebase Web Root & SPA Rewrite`, `CORS Origin Policy`, `Live Auth + /me`, `Live Grounded SSE /chat`).

---

## 5. Manual Database Backup & Service Rollback Steps

### 5.1 Database Backup (Required Before Schema Changes or Evaluations)
*(Use `pg_dump` or Supabase CLI using the **direct Postgres connection string** from Supabase Dashboard -> Database Settings; store backups outside the Git repository.)*
```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\infraassist-backups" | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmm"

# Dump schema + data (custom compressed archive)
.\server\node_modules\.bin\supabase.cmd --workdir . db dump --linked -f "$env:USERPROFILE\infraassist-backups\schema-$stamp.sql"
.\server\node_modules\.bin\supabase.cmd --workdir . db dump --linked --data-only -f "$env:USERPROFILE\infraassist-backups\data-$stamp.sql"

# Export evaluation tables cleanly via API/Admin screen CSV export and archive curated docs
```

### 5.2 Database Restore
```powershell
# Inspect dump before applying; restore into a fresh or reset database via psql:
# psql "<DIRECT_POSTGRES_URI>" -f "$env:USERPROFILE\infraassist-backups\schema-<stamp>.sql"
# psql "<DIRECT_POSTGRES_URI>" -f "$env:USERPROFILE\infraassist-backups\data-<stamp>.sql"
```
*(Because embeddings are deterministic from source documents, you can also re-populate `documents` and `chunks` anytime by running `cd server; npm run ingest` against raw files or `eval/corpus_manifest.json`.)*

### 5.3 Application Rollback
- **Firebase Hosting Web SPA (instant rollback):**
  ```powershell
  firebase hosting:rollback
  ```
  *(Or select a prior release in Firebase Console -> Hosting -> Release history -> Roll back.)*
- **Render API:** Render Dashboard -> `infraassist-api` -> Events/Deploys -> click **Redeploy / Rollback to last good deploy** (or `git revert <bad-sha>` and push to `main`).
- **Database Schema:** Prefer forward-fix migrations (`supabase migration new fix_...`). Only drop/recreate tables using verified backups.
- **Android APK:** Bump `version` (`1.0.1+2`) in `app/pubspec.yaml`, rebuild signed `app-release.apk`, and redistribute.

---

### AI availability

Interactive chat and approved log analysis use the configured Gemini model first. When the primary is `gemini-3.5-flash-lite`, a transient overload before the first token can use `gemini-3.1-flash-lite` on attempt two. Set `GEMINI_FALLBACK_MODEL=off` to disable the switch or specify an available replacement. Evaluation runs launched through the admin dashboard stay on one model. All generation attempts share a single deadline and a maximum of three calls. Once streaming has begun, a transient overload can restart once on the same model after discarding the draft. Safety blocks, rate limits and cancellations never trigger a switch. Watch terminal error events as well as HTTP errors.

### Account deletion and privacy controls

Deploy `supabase/functions/delete-account/index.ts` to the same project as Auth using `supabase functions deploy delete-account --project-ref <project-ref>` from the repository root. Keep JWT verification enabled. Database migrations alone do not deploy functions. Only the Edge Function uses the server-side service role. The app reauthenticates through Supabase Auth and never sends the password to Render.

Confirm that anonymous requests return 401, a mismatched confirmation is rejected and a disposable standard user can remove their own profile, chats and feedback. Never test deletion using an operator or an administrator account. Verify the return to sign-in on the web and on Android. For a new site, update the privacy link in `app/lib/features/auth/account_privacy.dart` and verify `/privacy.html#delete-account` before distribution.

For this deployment, Gmail SMTP was tested for low-volume confirmation. Check the actual Auth limits in Supabase before inviting more users. Use a monitored sender and review negative feedback tagged `[Safety report]` in the administrator dashboard.

## 6. Demo-Day Checklist

- [ ] **T-24 Hours:** Confirm Supabase project is active (not paused); run manual DB backup (`db dump`); confirm at least one admin account and one non-admin test account sign in cleanly; verify all demo documents (`Windows Server`, `Azure`, `Citrix`, `Networking`) show status `ready` and coverage report is populated.
- [ ] **T-1 Hour:** Trigger `GET https://<render-api>/api/v1/health` or run `npm run smoke` to wake Render free tier from cold start; confirm Gemini API free-tier quota is intact; keep an offline local fallback recording/CSV export from `eval/runs/` on disk.
- [ ] **T-15 Minutes:** Test both the live **Firebase Hosting Web URL** in Chrome and the **signed release APK** on a real Android phone over mobile/Wi-Fi data across the 4 thesis demo scenarios (DNS resolution failure `1014`, unreachable service endpoint, certificate warning, Citrix VDA `1022` registration failure), plus one deliberately unsupported refusal question and one synthetic log redaction approval flow.
- [ ] **Avoid Hitting Rate Limits Live:** Do **not** trigger password resets repeatedly during the presentation (Supabase default built-in SMTP allows only 2 auth emails/hour).
