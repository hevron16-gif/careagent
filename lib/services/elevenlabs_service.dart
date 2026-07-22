import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'api_config.dart';
import 'web_mp3.dart';

/// ElevenLabs Text-to-Speech (single player — no stacked playback).
class ElevenLabsService {
  ElevenLabsService({http.Client? client, AudioPlayer? player})
      : _client = client ?? http.Client(),
        _player = player ?? AudioPlayer();

  final http.Client _client;
  final AudioPlayer _player;
  int _playToken = 0;

  static String get baseUrl => ApiConfig.elevenBaseUrl;
  static const modelId = 'eleven_multilingual_v2';

  static const voiceRachel = '21m00Tcm4TlvDq8ikWAM';
  static const voiceAdam = 'pNInz6obpgDQGcFmaJgB';
  static const voiceBella = 'EXAVITQu4vr4xnSDxMaL';
  static const voiceAntoni = 'ErXwobaYiN019PkySvjV';
  /// Primary calm Russian care voice (elderly-friendly). Paid library voice.
  static const voiceCareRu = 'YjESejviApN7SHrbfnA2';

  /// Last voice id that produced audio (for UI diagnostics).
  String? lastUsedVoiceId;

  /// True when we fell back from requested care/library voice to premade.
  bool lastUsedFallback = false;

  /// Last HTTP-ish reason when primary voice failed (e.g. paid_plan_required).
  String? lastPrimaryError;

  Future<bool> speak({
    required String apiKey,
    required String text,
    required String voiceId,
    String? previousText,
  }) async {
    final clean = _forSpeech(text);
    if (clean.isEmpty || apiKey.trim().isEmpty) return false;

    // Cancel previous playback FIRST, then take a fresh token.
    // (Bug: token before stop() always mismatched → "ok" audio discarded / no sound.)
    await stop();
    final token = ++_playToken;
    lastUsedVoiceId = null;
    lastUsedFallback = false;
    lastPrimaryError = null;

    // Use care/library voice only — do NOT silently fall back to free Bella.
    // (Bella sounded "free plan" and hid real API failures.)
    final requested = voiceId.trim().isNotEmpty
        ? voiceId.trim()
        : voiceCareRu;
    final candidates = <String>[requested];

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
          lastUsedFallback = i > 0 || (requested == voiceCareRu && id != voiceCareRu);
          if (i > 0 && lastPrimaryError == null) {
            lastPrimaryError = 'primary voice unavailable, used fallback';
          }
          break;
        }
        if (i == 0) {
          lastPrimaryError = result.error ?? 'HTTP ${result.statusCode}';
        }
      }
      if (bytes == null || bytes.isEmpty || usedId == null) return false;
      if (token != _playToken) return false; // cancelled
      lastUsedVoiceId = usedId;

      // Chrome: HTML AudioElement is reliable; audioplayers often stays silent.
      if (kIsWeb) {
        final ok = await playMp3BytesWeb(
          bytes,
          token: token,
          currentToken: () => _playToken,
        );
        return ok && token == _playToken;
      }

      final done = Completer<void>();
      StreamSubscription<void>? sub;
      sub = _player.onPlayerComplete.listen((_) {
        if (!done.isCompleted) done.complete();
      });

      await _player.stop();
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.play(BytesSource(bytes, mimeType: 'audio/mpeg'));

      // Wait for end OR timeout; always stop if superseded
      try {
        await done.future.timeout(
          Duration(seconds: 6 + (clean.length ~/ 10).clamp(4, 90)),
        );
      } on TimeoutException {
        // Force stop if complete event never fired (common on web)
        if (token == _playToken) {
          await _player.stop();
        }
      } finally {
        await sub.cancel();
      }

      if (token != _playToken) {
        await _player.stop();
        return false;
      }
      return true;
    } catch (_) {
      try {
        await _player.stop();
      } catch (_) {}
      try {
        await stopMp3Web();
      } catch (_) {}
      return false;
    }
  }

  Future<Uint8List?> synthesize({
    required String apiKey,
    required String text,
    required String voiceId,
    String? previousText,
  }) async {
    final r = await synthesizeWithStatus(
      apiKey: apiKey,
      text: text,
      voiceId: voiceId,
      previousText: previousText,
    );
    return r.bytes;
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
      // Calm, steady delivery for older listeners (less drama, more clarity).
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
          .timeout(const Duration(seconds: 45));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final snippet = response.body.length > 280
            ? response.body.substring(0, 280)
            : response.body;
        return ElevenSynthResult(
          statusCode: response.statusCode,
          error: 'HTTP ${response.statusCode}: $snippet',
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
    if (t.length > 700) {
      t = '${t.substring(0, 700).trim()}…';
    }
    return t;
  }

  Future<void> stop() async {
    _playToken++; // invalidate in-flight speak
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
    _player.dispose();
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
