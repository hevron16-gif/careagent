# CareAgent — Android (US market)

## What is ready in the app

| Feature | Status |
|---------|--------|
| **Languages** | English (US), Español (US), Русский — onboarding + EN/ES/RU toggle |
| **Multi-device household** | Household code, roles (senior / caregiver / tablet), linked device list |
| **Smart home** | Demo devices (lights, thermostat °F, lock, plug) + provider chips for Google Home, Alexa, SmartThings, Home Assistant (OAuth next) |
| **Voice smart-home** | e.g. “turn on living room lamp”, “set thermostat 72”, “lock door” |
| **Android package** | `com.careagent.app`, minSdk 26, permissions for mic/network/BLE/location/notifications |

## Build APK (requires Android SDK)

This machine currently has **no Android SDK** (`flutter doctor` → Android toolchain missing).

1. Install [Android Studio](https://developer.android.com/studio)
2. SDK Platform 34+, build-tools, accept licenses
3. Then:

```powershell
cd C:\Users\User\Desktop\create\careagent
flutter config --android-sdk "C:\Users\User\AppData\Local\Android\Sdk"
flutter pub get
flutter build apk --release `
  --dart-define=XAI_API_KEY=xai-... `
  --dart-define=ELEVENLABS_API_KEY=sk_...
```

APK: `build\app\outputs\flutter-apk\app-release.apk`

### Debug on USB device

```powershell
flutter devices
flutter run -d <deviceId> --dart-define=XAI_API_KEY=... --dart-define=ELEVENLABS_API_KEY=...
```

**Note:** On Android, Grok and ElevenLabs call **HTTPS APIs directly** (no Chrome CORS proxy). Proxy `8787` is only for web/Chrome.

## Multi-device model

1. Open **Devices** (phone icon in app bar)
2. Device A: **Create household code** → share 6-char code
3. Device B: enter code → **Connect**
4. Roles:
   - **Senior** — primary user
   - **Caregiver** — family dashboard
   - **Home tablet** — fixed display

Local storage is Hive. Cloud sync (Firebase / your backend) can replace `DevicePairingService` without changing the UI.

## Smart home (US)

1. Open **Smart home** (house icon)
2. Demo mode works offline (Nest-style thermostat in °F, locks, lights)
3. Enable provider chips for real ecosystems; OAuth wiring is the next implementation step:
   - Google Home Graph
   - Alexa Account Linking
   - SmartThings REST
   - Home Assistant long-lived token

## Product roadmap (recommended next)

1. Firebase Auth + Firestore household sync
2. FCM push for caregiver alerts / SOS
3. Google Home / Alexa production OAuth
4. Play Store listing (EN + ES)
5. Accessibility: large text, TalkBack, high contrast
