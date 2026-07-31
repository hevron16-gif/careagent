import 'package:hive_flutter/hive_flutter.dart';

/// App settings: onboarding, language, Grok API key.
class SettingsService {
  static const _boxName = 'app_settings';

  /// Compile-time key: `flutter run --dart-define=XAI_API_KEY=...`
  static const String compileTimeApiKey = String.fromEnvironment(
    'XAI_API_KEY',
    defaultValue: '',
  );

  late Box _box;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  bool get onboardingDone =>
      _box.get('onboardingDone', defaultValue: false) as bool;

  Future<void> setOnboardingDone(bool value) async {
    await _box.put('onboardingDone', value);
  }

  /// Family code create/join shown once after onboarding (kids setup).
  bool get familySetupDone =>
      _box.get('familySetupDone', defaultValue: false) as bool;

  Future<void> setFamilySetupDone(bool value) async {
    await _box.put('familySetupDone', value);
  }

  /// 'en' | 'es' | 'ru' — US-first default English.
  String get languageCode {
    final raw = (_box.get('languageCode', defaultValue: 'en') as String)
        .toLowerCase()
        .trim();
    if (raw == 'es' || raw == 'ru' || raw == 'en') return raw;
    // Legacy: older builds stored only ru/en via isRu.
    return raw == 'ru' ? 'ru' : 'en';
  }

  bool get isRu => languageCode == 'ru';
  bool get isEs => languageCode == 'es';
  bool get isEn => languageCode == 'en';

  /// BCP-47-ish locale for speech engines.
  String get speechLocaleId {
    switch (languageCode) {
      case 'es':
        return 'es_US';
      case 'ru':
        return 'ru_RU';
      default:
        return 'en_US';
    }
  }

  Future<void> setLanguageCode(String code) async {
    final c = code.toLowerCase().trim();
    final next = (c == 'es' || c == 'ru') ? c : 'en';
    await _box.put('languageCode', next);
  }

  bool get remindersEnabled =>
      _box.get('remindersEnabled', defaultValue: true) as bool;

  Future<void> setRemindersEnabled(bool value) async {
    await _box.put('remindersEnabled', value);
  }

  /// Stored xAI API key (Hive). Prefer env/dart-define when present.
  String get storedApiKey =>
      (_box.get('xaiApiKey', defaultValue: '') as String).trim();

  Future<void> setApiKey(String key) async {
    await _box.put('xaiApiKey', key.trim());
  }

  /// Effective key: dart-define → user key → HOSTED (server-side proxy).
  String get apiKey {
    if (compileTimeApiKey.trim().isNotEmpty) {
      return compileTimeApiKey.trim();
    }
    if (storedApiKey.isNotEmpty) return storedApiKey;
    // Sellable product: backend injects the real xAI key.
    if (useHostedBackend) return 'HOSTED';
    return '';
  }

  bool get hasApiKey => apiKey.isNotEmpty;

  /// Product uses Netlify proxy with server keys (no user paste required).
  bool get useHostedBackend {
    final raw = (_box.get('useHostedBackend', defaultValue: true) as bool);
    return raw;
  }

  Future<void> setUseHostedBackend(bool value) async {
    await _box.put('useHostedBackend', value);
  }

  /// senior | caregiver — drives simplified UI.
  String get appRole {
    final r = (_box.get('appRole', defaultValue: 'senior') as String)
        .trim()
        .toLowerCase();
    return (r == 'caregiver') ? 'caregiver' : 'senior';
  }

  Future<void> setAppRole(String role) async {
    final r = role.trim().toLowerCase();
    await _box.put('appRole', r == 'caregiver' ? 'caregiver' : 'senior');
  }

  /// free | family_trial | family — commercial shell.
  String get subscriptionPlan {
    final p = (_box.get('subscriptionPlan', defaultValue: 'family_trial')
            as String)
        .trim()
        .toLowerCase();
    if (p == 'free' || p == 'family') return p;
    return 'family_trial';
  }

  Future<void> setSubscriptionPlan(String plan) async {
    final p = plan.trim().toLowerCase();
    await _box.put(
      'subscriptionPlan',
      (p == 'free' || p == 'family') ? p : 'family_trial',
    );
  }

  bool get isPremiumFamily =>
      subscriptionPlan == 'family' || subscriptionPlan == 'family_trial';

  /// Grok model id (default grok-4.5).
  String get grokModel =>
      (_box.get('grokModel', defaultValue: 'grok-4.5') as String).trim();

  Future<void> setGrokModel(String model) async {
    final m = model.trim();
    await _box.put('grokModel', m.isEmpty ? 'grok-4.5' : m);
  }

  // ——— TTS engine: offline (device, free) | elevenlabs (cloud, paid) ———

  /// Default offline so users are not billed / blocked by ElevenLabs balance.
  String get ttsEngine {
    final raw =
        (_box.get('ttsEngine', defaultValue: 'offline') as String)
            .trim()
            .toLowerCase();
    if (raw == 'elevenlabs' || raw == 'online' || raw == 'cloud') {
      return 'elevenlabs';
    }
    return 'offline';
  }

  bool get useOfflineTts => ttsEngine == 'offline';
  bool get useElevenLabsTts =>
      ttsEngine == 'elevenlabs' && hasElevenLabsKey;

  Future<void> setTtsEngine(String engine) async {
    final e = engine.trim().toLowerCase();
    await _box.put(
      'ttsEngine',
      (e == 'elevenlabs' || e == 'online' || e == 'cloud')
          ? 'elevenlabs'
          : 'offline',
    );
  }

  // ——— ElevenLabs TTS ———

  static const String compileTimeElevenLabsKey = String.fromEnvironment(
    'ELEVENLABS_API_KEY',
    defaultValue: '',
  );

  String get storedElevenLabsKey =>
      (_box.get('elevenLabsApiKey', defaultValue: '') as String).trim();

  Future<void> setElevenLabsApiKey(String key) async {
    await _box.put('elevenLabsApiKey', key.trim());
  }

  String get elevenLabsApiKey {
    if (compileTimeElevenLabsKey.trim().isNotEmpty) {
      return compileTimeElevenLabsKey.trim();
    }
    return storedElevenLabsKey;
  }

  bool get hasElevenLabsKey => elevenLabsApiKey.isNotEmpty;

  /// Voice id for English (default Rachel).
  String get elevenVoiceEn =>
      (_box.get('elevenVoiceEn', defaultValue: '21m00Tcm4TlvDq8ikWAM')
              as String)
          .trim();

  Future<void> setElevenVoiceEn(String id) async {
    await _box.put(
      'elevenVoiceEn',
      id.trim().isEmpty ? '21m00Tcm4TlvDq8ikWAM' : id.trim(),
    );
  }

  /// Voice id for Russian (custom calm care voice).
  static const defaultCareVoiceRu = 'YjESejviApN7SHrbfnA2';

  String get elevenVoiceRu =>
      (_box.get('elevenVoiceRu', defaultValue: defaultCareVoiceRu) as String)
          .trim();

  Future<void> setElevenVoiceRu(String id) async {
    await _box.put(
      'elevenVoiceRu',
      id.trim().isEmpty ? defaultCareVoiceRu : id.trim(),
    );
  }

  /// Preferred preset: care | rachel | adam | bella | antoni
  String get elevenVoicePreset =>
      (_box.get('elevenVoicePreset', defaultValue: 'care') as String)
          .trim()
          .toLowerCase();

  Future<void> setElevenVoicePreset(String preset) async {
    final p = preset.trim().toLowerCase();
    await _box.put('elevenVoicePreset', p);
    switch (p) {
      case 'care':
        // Primary Russian care voice — calm, natural, elderly-friendly.
        await setElevenVoiceEn(defaultCareVoiceRu);
        await setElevenVoiceRu(defaultCareVoiceRu);
        break;
      case 'adam':
        await setElevenVoiceEn('pNInz6obpgDQGcFmaJgB');
        await setElevenVoiceRu('pNInz6obpgDQGcFmaJgB');
        break;
      case 'bella':
        await setElevenVoiceEn('EXAVITQu4vr4xnSDxMaL');
        await setElevenVoiceRu('EXAVITQu4vr4xnSDxMaL');
        break;
      case 'antoni':
        await setElevenVoiceEn('ErXwobaYiN019PkySvjV');
        await setElevenVoiceRu('ErXwobaYiN019PkySvjV');
        break;
      case 'rachel':
        // Same voice both locales — avoids mid-chat voice flip.
        await setElevenVoiceEn('21m00Tcm4TlvDq8ikWAM');
        await setElevenVoiceRu('21m00Tcm4TlvDq8ikWAM');
        break;
      default:
        await setElevenVoiceEn(defaultCareVoiceRu);
        await setElevenVoiceRu(defaultCareVoiceRu);
        break;
    }
  }

  String voiceIdForLocale({required bool isRu}) =>
      isRu ? elevenVoiceRu : elevenVoiceEn;

  /// Single voice for all speech so the app never "flips" paid voice mid-session.
  /// Care / default → always Care RU library voice.
  String get primaryElevenVoiceId {
    final p = elevenVoicePreset;
    switch (p) {
      case 'adam':
        return elevenVoiceEn.isNotEmpty ? elevenVoiceEn : 'pNInz6obpgDQGcFmaJgB';
      case 'bella':
        return elevenVoiceEn.isNotEmpty ? elevenVoiceEn : 'EXAVITQu4vr4xnSDxMaL';
      case 'antoni':
        return elevenVoiceEn.isNotEmpty ? elevenVoiceEn : 'ErXwobaYiN019PkySvjV';
      case 'rachel':
        // Use one voice only (Rachel) even for Russian text — multilingual model.
        return elevenVoiceEn.isNotEmpty ? elevenVoiceEn : '21m00Tcm4TlvDq8ikWAM';
      case 'care':
      default:
        return elevenVoiceRu.isNotEmpty ? elevenVoiceRu : defaultCareVoiceRu;
    }
  }
}
