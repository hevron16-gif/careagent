import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'elevenlabs_service.dart';
import 'settings_service.dart';
import 'web_speech.dart';

typedef PartialTextCallback = void Function(String text);
typedef FinalTextCallback = void Function(String text);
typedef StatusCallback = void Function(String status);

/// Speech-to-text + TTS. After media playback Android STT must be re-inited.
class VoiceService {
  VoiceService({this._settings})
      : _speech = SpeechToText(),
        _tts = FlutterTts(),
        _eleven = ElevenLabsService();

  final SettingsService? _settings;
  final SpeechToText _speech;
  final FlutterTts _tts;
  final ElevenLabsService _eleven;
  static const _audioChannel = MethodChannel('careagent/audio');

  bool _initialized = false;
  bool _listening = false;
  bool _speaking = false;
  int _speakEpoch = 0;
  String _localeId = 'ru_RU';
  String? _lastSpoken;
  String? _selectedVoiceName;
  String _engineLabel = 'none';

  // ignore: unused_field
  String? _preferredEngine;

  /// Mute Android system "ready to speak" recognition beep.
  Future<void> _muteRecognitionBeep() async {
    if (kIsWeb) return;
    try {
      await _audioChannel.invokeMethod<void>('muteRecognitionBeep', {
        'ms': 1100,
      });
    } catch (_) {}
  }

  /// Prefer real plugin state — our flag alone gets stuck after TTS.
  bool get isListening => _speech.isListening || _listening;
  bool get isSpeaking => _speaking;
  bool get isAvailable => _initialized && _speech.isAvailable;
  String get localeId => _localeId;
  bool get usesElevenLabs => _settings?.hasElevenLabsKey ?? false;
  String get engineLabel => _engineLabel;

  String? get lastElevenVoiceId => _eleven.lastUsedVoiceId;
  bool get lastElevenFallback => _eleven.lastUsedFallback;
  String? get lastElevenPrimaryError => _eleven.lastPrimaryError;
  String? get lastElevenPlayError => _eleven.lastPlayError;
  /// True when last speak produced no audible output.
  bool lastSpeakSilent = false;

  Future<bool> init() async {
    if (_initialized && _speech.isAvailable) return true;

    if (!kIsWeb) {
      try {
        final mic = await Permission.microphone.request();
        if (!mic.isGranted) {
          // still try TTS
        }
      } catch (_) {}
    }

    final ok = await _initSpeech();
    if (!kIsWeb) {
      try {
        await _tts.setSharedInstance(true);
      } catch (_) {}
      try {
        await _tts.setVolume(1.0);
        await _tts.setPitch(1.05);
        await _tts.setSpeechRate(0.5);
        await _tts.awaitSpeakCompletion(true);
      } catch (_) {}
    }

    _initialized = true;
    return ok;
  }

  Future<bool> _initSpeech() async {
    try {
      return await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' ||
              status == 'notListening' ||
              status == 'doneNoResult') {
            _listening = false;
          }
        },
        onError: (_) {
          _listening = false;
        },
      );
    } catch (_) {
      return false;
    }
  }

  /// Light recovery after TTS (fast). Prefer this between turns.
  Future<bool> recoverAfterAudio({bool full = false}) async {
    _speaking = false;
    _listening = false;
    try {
      await _eleven.stop();
    } catch (_) {}
    try {
      await _tts.stop();
    } catch (_) {}
    try {
      if (_speech.isListening) await _speech.stop();
    } catch (_) {}
    try {
      await _speech.cancel();
    } catch (_) {}
    // Short settle — long delays make the app feel "dead" between turns.
    await Future<void>.delayed(
      Duration(milliseconds: full ? 280 : 120),
    );
    if (full || !_speech.isAvailable) {
      final ok = await _initSpeech();
      _initialized = true;
      return ok;
    }
    return _speech.isAvailable;
  }

  Future<void> setLocale(String localeId) async {
    _localeId = localeId;
    if (!kIsWeb) {
      final isRu = localeId.toLowerCase().contains('ru');
      try {
        await _tts.setLanguage(isRu ? 'ru-RU' : 'en-US');
      } catch (_) {}
    }
  }

  Future<void> startListening({
    required FinalTextCallback onFinal,
    PartialTextCallback? onPartial,
    StatusCallback? onStatus,
    String? localeId,
  }) async {
    if (_speaking) {
      try {
        await stopSpeaking();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    if (!_initialized || !_speech.isAvailable) {
      final ok = await init();
      if (!ok || !_speech.isAvailable) {
        onStatus?.call('unavailable');
        return;
      }
    }

    try {
      if (_speech.isListening) {
        await _speech.stop();
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    } catch (_) {}
    _listening = false;

    final loc = localeId ?? _localeId;
    _listening = true;
    onStatus?.call('listening');

    // Kill the irritating system "you can speak" chime before STT starts.
    await _muteRecognitionBeep();

    try {
      await _speech.listen(
        listenOptions: SpeechListenOptions(
          localeId: loc,
          listenMode: ListenMode.dictation,
          cancelOnError: false,
          partialResults: true,
          autoPunctuation: true,
          enableHapticFeedback: false,
          listenFor: const Duration(seconds: 90),
          pauseFor: const Duration(seconds: 4),
        ),
        onResult: (result) {
          final text = result.recognizedWords.trim();
          if (text.isEmpty) return;
          if (result.finalResult) {
            _listening = false;
            // Do NOT await here — long work kills the STT engine on Android.
            onFinal(text);
            onStatus?.call('done');
          } else {
            onPartial?.call(text);
          }
        },
      );
    } catch (_) {
      _listening = false;
      onStatus?.call('notListening');
      // Try one recovery listen later is caller's job
    }
  }

  Future<void> stopListening() async {
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {}
    try {
      await _speech.cancel();
    } catch (_) {}
    _listening = false;
  }

  Future<void> stopSpeaking() async {
    _speakEpoch++;
    _speaking = false;
    try {
      await _eleven.stop();
    } catch (_) {}
    try {
      await webStopSpeak();
    } catch (_) {}
    try {
      await _tts.stop();
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }

  Future<void> speak(String text, {String? language}) async {
    if (text.trim().isEmpty) return;
    lastSpeakSilent = false;

    await stopListening();
    await stopSpeaking();

    final settings = _settings;
    final offline = settings == null || settings.useOfflineTts;
    // Offline TTS needs less settle; ElevenLabs needs more after STT.
    await Future<void>.delayed(
      Duration(milliseconds: offline ? 180 : 450),
    );

    final epoch = _speakEpoch;
    _speaking = true;

    final isRu = (language ?? _localeId).toLowerCase().contains('ru');
    final clean = _cleanForSpeech(text);
    if (clean.isEmpty) {
      _speaking = false;
      lastSpeakSilent = true;
      return;
    }

    try {
      final ok = await _speakExclusive(
        clean,
        isRu: isRu,
        epoch: epoch,
      ).timeout(
        Duration(seconds: offline ? 60 : 28),
        onTimeout: () => false,
      );
      if (epoch != _speakEpoch) return;
      if (ok) {
        _lastSpoken = clean;
        lastSpeakSilent = false;
      } else {
        lastSpeakSilent = true;
      }
    } catch (_) {
      lastSpeakSilent = true;
    } finally {
      _speaking = false;
      if (!kIsWeb) {
        try {
          await recoverAfterAudio(full: false);
        } catch (_) {}
      }
    }
  }

  Future<bool> _speakExclusive(
    String clean, {
    required bool isRu,
    required int epoch,
  }) async {
    final settings = _settings;

    // ——— Offline / device TTS (default): no ElevenLabs, no balance ———
    if (settings == null || settings.useOfflineTts) {
      if (kIsWeb) {
        final ok = await webSpeak(clean, isRu: isRu);
        if (ok) {
          _selectedVoiceName = webBestVoiceName(isRu: isRu);
          _engineLabel = 'offline-web';
          return true;
        }
      }
      final ok = await _speakFlutterTts(clean, isRu: isRu, epoch: epoch);
      if (ok) {
        _engineLabel = 'offline';
        _preferredEngine = 'flutter_tts';
        return true;
      }
      _engineLabel = 'offline-fail';
      return false;
    }

    // ——— ElevenLabs (optional, paid) ———
    if (settings.useElevenLabsTts) {
      final voiceId = settings.primaryElevenVoiceId;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (epoch != _speakEpoch) return false;
        if (attempt > 0) {
          await Future<void>.delayed(
            Duration(milliseconds: 400 + attempt * 250),
          );
        }
        try {
          await _eleven.stop();
        } catch (_) {}
        final ok = await _eleven.speak(
          apiKey: settings.elevenLabsApiKey,
          text: clean,
          voiceId: voiceId,
          previousText: null,
          allowVoiceFallback: false,
        );
        if (ok) {
          _engineLabel = voiceId == ElevenLabsService.voiceCareRu
              ? 'elevenlabs-care'
              : 'elevenlabs';
          _preferredEngine = 'elevenlabs';
          return true;
        }
      }
      _engineLabel = 'elevenlabs-fail';
      return false;
    }

    // ElevenLabs mode chosen but no key → offline
    final ok = await _speakFlutterTts(clean, isRu: isRu, epoch: epoch);
    if (ok) {
      _engineLabel = 'offline';
      return true;
    }
    return false;
  }

  String? _cachedOfflineVoiceName;
  String? _cachedOfflineLocale;

  Future<bool> _speakFlutterTts(
    String clean, {
    required bool isRu,
    required int epoch,
  }) async {
    try {
      if (!kIsWeb) {
        try {
          await _tts.setSharedInstance(true);
        } catch (_) {}
        try {
          await _tts.awaitSpeakCompletion(true);
        } catch (_) {}
        try {
          await _tts.setVolume(1.0);
        } catch (_) {}
        // Prefer best installed offline/neural voice for locale.
        await _pickBestOfflineVoice(isRu: isRu);
      }

      final langs = isRu
          ? <String>['ru-RU', 'ru_RU', 'ru', 'en-US']
          : <String>['en-US', 'en_US', 'en', 'ru-RU'];
      for (final lang in langs) {
        if (epoch != _speakEpoch) return false;
        try {
          await _tts.setLanguage(lang);
        } catch (_) {}
        try {
          await _tts.setPitch(1.0);
          // Slightly slower = clearer for seniors
          await _tts.setSpeechRate(kIsWeb ? 0.9 : 0.42);
          await _tts.setVolume(1.0);
        } catch (_) {}
        if (epoch != _speakEpoch) return false;
        final result = await _tts.speak(clean);
        if (result is int && result == 0) continue;
        _selectedVoiceName = _cachedOfflineVoiceName ?? lang;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _pickBestOfflineVoice({required bool isRu}) async {
    try {
      final raw = await _tts.getVoices;
      if (raw is! List || raw.isEmpty) return;

      final want = isRu ? 'ru' : 'en';
      final scored = <({Map v, int score})>[];

      for (final item in raw) {
        if (item is! Map) continue;
        final name = '${item['name'] ?? ''}'.toLowerCase();
        final locale = '${item['locale'] ?? item['localeId'] ?? ''}'.toLowerCase();
        if (!locale.contains(want) && !name.contains(want)) continue;

        var score = 10;
        // Prefer higher-quality packs if installed on the phone.
        if (name.contains('neural') ||
            name.contains('natural') ||
            name.contains('wavenet') ||
            name.contains('studio') ||
            name.contains('premium') ||
            name.contains('enhanced')) {
          score += 50;
        }
        if (name.contains('network') || name.contains('online')) {
          // Still ok, but pure offline preferred for our mode name
          score += 20;
        }
        if (name.contains('local') || name.contains('offline')) score += 15;
        if (locale.contains('ru-ru') || locale.contains('ru_ru')) score += 10;
        if (name.contains('female') || name.contains('жен')) score += 5;
        // Avoid very robotic legacy names if better exist
        if (name.contains('robot') || name.contains('compact')) score -= 10;

        scored.add((v: Map<dynamic, dynamic>.from(item), score: score));
      }

      if (scored.isEmpty) return;
      scored.sort((a, b) => b.score.compareTo(a.score));
      final best = scored.first.v;
      final locale = '${best['locale'] ?? best['localeId'] ?? ''}';
      final name = '${best['name'] ?? ''}';
      try {
        // flutter_tts setVoice expects Map<String, String>
        await _tts.setVoice({
          'name': name,
          'locale': locale,
        });
        _cachedOfflineVoiceName = name;
        _cachedOfflineLocale = locale;
      } catch (_) {
        if (locale.isNotEmpty) {
          try {
            await _tts.setLanguage(locale);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  String _cleanForSpeech(String raw) {
    var t = raw
        .replaceAll(RegExp(r'\[\[ACTION:[^\]]+\]\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'[*_`#>]'), '')
        .replaceAll(RegExp(r'\n+'), '. ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Keep TTS short for lower latency (ElevenLabs + wait).
    if (t.length > 320) {
      final cut = t.substring(0, 320);
      final dot = cut.lastIndexOf('.');
      t = (dot > 80 ? cut.substring(0, dot + 1) : cut).trim();
    }
    return t;
  }

  Future<void> dispose() async {
    await stopListening();
    await stopSpeaking();
    _eleven.dispose();
  }

  String statusLine({required bool isRu}) {
    switch (_engineLabel) {
      case 'offline':
        return isRu
            ? 'Голос: офлайн (${_selectedVoiceName ?? "устройство"})'
            : 'Voice: offline (${_selectedVoiceName ?? "device"})';
      case 'offline-web':
        return isRu ? 'Голос: офлайн (браузер)' : 'Voice: offline (browser)';
      case 'offline-fail':
        return isRu
            ? 'Голос: офлайн сбой (установите рус. TTS в настройках Android)'
            : 'Voice: offline failed (install TTS language pack)';
      case 'elevenlabs':
      case 'elevenlabs-care':
        return isRu
            ? 'Голос: ElevenLabs (Забота)'
            : 'Voice: ElevenLabs (Care)';
      case 'elevenlabs-bella':
        return isRu ? 'Голос: ElevenLabs (Bella)' : 'Voice: ElevenLabs (Bella)';
      case 'elevenlabs-fail':
        return isRu
            ? 'Голос: ElevenLabs ошибка (проверьте оплату)'
            : 'Voice: ElevenLabs failed (check billing)';
      case 'web-speech':
      case 'chrome-neural':
        return isRu
            ? 'Голос: браузер (${_selectedVoiceName ?? "TTS"})'
            : 'Voice: browser (${_selectedVoiceName ?? "TTS"})';
      case 'system':
        return isRu ? 'Голос: системный TTS' : 'Voice: system TTS';
      default:
        return isRu ? 'Голос: готов' : 'Voice: ready';
    }
  }
}
