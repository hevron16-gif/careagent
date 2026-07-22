import 'web_speech_stub.dart'
    if (dart.library.html) 'web_speech_web.dart' as impl;

/// Platform speech helpers (Chrome neural voices on web).
Future<bool> webSpeak(String text, {required bool isRu}) =>
    impl.webSpeak(text, isRu: isRu);

Future<void> webStopSpeak() => impl.webStopSpeak();

String? webBestVoiceName({required bool isRu}) =>
    impl.webBestVoiceName(isRu: isRu);
