import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'api_config.dart';
import 'web_mp3.dart';

/// ElevenLabs Text-to-Speech with robust Android playback.
class ElevenLabsService {
  ElevenLabsService({http.Client? client, AudioPlayer? player})
      : _client = client ?? http.Client(),
        _player = player ?? AudioPlayer();

  final http.Client _client;
  AudioPlayer _player;
  int _playToken = 0;
  bool _globalCtxSet = false;

  static String get baseUrl => ApiConfig.elevenBaseUrl;
  static const modelId = 'eleven_multilingual_v2';

  static const voiceRachel = '21m00Tcm4TlvDq8ikWAM';
  static const voiceAdam = 'pNInz6obpgDQGcFmaJgB';
  static const voiceBella = 'EXAVITQu4vr4xnSDxMaL';
  static const voiceAntoni = 'ErXwobaYiN019PkySvjV';
  static const voiceCareRu = 'YjESejviApN7SHrbfnA2';

  String? lastUsedVoiceId;
  bool lastUsedFallback = false;
  String? lastPrimaryError;
  String? lastPlayError;

  Future<void> _ensureAudioContext() async {
    if (kIsWeb) return;
    final ctx = AudioContext(
      iOS: AudioContextIOS(
        category: AVAudioSessionCategory.playback,
        options: const {
          AVAudioSessionOptions.duckOthers,
          AVAudioSessionOptions.defaultToSpeaker,
        },
      ),
      // MEDIA + speaker — after STT, "speech/accessibility" often stays silent.
      android: const AudioContextAndroid(
        isSpeakerphoneOn: true,
        stayAwake: true,
        contentType: AndroidContentType.music,
        usageType: AndroidUsageType.media,
        audioFocus: AndroidAudioFocus.gain,
      ),
    );
    try {
      if (!_globalCtxSet) {
        await AudioPlayer.global.setAudioContext(ctx);
        _globalCtxSet = true;
      }
    } catch (_) {}
    try {
      await _player.setAudioContext(ctx);
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setPlayerMode(PlayerMode.mediaPlayer);
      await _player.setVolume(1.0);
    } catch (_) {}
  }

  Future<void> _recreatePlayer() async {
    try {
      await _player.stop();
    } catch (_) {}
    try {
      await _player.release();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (_) {}
    _player = AudioPlayer();
    await _ensureAudioContext();
  }

  Future<bool> speak({
    required String apiKey,
    required String text,
    required String voiceId,
    String? previousText,
    bool allowVoiceFallback = false,
  }) async {
    final clean = _forSpeech(text);
    if (clean.isEmpty || apiKey.trim().isEmpty) {
      lastPlayError = 'empty text or api key';
      return false;
    }

    await stop();
    final token = ++_playToken;
    lastUsedVoiceId = null;
    lastUsedFallback = false;
    lastPrimaryError = null;
    lastPlayError = null;

    final requested =
        voiceId.trim().isNotEmpty ? voiceId.trim() : voiceCareRu;
    // Default: ONLY the chosen paid voice (no Bella/system flip).
    final candidates = <String>[
      requested,
      if (allowVoiceFallback && requested != voiceCareRu) voiceCareRu,
    ];

    try {
      Uint8List? bytes;
      String? usedId;
      for (var i = 0; i < candidates.length; i++) {
        final id = candidates[i];
        if (token != _playToken) return false;
        final result = await synthesizeWithStatus(
          apiKey: apiKey,
          text: clean,
          voiceId: id,
          previousText: previousText,
        );
        if (result.bytes != null && result.bytes!.isNotEmpty) {
          bytes = result.bytes;
          usedId = id;
          lastUsedFallback = i > 0;
          if (i > 0) {
            lastPrimaryError =
                'primary voice failed, used ${id == voiceBella ? "Bella" : "Care"}';
          }
          break;
        }
        if (i == 0) {
          lastPrimaryError = result.error ?? 'HTTP ${result.statusCode}';
        }
      }
      if (bytes == null || bytes.isEmpty || usedId == null) {
        lastPlayError = lastPrimaryError ?? 'empty audio from API';
        return false;
      }
      if (token != _playToken) return false;
      lastUsedVoiceId = usedId;

      if (kIsWeb) {
        final ok = await playMp3BytesWeb(
          bytes,
          token: token,
          currentToken: () => _playToken,
        );
        if (!ok) lastPlayError = 'web audio play failed';
        return ok && token == _playToken;
      }

      // Always fresh player + media audio context after microphone.
      await _recreatePlayer();
      if (token != _playToken) return false;

      final played = await _playBytesNative(bytes, token: token);
      if (!played) {
        lastPlayError = lastPlayError ?? 'native play failed';
        return false;
      }
      return token == _playToken;
    } catch (e) {
      lastPlayError = e.toString();
      try {
        await _player.stop();
      } catch (_) {}
      try {
        await stopMp3Web();
      } catch (_) {}
      return false;
    }
  }

  Future<bool> _playBytesNative(Uint8List bytes, {required int token}) async {
    File? temp;
    var started = false;
    try {
      final dir = await getTemporaryDirectory();
      temp = File(
        '${dir.path}${Platform.pathSeparator}care_tts_$token.mp3',
      );
      await temp.writeAsBytes(bytes, flush: true);
      if (!await temp.exists() || await temp.length() < 100) {
        lastPlayError = 'temp mp3 not written';
        return false;
      }
      if (token != _playToken) return false;

      await _ensureAudioContext();

      final done = Completer<void>();
      StreamSubscription<void>? subComplete;
      StreamSubscription<PlayerState>? subState;
      subComplete = _player.onPlayerComplete.listen((_) {
        if (!done.isCompleted) done.complete();
      });
      subState = _player.onPlayerStateChanged.listen((state) {
        if (state == PlayerState.playing) started = true;
        if (state == PlayerState.completed && !done.isCompleted) {
          done.complete();
        }
      });

      await _player.stop();
      await _player.setVolume(1.0);
      await _player.setReleaseMode(ReleaseMode.stop);
      // setSource + resume is more reliable than play() alone on some devices
      await _player.setSource(DeviceFileSource(temp.path));
      await _player.resume();

      // Wait until we know it started (or fail fast)
      for (var i = 0; i < 20 && !started; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (token != _playToken) break;
      }
      if (!started) {
        // Second attempt: play() API
        await _player.stop();
        await _player.play(DeviceFileSource(temp.path), volume: 1.0);
        for (var i = 0; i < 20 && !started; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (token != _playToken) break;
        }
      }
      if (!started) {
        // Third: BytesSource
        await _player.stop();
        await _player.play(BytesSource(bytes, mimeType: 'audio/mpeg'), volume: 1.0);
        for (var i = 0; i < 25 && !started; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          if (token != _playToken) break;
        }
      }

      if (!started) {
        lastPlayError = 'player never reached playing state';
        await subComplete.cancel();
        await subState.cancel();
        return false;
      }

      final maxWait = Duration(
        seconds: 4 + (bytes.length ~/ 5000).clamp(3, 60),
      );
      try {
        await done.future.timeout(maxWait);
      } on TimeoutException {
        // Heard audio if started — ok
        try {
          await _player.stop();
        } catch (_) {}
      } finally {
        await subComplete.cancel();
        await subState.cancel();
      }

      if (token != _playToken) {
        try {
          await _player.stop();
        } catch (_) {}
        return false;
      }
      return started;
    } catch (e) {
      lastPlayError = e.toString();
      return false;
    } finally {
      // Delay delete so decoder can finish reading the file
      Future<void>.delayed(const Duration(seconds: 2), () async {
        try {
          if (temp != null && await temp.exists()) await temp.delete();
        } catch (_) {}
      });
    }
  }

  Future<ElevenSynthResult> synthesizeWithStatus({
    required String apiKey,
    required String text,
    required String voiceId,
    String? previousText,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/text-to-speech/$voiceId?output_format=mp3_44100_128',
    );

    final body = <String, dynamic>{
      'text': text,
      'model_id': modelId,
      'voice_settings': {
        'stability': 0.78,
        'similarity_boost': 0.72,
        'style': 0.05,
        'use_speaker_boost': true,
      },
    };
    if (previousText != null && previousText.trim().isNotEmpty) {
      body['previous_text'] = previousText.trim();
    }

    try {
      final response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'xi-api-key': apiKey.trim(),
              'Accept': 'audio/mpeg',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final snippet = response.body.length > 280
            ? response.body.substring(0, 280)
            : response.body;
        return ElevenSynthResult(
          statusCode: response.statusCode,
          error: 'HTTP ${response.statusCode}: $snippet',
        );
      }
      if (response.bodyBytes.isEmpty) {
        return const ElevenSynthResult(
          statusCode: 200,
          error: 'empty body bytes',
        );
      }
      return ElevenSynthResult(
        statusCode: response.statusCode,
        bytes: response.bodyBytes,
      );
    } on Exception catch (e) {
      return ElevenSynthResult(statusCode: 0, error: e.toString());
    }
  }

  String _forSpeech(String raw) {
    var t = raw
        .replaceAll(
          RegExp(r'\[\[ACTION:[^\]]+\]\]', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[*_`#>]'), '')
        .replaceAll(RegExp(r'\n{2,}'), '. ')
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (t.length > 360) {
      t = '${t.substring(0, 360).trim()}…';
    }
    return t;
  }

  Future<void> stop() async {
    _playToken++;
    try {
      await stopMp3Web();
    } catch (_) {}
    try {
      await _player.stop();
    } catch (_) {}
  }

  void dispose() {
    _playToken++;
    try {
      stopMp3Web();
    } catch (_) {}
    try {
      _player.dispose();
    } catch (_) {}
    _client.close();
  }
}

class ElevenSynthResult {
  const ElevenSynthResult({
    required this.statusCode,
    this.bytes,
    this.error,
  });

  final int statusCode;
  final Uint8List? bytes;
  final String? error;
}
