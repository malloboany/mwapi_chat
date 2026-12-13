import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:http/http.dart' as http;

import 'chat.dart';

/// Whether [key] can be an API key: printable ASCII only. HTTP clients
/// refuse anything else in a header, such as an Arabic letter typed by
/// mistake, before the request leaves the device.
bool isValidKey(String key) => RegExp(r'^[\x21-\x7e]+$').hasMatch(key);

/// Image models answer a prompt with a picture from /v1/images/generations.
bool isImageModel(String model) {
  final id = model.toLowerCase();
  return id.startsWith('gpt-image-') ||
      id.startsWith('dall-e') ||
      (id.contains('grok') && id.contains('imag'));
}

class Mwapi {
  Mwapi(this.client, this.key);
  final http.Client client;
  final String key;

  Future<Json> _request(String path, [Json? body, Duration? timeout]) async {
    if (!isValidKey(key)) {
      throw const ChatError(
        'في مفتاح API الحالي أحرف لا تكون في المفاتيح، مثل حرف عربي. '
        'احذفه من «المفاتيح» وأضفه من جديد.',
      );
    }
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
    final http.Response response;
    try {
      response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            timeout ??
                (body == null
                    ? const Duration(seconds: 20)
                    : const Duration(minutes: 3)),
          );
    } on TimeoutException {
      throw const ChatError(
        'انتهت مهلة الاتصال. قد يكون الطلب وصل إلى الخدمة.',
      );
    } on SocketException {
      throw const ChatError('تعذّر الاتصال. تحقق من الإنترنت.');
    } on http.ClientException {
      throw const ChatError('انقطع الاتصال بالخدمة.');
    } on FormatException {
      // The client refused the request itself, so nothing was sent.
      throw const ChatError('تعذّر تجهيز الطلب. تحقق من مفتاح API.');
    }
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
        [label, '$operation (HTTP ${response.statusCode})', ?detail].join('\n'),
        status: response.statusCode,
        reason: detail,
      );
    }
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Json) return data;
    } on FormatException {
      // Reported below.
    }
    throw const ChatError('وصل رد غير متوقع من الخدمة.');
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
    // Sub2API reads PDFs in the Messages format only for Claude. For other
    // models it drops them there, so they go in the OpenAI format instead.
    final pdf = turns.any(
      (t) => t.role == 'user' && (t.attachment?.isPdf ?? false),
    );
    if (pdf && !model.toLowerCase().contains('claude')) {
      return _completions(model, turns);
    }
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

  /// Draws [prompt] with an image model and returns the picture as a reply.
  Future<Turn> image(String model, String prompt) async {
    final data = await _request('/v1/images/generations', {
      'model': model,
      'prompt': prompt,
    }, const Duration(minutes: 5));
    final items = data['data'];
    final first = items is List && items.isNotEmpty ? items.first : null;
    final b64 = first is Json ? first['b64_json'] : null;
    final url = first is Json ? first['url'] : null;
    final Uint8List bytes;
    if (b64 is String && b64.isNotEmpty) {
      try {
        bytes = base64Decode(b64);
      } on FormatException {
        throw const ChatError('وصلت صورة غير صالحة من الخدمة.');
      }
    } else if (url is String && Uri.tryParse(url)?.scheme == 'https') {
      bytes = await _download(Uri.parse(url));
    } else {
      throw const ChatError('لم تُرجع الخدمة صورة.');
    }
    final Attachment picture;
    try {
      picture = Attachment.fromBytes(bytes);
    } on ChatError {
      throw const ChatError('وصلت الصورة بصيغة لا يعرضها التطبيق.');
    }
    final usage = data['usage'];
    return _assistant(
      '',
      usage is Json ? usage['input_tokens'] : null,
      usage is Json ? usage['output_tokens'] : null,
      picture,
    );
  }

  Future<Uint8List> _download(Uri url) async {
    try {
      final response = await client
          .get(
            url,
            // Only MWAPI itself gets the key, never another host.
            headers: {
              if (url.host == 'api.mwapi.dev') 'Authorization': 'Bearer $key',
            },
          )
          .timeout(const Duration(minutes: 1));
      if (response.statusCode != 200) {
        throw ChatError(
          'تعذّر تنزيل الصورة من الخدمة (HTTP ${response.statusCode}).',
        );
      }
      return response.bodyBytes;
    } on TimeoutException {
      throw const ChatError('انتهت مهلة تنزيل الصورة.');
    } on SocketException {
      throw const ChatError('تعذّر الاتصال. تحقق من الإنترنت.');
    } on http.ClientException {
      throw const ChatError('انقطع الاتصال أثناء تنزيل الصورة.');
    }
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

  static Turn _assistant(
    String text,
    Object? input,
    Object? output, [
    Attachment? image,
  ]) {
    if (text.trim().isEmpty && image == null) {
      throw const ChatError('لم تُرجع الخدمة رداً نصياً.');
    }
    return Turn(
      'assistant',
      text,
      attachment: image,
      input: input is num ? input.toInt() : null,
      output: output is num ? output.toInt() : null,
    );
  }
}
