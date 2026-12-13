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
