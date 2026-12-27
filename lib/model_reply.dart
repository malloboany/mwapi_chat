import 'dart:convert';

import 'chat.dart';
import 'localization.dart';

class ToolCall {
  const ToolCall(this.id, this.name, this.arguments);
  final String id;
  final String name;
  final Object? arguments;

  Json? get input {
    try {
      final data = arguments is String
          ? jsonDecode(arguments as String)
          : arguments;
      return data is Json ? data : null;
    } on FormatException {
      return null;
    }
  }
}

/// Accumulates both the SSE and ordinary JSON representations of one model round.
class ModelReply {
  ModelReply(this.anthropic, this.onText);
  final bool anthropic;
  final void Function(String)? onText;
  final _blocks = <int, Json>{};
  final _arguments = <int, StringBuffer>{};
  final _openAiCalls = <int, Json>{};
  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  String? stop;
  int? input;
  int? output;
  bool done = false;

  String get text => _text.toString();
  List<Json> get _content =>
      (_blocks.keys.toList()..sort()).map((i) => _blocks[i]!).toList();
  List<Json> get _calls => (_openAiCalls.keys.toList()..sort())
      .map((i) => _openAiCalls[i]!)
      .toList();

  List<ToolCall> get tools => anthropic
      ? _content
            .where((b) => b['type'] == 'tool_use')
            .map(
              (b) => ToolCall(
                b['id'] as String? ?? '',
                b['name'] as String? ?? '',
                b['input'],
              ),
            )
            .toList()
      : _calls.map((b) {
          final function = b['function'] as Json;
          return ToolCall(
            b['id'] as String? ?? '',
            function['name'] as String? ?? '',
            function['arguments'],
          );
        }).toList();

  Json get assistantMessage => {
    'role': 'assistant',
    if (anthropic)
      'content': _content
    else ...{
      'content': text.isEmpty ? null : text,
      if (_calls.isNotEmpty) 'tool_calls': _calls,
      if (_reasoning.isNotEmpty) 'reasoning_content': _reasoning.toString(),
    },
  };

  void _append(Object? value) {
    if (value is! String || value.isEmpty) return;
    _text.write(value);
    onText?.call(text);
  }

  void _textBlock(Object? value) {
    if (_text.isNotEmpty) _append('\n');
    _append(value);
  }

  void _usage(Object? usage) {
    if (usage is! Json) return;
    final incoming = usage[anthropic ? 'input_tokens' : 'prompt_tokens'];
    final outgoing = usage[anthropic ? 'output_tokens' : 'completion_tokens'];
    if (incoming is num) input = incoming.toInt();
    if (outgoing is num) output = outgoing.toInt();
  }

  void json(Json data) {
    _checkError(data);
    _usage(data['usage']);
    if (anthropic) {
      final content = data['content'];
      if (content is List) {
        for (final (i, block) in content.whereType<Json>().indexed) {
          _blocks[i] = Map.of(block);
          if (block['type'] == 'text') _textBlock(block['text']);
        }
      }
      stop = data['stop_reason'] as String?;
    } else {
      final choice = (data['choices'] as List?)?.whereType<Json>().firstOrNull;
      final message = choice?['message'];
      if (message is Json) {
        _consumeOpenAi(message);
      }
      stop = choice?['finish_reason'] as String?;
    }
    done = true;
  }

  void event(Json data) {
    _checkError(data);
    if (!anthropic) {
      _usage(data['usage']);
      final choice = (data['choices'] as List?)?.whereType<Json>().firstOrNull;
      final delta = choice?['delta'];
      if (delta is Json) _consumeOpenAi(delta);
      final reason = choice?['finish_reason'];
      if (reason is String) {
        stop = reason;
        done = true;
      }
      return;
    }
    final index = data['index'] as int? ?? 0;
    switch (data['type']) {
      case 'message_start':
        final message = data['message'];
        if (message is Json) _usage(message['usage']);
      case 'content_block_start':
        final block = data['content_block'];
        if (block is Json) {
          _blocks[index] = Map.of(block);
          if (block['type'] == 'text') _textBlock(block['text']);
        }
      case 'content_block_delta':
        final delta = data['delta'];
        final block = _blocks[index];
        if (delta is! Json || block == null) return;
        switch (delta['type']) {
          case 'text_delta':
            block['text'] = '${block['text'] ?? ''}${delta['text'] ?? ''}';
            _append(delta['text']);
          case 'input_json_delta':
            _arguments
                .putIfAbsent(index, StringBuffer.new)
                .write(delta['partial_json'] ?? '');
          case 'thinking_delta':
            block['thinking'] =
                '${block['thinking'] ?? ''}${delta['thinking'] ?? ''}';
          case 'signature_delta':
            block['signature'] =
                '${block['signature'] ?? ''}${delta['signature'] ?? ''}';
        }
      case 'content_block_stop':
        final argument = _arguments.remove(index);
        if (argument != null && _blocks[index] != null) {
          try {
            _blocks[index]!['input'] = jsonDecode(argument.toString());
          } on FormatException {
            _blocks[index]!['input'] = null;
          }
        }
      case 'message_delta':
        final delta = data['delta'];
        if (delta is Json) stop = delta['stop_reason'] as String?;
        _usage(data['usage']);
      case 'message_stop':
        done = true;
    }
  }

  void _consumeOpenAi(Json message) {
    final content = message['content'];
    if (content is List) {
      for (final block in content.whereType<Json>()) {
        if (block['type'] == 'text') _textBlock(block['text']);
      }
    } else {
      _append(content);
    }
    final reasoning = message['reasoning_content'];
    if (reasoning is String) _reasoning.write(reasoning);
    final calls = message['tool_calls'];
    if (calls is! List) return;
    for (final (i, chunk) in calls.whereType<Json>().indexed) {
      final index = chunk['index'] as int? ?? i;
      final call = _openAiCalls.putIfAbsent(
        index,
        () => {
          'id': '',
          'type': 'function',
          'function': {'name': '', 'arguments': ''},
        },
      );
      if (chunk['id'] is String) call['id'] = '${call['id']}${chunk['id']}';
      final fragment = chunk['function'];
      if (fragment is Json) {
        final function = call['function'] as Json;
        function['name'] = '${function['name']}${fragment['name'] ?? ''}';
        function['arguments'] =
            '${function['arguments']}${fragment['arguments'] ?? ''}';
      }
    }
  }

  static void _checkError(Json data) {
    if (data['type'] == 'error' || data['error'] != null) {
      throw ChatError(appSource.theServiceStoppedRespondingDueToA);
    }
  }
}

/// SSE is line based; a single event may be split across network chunks.
Stream<String> sseData(Stream<List<int>> stream) async* {
  final lines = stream.transform(utf8.decoder).transform(const LineSplitter());
  final data = <String>[];
  await for (final line in lines) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield data.join('\n');
      data.clear();
    } else if (line.startsWith('data:')) {
      final value = line.substring(5);
      data.add(value.startsWith(' ') ? value.substring(1) : value);
    }
  }
  if (data.isNotEmpty) yield data.join('\n');
}
