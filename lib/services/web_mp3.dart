import 'dart:typed_data';

import 'web_mp3_stub.dart' if (dart.library.html) 'web_mp3_web.dart' as impl;

Future<bool> playMp3BytesWeb(
  Uint8List bytes, {
  required int token,
  required int Function() currentToken,
}) =>
    impl.playMp3BytesWeb(bytes, token: token, currentToken: currentToken);

Future<void> stopMp3Web() => impl.stopMp3Web();
