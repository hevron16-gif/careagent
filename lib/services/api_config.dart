import 'package:flutter/foundation.dart' show kIsWeb;

/// API bases for Grok (xAI) and ElevenLabs.
///
/// **Hosted (sellable) mode:** all clients talk to Netlify care-proxy;
/// server injects XAI_API_KEY — end users do not paste keys.
///
/// **BYOK mode:** user supplies keys; Android may call xAI direct.
class ApiConfig {
  /// Override proxy: `--dart-define=CARE_PROXY_URL=https://...`
  static const String proxyFromEnv = String.fromEnvironment(
    'CARE_PROXY_URL',
    defaultValue: '',
  );

  /// Force hosted product mode (default ON for store builds).
  /// `--dart-define=CARE_HOSTED=true|false`
  static const String hostedFlag = String.fromEnvironment(
    'CARE_HOSTED',
    defaultValue: 'true',
  );

  static const String productionProxy =
      'https://avtodiagnostika-ai.netlify.app/care-proxy';

  static bool get isHostedProduct {
    final v = hostedFlag.trim().toLowerCase();
    return v != 'false' && v != '0' && v != 'no';
  }

  static String get proxyHost {
    if (proxyFromEnv.trim().isNotEmpty) {
      return proxyFromEnv.trim().replaceAll(RegExp(r'/$'), '');
    }
    if (kIsWeb) {
      try {
        final host = Uri.base.host;
        if (host == 'localhost' || host == '127.0.0.1') {
          return 'http://127.0.0.1:8787';
        }
        if (host.contains('avtodiagnostika') || host.contains('netlify.app')) {
          return '${Uri.base.origin}/care-proxy';
        }
      } catch (_) {}
    }
    // Mobile/desktop production: always public hosted proxy when product mode.
    if (isHostedProduct) return productionProxy;
    return 'http://127.0.0.1:8787';
  }

  /// Prefer proxy whenever hosted (including Android) so server keys work.
  static bool get usesProxy => isHostedProduct || kIsWeb;

  static String get xaiBaseUrl =>
      usesProxy ? '$proxyHost/xai/v1' : 'https://api.x.ai/v1';

  static String get elevenBaseUrl =>
      usesProxy ? '$proxyHost/eleven/v1' : 'https://api.elevenlabs.io/v1';

  /// Sent when user has no personal key (server fills real key).
  static const String hostedBearer = 'HOSTED';
}
