// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:html' as html;

List<html.SpeechSynthesisVoice> _readVoices(html.SpeechSynthesis synth) {
  try {
    // Copy into a typed List — DDC may return a JSArray that is not a Dart List.
    return List<html.SpeechSynthesisVoice>.of(synth.getVoices());
  } catch (_) {
    return const [];
  }
}

Future<List<html.SpeechSynthesisVoice>> _voices() async {
  final synth = html.window.speechSynthesis;
  if (synth == null) return const [];

  var list = _readVoices(synth);
  if (list.isNotEmpty) return list;

  for (var i = 0; i < 25; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    list = _readVoices(synth);
    if (list.isNotEmpty) return list;
  }
  return list;
}

html.SpeechSynthesisVoice? _pick(
  List<html.SpeechSynthesisVoice> voices, {
  required bool isRu,
}) {
  if (voices.isEmpty) return null;
  final lang = isRu ? 'ru' : 'en';

  int score(html.SpeechSynthesisVoice v) {
    final name = (v.name ?? '').toLowerCase();
    final l = (v.lang ?? '').toLowerCase();
    var s = 0;
    if (l.startsWith(lang)) s += 50;
    if (l.contains(lang)) s += 20;
    if (name.contains('neural')) s += 100;
    if (name.contains('online')) s += 90;
    if (name.contains('natural')) s += 85;
    if (name.contains('google')) s += 70;
    if (name.contains('microsoft')) s += 65;
    if (name.contains('premium')) s += 60;
    for (final w in [
      'irina',
      'ирина',
      'milena',
      'svetlana',
      'natasha',
      'zira',
      'aria',
      'jenny',
      'samantha',
      'susan',
      'female',
    ]) {
      if (name.contains(w)) s += 35;
    }
    if (name.contains('espeak') || name.contains('compact')) s -= 80;
    return s;
  }

  final ranked = [...voices]..sort((a, b) => score(b).compareTo(score(a)));
  return ranked.first;
}

String? webBestVoiceName({required bool isRu}) {
  final synth = html.window.speechSynthesis;
  if (synth == null) return null;
  return _pick(_readVoices(synth), isRu: isRu)?.name;
}

int _webSpeakGen = 0;

Future<void> webStopSpeak() async {
  _webSpeakGen++;
  try {
    html.window.speechSynthesis?.cancel();
  } catch (_) {}
}

Future<bool> webSpeak(String text, {required bool isRu}) async {
  final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (clean.isEmpty) return false;
  final synth = html.window.speechSynthesis;
  if (synth == null) return false;

  // Cancel any prior utterance — only one speech at a time
  final gen = ++_webSpeakGen;
  synth.cancel();
  await Future<void>.delayed(const Duration(milliseconds: 50));
  if (gen != _webSpeakGen) return false;

  final voices = await _voices();
  if (gen != _webSpeakGen) return false;
  final voice = _pick(voices, isRu: isRu);

  // Single utterance (no multi-chunk queue — that stacked voices)
  final spoken =
      clean.length > 500 ? '${clean.substring(0, 500).trim()}…' : clean;

  try {
    final done = Completer<void>();
    final u = html.SpeechSynthesisUtterance(spoken)
      ..lang = isRu ? 'ru-RU' : 'en-US'
      ..rate = 1.0
      ..pitch = 1.0
      ..volume = 1.0;
    if (voice != null) {
      try {
        u.voice = voice;
      } catch (_) {}
    }

    u.onEnd.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    u.onError.listen((_) {
      if (!done.isCompleted) done.complete();
    });

    if (gen != _webSpeakGen) return false;
    synth.speak(u);

    await done.future.timeout(
      Duration(seconds: 6 + (spoken.length ~/ 10).clamp(4, 60)),
      onTimeout: () {
        try {
          synth.cancel();
        } catch (_) {}
      },
    );
    return gen == _webSpeakGen;
  } catch (_) {
    try {
      synth.cancel();
    } catch (_) {}
    return false;
  }
}
