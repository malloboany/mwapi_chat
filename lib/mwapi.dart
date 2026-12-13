import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:http/http.dart' as http;

import 'chat.dart';

class Mwapi {
  Mwapi(this.client, this.key);
  final http.Client client;
  final String key;

  Future<Json> _request(String path, [Json? body]) async {
    final request =
        http.Request(
            body == null ? 'GET' : 'POST',
            Uri.https('api.mwapi.dev', path),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $key',
            'anthropic-version': '2023-06-01',
            'accept': 'application/json',
          });
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    try {
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            body == null
                ? const Duration(seconds: 20)
                : const Duration(minutes: 3),
          );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final mime = response.headers['content-type']
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        final challenge = response.headers['cf-mitigated'] == 'challenge';
        final format = challenge
            ? 'challenge'
            : mime == 'text/html'
            ? 'html'
            : mime == 'application/json'
            ? 'json'
            : 'other';
        final operation = '${request.method} $path';
        if (kDebugMode) {
          debugPrint(
            'MWAPI $operation HTTP ${response.statusCode} response=$format',
          );
        }
        final label = switch (response.statusCode) {
          401 => 'لم تقبل الخدمة بيانات الاعتماد.',
          403 when challenge => 'رفضت طبقة الحماية الطلب وأرسلت صفحة تحقق.',
          403 => 'رفضت الخدمة الوصول إلى هذا المسار.',
          402 => 'الرصيد المتاح غير كافٍ.',
          413 => 'حجم المحادثة كبير. جرّب صورة أصغر أو افتح محادثة جديدة.',
          429 => 'بلغت حد الاستخدام. حاول لاحقاً.',
          400 || 404 => 'تحقق من توفر النموذج ودعمه للطلب.',
          _ => 'تعذّر إكمال الطلب لدى الخدمة.',
        };
        // Show the provider's explanation in the app. Keep response content
        // and credentials out of Logcat, even when the provider echoes input.
        String? detail;
        if (!challenge && mime != 'text/html') {
          try {
            final payload = jsonDecode(utf8.decode(response.bodyBytes));
            if (payload is Map) {
              final error = payload['error'];
              final message = error is Map ? error['message'] : error;
              final reason = message is String ? message : payload['message'];
              if (reason is String && reason.trim().isNotEmpty) {
                final scrubbed = reason
                    .replaceAll(key, '•••')
                    .replaceAll(
                      RegExp(r'Bearer\s+[^\s,;]+', caseSensitive: false),
                      'Bearer •••',
                    )
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .trim();
                detail = scrubbed.length > 220
                    ? '${scrubbed.substring(0, 220)}…'
                    : scrubbed;
              }
            }
          } on FormatException {
            // HTML and plain-text error pages may omit their content type.
          }
        }
        throw ChatError(
          [
            label,
            '$operation (HTTP ${response.statusCode})',
            ?detail,
          ].join('\n'),
          status: response.statusCode,
          reason: detail,
        );
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Json) throw const FormatException();
      return data;
    } on FormatException {
      throw const ChatError('وصل رد غير متوقع من الخدمة.');
    } on TimeoutException {
      throw const ChatError(
        'انتهت مهلة الاتصال. قد يكون الطلب وصل إلى الخدمة.',
      );
    } on SocketException {
      throw const ChatError('تعذّر الاتصال. تحقق من الإنترنت.');
    } on http.ClientException {
      throw const ChatError('انقطع الاتصال بالخدمة.');
    }
  }

  Future<List<String>> models() async {
    final data = (await _request('/v1/models'))['data'];
    if (data is! List) throw const ChatError('تعذّر قراءة قائمة النماذج.');
    return data
        .whereType<Json>()
        .map((e) => e['id'])
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
  }

  Future<Json> usage() => _request('/v1/usage');

  /// Models whose key group refused `/v1/messages`. They use the OpenAI Chat
  /// Completions format for as long as this client lives.
  final _chatCompletions = <String>{};

  Future<Turn> reply(String model, List<Turn> turns) async {
    if (!_chatCompletions.contains(model)) {
      try {
        return await _messages(model, turns);
      } on ChatError catch (e) {
        // Sub2API refuses this before forwarding upstream, so the request was
        // not processed or billed and is safe to send again.
        if (e.status != 403 ||
            !(e.reason?.contains('does not allow /v1/messages') ?? false)) {
          rethrow;
        }
        _chatCompletions.add(model);
        if (kDebugMode) {
          debugPrint('MWAPI $model uses /v1/chat/completions');
        }
      }
    }
    return _completions(model, turns);
  }

  Future<Turn> _messages(String model, List<Turn> turns) async {
    final data = await _request('/v1/messages', {
      'model': model,
      'max_tokens': 4096,
      'messages': turns.map((t) => t.toApi()).toList(),
    });
    final usage = data['usage'];
    return _assistant(
      _texts(data['content']),
      usage is Json ? usage['input_tokens'] : null,
      usage is Json ? usage['output_tokens'] : null,
    );
  }

  Future<Turn> _completions(String model, List<Turn> turns) async {
    final data = await _request('/v1/chat/completions', {
      'model': model,
      'max_tokens': 4096,
      'messages': turns.map((t) => t.toOpenAi()).toList(),
    });
    final choices = data['choices'];
    final message = choices is List && choices.isNotEmpty
        ? choices.first is Json
              ? (choices.first as Json)['message']
              : null
        : null;
    final content = message is Json ? message['content'] : null;
    final usage = data['usage'];
    return _assistant(
      content is String ? content : _texts(content),
      usage is Json ? usage['prompt_tokens'] : null,
      usage is Json ? usage['completion_tokens'] : null,
    );
  }

  /// Joins the text parts of an Anthropic or OpenAI content list.
  static String _texts(Object? parts) => parts is List
      ? parts
            .whereType<Json>()
            .where((b) => b['type'] == 'text')
            .map((b) => b['text'])
            .whereType<String>()
            .join('\n')
      : '';

  static Turn _assistant(String text, Object? input, Object? output) {
    if (text.trim().isEmpty) {
      throw const ChatError('لم تُرجع الخدمة رداً نصياً.');
    }
    return Turn(
      'assistant',
      text,
      input: input is num ? input.toInt() : null,
      output: output is num ? output.toInt() : null,
    );
  }
}
