import 'dart:typed_data';

/// Non-web: no HTML audio path.
Future<bool> playMp3BytesWeb(
  Uint8List bytes, {
  required int token,
  required int Function() currentToken,
}) async =>
    false;

Future<void> stopMp3Web() async {}
