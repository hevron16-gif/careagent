import 'package:flutter/foundation.dart' show kIsWeb;

/// API bases for Grok (xAI) and ElevenLabs.
///
/// - **Android / iOS / desktop:** direct HTTPS (no CORS).
/// - **Web local (localhost):** `http://127.0.0.1:8787` (tools/care_proxy.py).
/// - **Web production (Netlify etc.):** public CORS proxy on Render.
class ApiConfig {
  /// Override: `--dart-define=CARE_PROXY_URL=https://your-proxy.onrender.com`
  static const String proxyFromEnv = String.fromEnvironment(
    'CARE_PROXY_URL',
    defaultValue: '',
  );

  /// Public CORS proxy (deploy tools/care_proxy.py to Render).
  static const String productionProxy =
      'https://careagent-cors-proxy.onrender.com';

  static String get proxyHost {
    if (proxyFromEnv.trim().isNotEmpty) {
      return proxyFromEnv.trim().replaceAll(RegExp(r'/$'), '');
    }
    if (!kIsWeb) return 'http://127.0.0.1:8787';
    try {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        return 'http://127.0.0.1:8787';
      }
    } catch (_) {}
    return productionProxy;
  }

  /// xAI Chat Completions base (…/v1)
  static String get xaiBaseUrl =>
      kIsWeb ? '$proxyHost/xai/v1' : 'https://api.x.ai/v1';

  /// ElevenLabs API base (…/v1)
  static String get elevenBaseUrl =>
      kIsWeb ? '$proxyHost/eleven/v1' : 'https://api.elevenlabs.io/v1';

  static bool get usesProxy => kIsWeb;
}
