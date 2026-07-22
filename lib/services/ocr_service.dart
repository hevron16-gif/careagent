import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Simple on-device OCR (Android/iOS). Desktop returns empty string.
class OcrService {
  TextRecognizer? _recognizer;

  Future<String> recognize(String imagePath) async {
    // ML Kit is not available on Windows/Linux/macOS desktop builds.
    if (kIsWeb) return '';
    if (!(Platform.isAndroid || Platform.isIOS)) {
      return '';
    }

    try {
      _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
      final input = InputImage.fromFilePath(imagePath);
      final result = await _recognizer!.processImage(input);
      return result.text.trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> dispose() async {
    await _recognizer?.close();
    _recognizer = null;
  }
}
