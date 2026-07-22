import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'settings_service.dart';

/// Loads API keys from Desktop/create/create.txt (and nearby) on first run.
/// Desktop-only; on web keys must come from dart-define or 🔑 UI.
///
/// Optional in create.txt (any line):
///   voice_id=XXXXXXXX  or bare 20–24 char ElevenLabs voice id
Future<void> bootstrapSecrets(SettingsService settings) async {
  if (kIsWeb) return;

  try {
    final candidates = <File>[
      File(r'C:\Users\User\Desktop\create\create.txt'),
      File(r'C:\Users\User\Desktop\гитхуб.txt'),
    ];

    String? eleven;
    String? xai;
    String? voiceId;

    for (final f in candidates) {
      if (!await f.exists()) continue;
      final text = await f.readAsString();
      eleven ??= RegExp(r'sk_[a-fA-F0-9]{20,}').firstMatch(text)?.group(0);
      xai ??= RegExp(r'xai-[A-Za-z0-9_-]{20,}').firstMatch(text)?.group(0);
      // Explicit: voice_id=... or voice: ...
      voiceId ??= RegExp(
        r'(?:voice[_ ]?id|voice)\s*[:=]\s*([A-Za-z0-9]{20,24})',
        caseSensitive: false,
      ).firstMatch(text)?.group(1);
      // Or a lone line that looks like an ElevenLabs voice id (not sk_/xai-)
      if (voiceId == null) {
        for (final line in text.split(RegExp(r'\r?\n'))) {
          final t = line.trim();
          if (RegExp(r'^[A-Za-z0-9]{20,24}$').hasMatch(t) &&
              !t.startsWith('sk_') &&
              !t.startsWith('xai')) {
            voiceId = t;
            break;
          }
        }
      }
    }

    if (!settings.hasElevenLabsKey && eleven != null) {
      await settings.setElevenLabsApiKey(eleven);
      await settings.setElevenVoicePreset('care');
    }
    if (voiceId != null && voiceId.isNotEmpty) {
      await settings.setElevenVoiceRu(voiceId);
      await settings.setElevenVoiceEn(voiceId);
      await settings.setElevenVoicePreset('care');
    } else {
      // Prefer calm Russian care voice unless user picked a fixed preset.
      final preset = settings.elevenVoicePreset;
      if (preset == 'care' ||
          preset == 'rachel' ||
          preset.isEmpty ||
          ![
            'care',
            'rachel',
            'adam',
            'bella',
            'antoni',
          ].contains(preset)) {
        await settings.setElevenVoicePreset('care');
      }
    }
    if (!settings.hasApiKey && xai != null) {
      await settings.setApiKey(xai);
    }
  } catch (_) {
    // ignore missing files / permissions
  }
}
