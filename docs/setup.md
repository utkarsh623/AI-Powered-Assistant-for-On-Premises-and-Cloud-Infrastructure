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
Once your free Supabase project is created and `server/.env` is populated with `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, and `SUPABASE_SECRET_KEY`:

```powershell
# Link project and push migrations
cd "c:\Users\3pm20\OneDrive\Documents\upkar project"
.\server\node_modules\.bin\supabase.cmd --workdir . link --project-ref <your-project-ref>
.\server\node_modules\.bin\supabase.cmd --workdir . db push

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
