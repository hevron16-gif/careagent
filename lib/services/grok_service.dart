import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// xAI Grok chat client (OpenAI-compatible Chat Completions).
///
/// Desktop: https://api.x.ai/v1/chat/completions
/// Web:     http://127.0.0.1:8787/xai/v1/... (local CORS proxy)
class GrokService {
  GrokService({
    http.Client? client,
    String? baseUrl,
    this.model = 'grok-4.5',
  })  : _baseUrlOverride = baseUrl,
        _client = client ?? http.Client();

  final http.Client _client;
  final String? _baseUrlOverride;
  String model;

  String get baseUrl => _baseUrlOverride ?? ApiConfig.xaiBaseUrl;

  static const _defaultTimeout = Duration(seconds: 28);

  bool get isConfigured => false; // key checked per-call

  /// Chat with conversation history.
  /// [messages] entries: {role: system|user|assistant, content: string}
  Future<GrokResult> chat({
    required String apiKey,
    required List<Map<String, String>> messages,
    double temperature = 0.7,
    int? maxTokens,
  }) async {
    var key = apiKey.trim();
    // Hosted product token — Netlify care-proxy replaces with server XAI_API_KEY.
    if (key.isEmpty || key.toUpperCase() == 'HOSTED') {
      if (ApiConfig.isHostedProduct || ApiConfig.usesProxy) {
        key = ApiConfig.hostedBearer;
      } else {
        return GrokResult.fail('API key is empty');
      }
    }

    final uri = Uri.parse('$baseUrl/chat/completions');
    final body = <String, dynamic>{
      'model': model,
      'messages': messages,
      'temperature': temperature,
      'stream': false,
    };
    if (maxTokens != null) body['max_tokens'] = maxTokens;

    try {
      final response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $key',
              'X-Care-Mode': 'hosted',
            },
            body: jsonEncode(body),
          )
          .timeout(_defaultTimeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final snippet = response.body.length > 400
            ? '${response.body.substring(0, 400)}…'
            : response.body;
        // Surface billing errors clearly
        if (response.statusCode == 403 &&
            (snippet.contains('credits') || snippet.contains('license'))) {
          return GrokResult.fail(
            'Нет кредитов xAI (403). Пополните: https://console.x.ai — $snippet',
          );
        }
        return GrokResult.fail(
          'HTTP ${response.statusCode}: $snippet',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return GrokResult.fail('Unexpected response shape');
      }
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) {
        return GrokResult.fail('No choices in response');
      }
      final first = choices.first;
      if (first is! Map) {
        return GrokResult.fail('Invalid choice');
      }
      final message = first['message'];
      if (message is! Map) {
        return GrokResult.fail('Invalid message');
      }
      final content = message['content']?.toString().trim() ?? '';
      if (content.isEmpty) {
        return GrokResult.fail('Empty model content');
      }
      return GrokResult.ok(content);
    } on Exception catch (e) {
      return GrokResult.fail(e.toString());
    }
  }

  void dispose() {
    _client.close();
  }
}

class GrokResult {
  const GrokResult._({required this.ok, this.text, this.error});

  factory GrokResult.ok(String text) =>
      GrokResult._(ok: true, text: text);
  factory GrokResult.fail(String error) =>
      GrokResult._(ok: false, error: error);

  final bool ok;
  final String? text;
  final String? error;
}
