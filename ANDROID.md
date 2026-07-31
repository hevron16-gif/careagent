# CareAgent — Android (US market)

## Ready product APK

| Item | Value |
|------|--------|
| **Package** | `com.careagent.app` |
| **minSdk** | 26 (Android 8.0+) |
| **Release APK** | `CareAgent-v1.0.0.apk` (~85 MB) |
| **Site download** | https://avtodiagnostika-ai.netlify.app/downloads/CareAgent-v1.0.0.apk |
| **GitHub release** | https://github.com/hevron16-gif/careagent/releases/tag/v1.0.0 |

### Install on phone

1. Download the APK on the device (Chrome / Files).
2. Allow install from unknown sources for that app/browser.
3. Open the APK → Install.
4. Launch **CareAgent** → tap 🔑 and paste **xAI** + **ElevenLabs** API keys (stored on device).

On Android, Grok and ElevenLabs call **HTTPS APIs directly** (no web CORS proxy).

## Features in this build

| Feature | Status |
|---------|--------|
| **Languages** | English (US), Español (US), Русский |
| **Multi-device household** | Household code, roles, linked devices |
| **Smart home** | Demo devices (°F thermostat) + provider chips |
| **Voice smart-home** | e.g. “turn on living room lamp”, “set thermostat 72” |
| **SOS / meds / reminders** | In-app |

## Rebuild from source

Requires JDK 17 + Android SDK (platforms 34+, build-tools, NDK matching Flutter).

```powershell
cd C:\Users\User\Desktop\create\careagent
$env:JAVA_HOME = "C:\Android\jdk\jdk-17.0.19+10"
$env:ANDROID_SDK_ROOT = "C:\Android\Sdk"
$env:Path = "$env:JAVA_HOME\bin;$env:ANDROID_SDK_ROOT\platform-tools;C:\Users\User\flutter\bin;" + $env:Path
flutter config --android-sdk $env:ANDROID_SDK_ROOT
flutter pub get
flutter build apk --release
```

Output: `build\app\outputs\flutter-apk\app-release.apk`

Optional compile-time keys (otherwise enter in-app):

```powershell
flutter build apk --release `
  --dart-define=XAI_API_KEY=xai-... `
  --dart-define=ELEVENLABS_API_KEY=sk_...
```

### Notes

- Release is currently signed with the **debug keystore** (sideload OK). Use a real keystore before Play Store.
- R8 minify is **off** because optional ML Kit language packs break shrink; see `android/app/proguard-rules.pro`.
- If Windows says plugins need symlink support: enable **Developer Mode** (`start ms-settings:developers`).
