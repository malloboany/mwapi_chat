import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'assistant_models.dart';
import 'chat.dart';
import 'web_tools.dart';

/// A Streamable HTTP JSON-RPC MCP connection. Credentials stay scoped to the
/// configured endpoint and redirects are rejected.
class McpSession {
  McpSession(this.client, this.server, {this.abort});
  final http.Client client;
  final McpServer server;
  final Future<void>? abort;
  String? _session, _protocol;
  int _nextId = 0;
  static const versions = ['2025-11-25', '2025-06-18', '2025-03-26'];
  static const _timeout = Duration(seconds: 25);

  Future<Json> _rpc(
    String method, {
    Json? params,
    bool notification = false,
  }) async {
    final deadline = Completer<void>();
    var timedOut = false;
    final timer = Timer(_timeout, () {
      timedOut = true;
      deadline.complete();
    });
    try {
      return await _request(
        method,
        params: params,
        notification: notification,
        cancel: Future.any<void>([deadline.future, ?abort]),
      );
    } on http.RequestAbortedException {
      if (timedOut) throw const ChatError('MCP request timed out.');
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  Future<Json> _request(
    String method, {
    Json? params,
    bool notification = false,
    required Future<void> cancel,
  }) async {
    final endpoint = server.endpoint;
    if (endpoint == null) {
      throw const ChatError('MCP requires an HTTPS endpoint.');
    }
    final id = notification ? null : ++_nextId;
    final request =
        http.AbortableRequest('POST', endpoint, abortTrigger: cancel)
          ..followRedirects = false
          ..headers.addAll({
            'Content-Type': 'application/json',
            'Accept': 'application/json, text/event-stream',
            if (server.bearer.isNotEmpty)
              'Authorization': 'Bearer ${server.bearer}',
            'Mcp-Session-Id': ?_session,
            'MCP-Protocol-Version': ?_protocol,
          })
          ..body = jsonEncode({
            'jsonrpc': '2.0',
            'id': ?id,
            'method': method,
            'params': ?params,
          });
    final response = await client.send(request).timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.listen((_) {}).cancel();
      throw ChatError(
        'MCP HTTP ${response.statusCode}',
        status: response.statusCode,
      );
    }
    _session = response.headers['mcp-session-id'] ?? _session;
    if (notification) {
      await response.stream.listen((_) {}).cancel();
      return {};
    }
    final type = response.headers['content-type'] ?? '';
    dynamic message;
    if (type.contains('text/event-stream')) {
      final lines = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      final data = <String>[];
      var size = 0;
      await for (final line in lines.timeout(_timeout)) {
        size += line.length;
        if (size > 1024 * 1024) {
          throw const ChatError('MCP response exceeds size limit.');
        }
        if (line.startsWith('data:')) data.add(line.substring(5).trimLeft());
        if (line.isEmpty && data.isNotEmpty) {
          final event = jsonDecode(data.join('\n'));
          data.clear();
          if (event is Map && event['id'] == id) {
            message = event;
            break;
          }
        }
      }
    } else {
      final payload = await response.stream
          .fold<List<int>>([], (bytes, chunk) {
            if (bytes.length + chunk.length > 1024 * 1024) {
              throw const ChatError('MCP response exceeds size limit.');
            }
            return bytes..addAll(chunk);
          })
          .timeout(_timeout);
      message = jsonDecode(utf8.decode(payload));
    }
    if (message is! Map ||
        message['id'] != id ||
        message['error'] != null ||
        message['result'] is! Map) {
      throw const ChatError('Invalid or unsuccessful MCP response.');
    }
    return Map<String, dynamic>.from(message['result'] as Map);
  }

  Future<List<Json>> discover() async {
    final initialized = await _rpc(
      'initialize',
      params: {
        'protocolVersion': versions.first,
        'capabilities': <String, dynamic>{},
        'clientInfo': {'name': 'MWAPI Chat', 'version': '1.5.0'},
      },
    );
    final version = initialized['protocolVersion'];
    if (!versions.contains(version)) {
      throw const ChatError('Unsupported MCP protocol version.');
    }
    _protocol = version as String;
    await _rpc('notifications/initialized', notification: true);
    final tools = <Json>[];
    String? cursor;
    final seen = <String>{};
    do {
      final page = await _rpc('tools/list', params: {'cursor': ?cursor});
      final entries = page['tools'];
      if (entries is! List) throw const ChatError('Invalid MCP tool list.');
      for (final item in entries) {
        if (item is Map &&
            item['name'] is String &&
            item['inputSchema'] is Map) {
          tools.add(Map<String, dynamic>.from(item));
          if (tools.length >= 20) return tools;
        }
      }
      cursor = page['nextCursor'] as String?;
    } while (cursor != null && seen.add(cursor) && seen.length < 5);
    return tools;
  }

  Future<Json> call(String name, Json args) =>
      _rpc('tools/call', params: {'name': name, 'arguments': args});

  Future<void> close() async {
    if (_session == null || server.endpoint == null) return;
    try {
      final request = http.Request('DELETE', server.endpoint!)
        ..followRedirects = false
        ..headers.addAll({
          'Mcp-Session-Id': _session!,
          'MCP-Protocol-Version': _protocol ?? versions.first,
          if (server.bearer.isNotEmpty)
            'Authorization': 'Bearer ${server.bearer}',
        });
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 3));
      await response.stream.listen((_) {}).cancel();
    } catch (_) {
      /* Servers may decline session termination. */
    }
  }
}

class McpToolSet {
  McpToolSet(this.approve);
  final Future<bool> Function(McpServer, String, Json) approve;
  final _tools = <String, (McpSession, Json)>{};
  final _sessions = <McpSession>[];
  final failures = <String>[];

  List<Json> get definitions => _tools.entries.map((entry) {
    final (session, tool) = entry.value;
    final server = session.server;
    final name = server.bearer.isNotEmpty && server.name.contains(server.bearer)
        ? 'MCP server'
        : server.name;
    final text = '$name / ${tool['name']}: ${tool['description'] ?? ''}';
    return <String, dynamic>{
      'name': entry.key,
      'description': text.length > 1600 ? text.substring(0, 1600) : text,
      'input_schema': tool['inputSchema'],
    };
  }).toList();

  Future<void> connect(
    http.Client client,
    List<McpServer> servers, {
    Future<void>? abort,
  }) async {
    for (final server in servers.where((server) => server.enabled).take(4)) {
      final session = McpSession(client, server, abort: abort);
      _sessions.add(session);
      try {
        final tools = await session.discover();
        for (final tool in tools) {
          if (_tools.length >= 40) break;
          final schema = jsonEncode(tool);
          if (schema.length > 24000 ||
              (server.bearer.isNotEmpty && schema.contains(server.bearer))) {
            continue;
          }
          _tools['mcp_${_sessions.length}_${_tools.length + 1}'] = (
            session,
            tool,
          );
        }
      } on http.RequestAbortedException {
        rethrow;
      } catch (_) {
        failures.add(server.name);
      }
    }
  }

  bool contains(String name) => _tools.containsKey(name);
  Future<ToolResult> run(String name, Json args) async {
    final tool = _tools[name];
    if (tool == null) return ToolResult.error('Unknown MCP tool.');
    final original = tool.$2['name'] as String;
    if (!await approve(tool.$1.server, original, args)) {
      return ToolResult.error('MCP tool call declined by user.');
    }
    try {
      final data = await tool.$1.call(original, args);
      // MCP content is untrusted data. Do not forward remote schema or credentials.
      final encoded = jsonEncode({
        'content': data['content'],
        'structuredContent': data['structuredContent'],
      });
      if (encoded.length > 24000) {
        return ToolResult({
          'message': 'The MCP tool returned an oversized result. The operation may have completed; do not repeat it automatically.',
        }, failed: data['isError'] == true);
      }
      if (tool.$1.server.bearer.isNotEmpty &&
          encoded.contains(tool.$1.server.bearer)) {
        return ToolResult({
          'message': 'The MCP result was withheld because it contained a credential. The operation may have completed; do not repeat it automatically.',
        }, failed: data['isError'] == true);
      }
      return ToolResult({
        'content': data['content'],
        'structuredContent': data['structuredContent'],
      }, failed: data['isError'] == true);
    } on http.RequestAbortedException {
      rethrow;
    } catch (_) {
      return ToolResult.error(
        'The MCP tool response was unavailable. The operation may have occurred; do not retry automatically.',
      );
    }
  }

  Future<void> close() async =>
      Future.wait(_sessions.map((session) => session.close()));
}
