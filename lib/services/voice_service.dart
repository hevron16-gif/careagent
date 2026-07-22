import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'elevenlabs_service.dart';
import 'settings_service.dart';
import 'web_speech.dart';

typedef PartialTextCallback = void Function(String text);
typedef FinalTextCallback = void Function(String text);
typedef StatusCallback = void Function(String status);

/// Speech-to-text + single-engine TTS (never stack two voices).
class VoiceService {
  VoiceService({this._settings})
      : _speech = SpeechToText(),
        _tts = FlutterTts(),
        _eleven = ElevenLabsService();

  final SettingsService? _settings;
  final SpeechToText _speech;
  final FlutterTts _tts;
  final ElevenLabsService _eleven;

  bool _initialized = false;
  bool _listening = false;
  bool _speaking = false;
  int _speakEpoch = 0;
  String _localeId = 'ru_RU';
  String? _lastSpoken;
  String? _selectedVoiceName;
  String _engineLabel = 'none';

  /// Prefer sticking to last successful engine to avoid flip-flop.
  String? _preferredEngine; // elevenlabs | web-speech | flutter_tts

  bool get isListening => _listening;
  bool get isSpeaking => _speaking;
  bool get isAvailable => _initialized && _speech.isAvailable;
  String get localeId => _localeId;
  bool get usesElevenLabs => _settings?.hasElevenLabsKey ?? false;
  String get engineLabel => _engineLabel;

  /// Diagnostics: which ElevenLabs voice id last played.
  String? get lastElevenVoiceId => _eleven.lastUsedVoiceId;
  bool get lastElevenFallback => _eleven.lastUsedFallback;
  String? get lastElevenPrimaryError => _eleven.lastPrimaryError;

  Future<bool> init() async {
    if (_initialized) return isAvailable;

    var speechOk = false;
    if (!kIsWeb) {
      try {
        final mic = await Permission.microphone.request();
        if (!mic.isGranted) {
          // TTS still ok
        }
      } catch (_) {}
    }

    try {
      speechOk = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            _listening = false;
          }
        },
        onError: (_) {
          _listening = false;
        },
      );
    } catch (_) {
      speechOk = false;
    }

    if (!kIsWeb) {
      try {
        await _tts.setSharedInstance(true);
      } catch (_) {}
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.05);
      await _tts.setSpeechRate(0.52);
      await _tts.awaitSpeakCompletion(true);
    }

    _initialized = true;
    return speechOk;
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

  Future<List<LocaleName>> locales() async {
    if (!_initialized) await init();
    return _speech.locales();
  }

  Future<void> startListening({
    required FinalTextCallback onFinal,
    PartialTextCallback? onPartial,
    StatusCallback? onStatus,
    String? localeId,
  }) async {
    // Never listen while speaking — causes double audio / cutoffs
    if (_speaking) return;

    if (!_initialized) {
      final ok = await init();
      if (!ok) {
        onStatus?.call('microphone_denied');
        return;
      }
    }

    if (!_speech.isAvailable) {
      onStatus?.call('unavailable');
      return;
    }

    if (_speech.isListening || _listening) {
      await stopListening();
    }

    final loc = localeId ?? _localeId;
    _listening = true;
    onStatus?.call('listening');

    await _speech.listen(
      listenOptions: SpeechListenOptions(
        localeId: loc,
        listenMode: ListenMode.dictation,
        cancelOnError: true,
        partialResults: true,
        autoPunctuation: true,
        listenFor: const Duration(minutes: 2),
        pauseFor: const Duration(seconds: 3),
      ),
      onResult: (result) {
        final text = result.recognizedWords.trim();
        if (text.isEmpty) return;
        if (result.finalResult) {
          _listening = false;
          onFinal(text);
          onStatus?.call('done');
        } else {
          onPartial?.call(text);
        }
      },
    );
  }

  Future<void> stopListening() async {
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {}
    _listening = false;
  }

  /// Hard-stop every TTS backend so nothing can stack.
  Future<void> stopSpeaking() async {
    _speakEpoch++; // invalidate in-flight speak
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
    // Let browser audio pipeline settle
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }

  Future<void> speak(String text, {String? language}) async {
    if (text.trim().isEmpty) return;

    // Cancel previous utterance completely
    await stopListening();
    await stopSpeaking();

    final epoch = _speakEpoch;
    _speaking = true;

    final isRu = (language ?? _localeId).toLowerCase().contains('ru');
    final clean = _cleanForSpeech(text);
    if (clean.isEmpty) {
      _speaking = false;
      return;
    }

    try {
      final ok = await _speakExclusive(
        clean,
        isRu: isRu,
        epoch: epoch,
      );
      if (epoch != _speakEpoch) return; // superseded
      if (ok) {
        _lastSpoken = clean;
      }
    } finally {
      if (epoch == _speakEpoch) {
        _speaking = false;
      }
    }
  }

  /// Exactly one engine per utterance. No stacked fallbacks while audio plays.
  Future<bool> _speakExclusive(
    String clean, {
    required bool isRu,
    required int epoch,
  }) async {
    final settings = _settings;
    final hasEleven = settings != null && settings.hasElevenLabsKey;

    // If ElevenLabs key is set — ONLY ElevenLabs. Chrome TTS sounds "free"
    // and was mistaken for "still on free plan".
    final order = <String>[];
    if (hasEleven) {
      order.add('elevenlabs');
    } else {
      if (kIsWeb) order.add('web-speech');
      order.add('flutter_tts');
    }

    for (final engine in order) {
      if (epoch != _speakEpoch) return false;

      // Ensure clean slate before each attempt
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
      if (epoch != _speakEpoch) return false;

      var ok = false;
      switch (engine) {
        case 'elevenlabs':
          final s = settings;
          if (s == null || !s.hasElevenLabsKey) continue;
          ok = await _eleven.speak(
            apiKey: s.elevenLabsApiKey,
            text: clean,
            voiceId: s.voiceIdForLocale(isRu: isRu),
            previousText: _lastSpoken,
          );
          if (ok) {
            final used = _eleven.lastUsedVoiceId ?? '';
            final isCare = used == ElevenLabsService.voiceCareRu;
            final isBella = used == ElevenLabsService.voiceBella;
            if (_eleven.lastUsedFallback || isBella) {
              _engineLabel = isBella ? 'elevenlabs-bella' : 'elevenlabs-fallback';
            } else if (isCare) {
              _engineLabel = 'elevenlabs-care';
            } else {
              _engineLabel = 'elevenlabs';
            }
            _preferredEngine = 'elevenlabs';
            return true;
          }
          // Failed: make sure player is dead before next engine
          await _eleven.stop();
          break;

        case 'web-speech':
          if (!kIsWeb) continue;
          ok = await webSpeak(clean, isRu: isRu);
          if (ok) {
            final n = webBestVoiceName(isRu: isRu);
            _selectedVoiceName = n;
            final nl = (n ?? '').toLowerCase();
            _engineLabel = (nl.contains('neural') ||
                    nl.contains('online') ||
                    nl.contains('microsoft') ||
                    nl.contains('google'))
                ? 'chrome-neural'
                : 'web-speech';
            _preferredEngine = 'web-speech';
            return true;
          }
          await webStopSpeak();
          break;

        case 'flutter_tts':
          // On web only after web-speech fully failed (and nothing playing)
          ok = await _speakFlutterTts(clean, isRu: isRu, epoch: epoch);
          if (ok) {
            _engineLabel = 'system';
            _preferredEngine = 'flutter_tts';
            return true;
          }
          break;
      }
    }
    return false;
  }

  Future<bool> _speakFlutterTts(
    String clean, {
    required bool isRu,
    required int epoch,
  }) async {
    try {
      await _tts.setLanguage(isRu ? 'ru-RU' : 'en-US');
      await _tts.setPitch(1.05);
      await _tts.setSpeechRate(kIsWeb ? 1.0 : 0.52);
      await _tts.setVolume(1.0);
      // One shot — no chunk loop (chunks caused overlaps with awaitSpeakCompletion)
      if (epoch != _speakEpoch) return false;
      await _tts.speak(clean);
      return true;
    } catch (_) {
      return false;
    }
  }

  String _cleanForSpeech(String raw) {
    return raw
        .replaceAll(RegExp(r'\[\[ACTION:[^\]]+\]\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'[*_`#>]'), '')
        .replaceAll(RegExp(r'\n+'), '. ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> dispose() async {
    await stopListening();
    await stopSpeaking();
    _eleven.dispose();
  }

  String statusLine({required bool isRu}) {
    switch (_engineLabel) {
      case 'elevenlabs':
        return isRu
            ? 'Голос: ElevenLabs (один канал)'
            : 'Voice: ElevenLabs (single channel)';
      case 'chrome-neural':
      case 'web-speech':
        return isRu
            ? 'Голос: Chrome (${_selectedVoiceName ?? "neural"})'
            : 'Voice: Chrome (${_selectedVoiceName ?? "neural"})';
      case 'system':
        return isRu ? 'Голос: системный TTS' : 'Voice: system TTS';
      default:
        return isRu ? 'Голос: ожидание…' : 'Voice: idle…';
    }
  }
}
