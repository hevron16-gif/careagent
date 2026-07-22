// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

html.AudioElement? _audio;
String? _objectUrl;
int _gen = 0;

Future<void> stopMp3Web() async {
  _gen++;
  try {
    _audio?.pause();
    _audio?.removeAttribute('src');
    _audio?.load();
    _audio?.remove();
  } catch (_) {}
  _audio = null;
  if (_objectUrl != null) {
    try {
      html.Url.revokeObjectUrl(_objectUrl!);
    } catch (_) {}
    _objectUrl = null;
  }
}

/// Reliable MP3 playback in Chrome (audioplayers BytesSource often silent on web).
Future<bool> playMp3BytesWeb(
  Uint8List bytes, {
  required int token,
  required int Function() currentToken,
}) async {
  if (bytes.isEmpty) return false;
  // Do NOT call stopMp3Web() here — caller already cancelled previous play.
  // stopMp3Web() bumps _gen and would race with this utterance.
  final gen = ++_gen;

  try {
    // Typed array for Blob — some Chrome builds mishandle raw Uint8List alone.
    final blob = html.Blob([bytes], 'audio/mpeg');
    final url = html.Url.createObjectUrlFromBlob(blob);
    _objectUrl = url;
    final audio = html.AudioElement()
      ..src = url
      ..controls = false
      ..autoplay = false
      ..preload = 'auto'
      ..volume = 1.0;
    // Attach to DOM — improves play() reliability in some Chrome builds.
    audio.style.display = 'none';
    html.document.body?.append(audio);
    _audio = audio;

    final done = Completer<bool>();
    late StreamSubscription<html.Event> endSub;
    late StreamSubscription<html.Event> errSub;
    endSub = audio.onEnded.listen((_) {
      if (!done.isCompleted) done.complete(true);
    });
    errSub = audio.onError.listen((_) {
      if (!done.isCompleted) done.complete(false);
    });

    try {
      await audio.play();
    } catch (_) {
      // Autoplay blocked — try once more after a tick (user just typed/mic).
      try {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await audio.play();
      } catch (_) {
        await endSub.cancel();
        await errSub.cancel();
        try {
          audio.remove();
        } catch (_) {}
        return false;
      }
    }

    if (gen != _gen || token != currentToken()) {
      try {
        audio.pause();
        audio.remove();
      } catch (_) {}
      await endSub.cancel();
      await errSub.cancel();
      return false;
    }

    final ok = await done.future.timeout(
      Duration(seconds: 8 + (bytes.length ~/ 3500).clamp(4, 90)),
      onTimeout: () => true, // played; end event flaky on web
    );

    await endSub.cancel();
    await errSub.cancel();
    try {
      audio.remove();
    } catch (_) {}

    if (gen != _gen || token != currentToken()) return false;
    return ok;
  } catch (_) {
    return false;
  }
}
