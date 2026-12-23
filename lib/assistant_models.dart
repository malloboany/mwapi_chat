import 'dart:convert';

class AssistantProfile {
  const AssistantProfile(
    this.id,
    this.name,
    this.instructions,
    this.model, {
    this.mcp = true,
  });
  final String id, name, instructions, model;
  final bool mcp;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'instructions': instructions,
    'model': model,
    'mcp': mcp,
  };
  static AssistantProfile? fromJson(Object? value) {
    if (value is! Map || value['id'] is! String || value['name'] is! String) {
      return null;
    }
    return AssistantProfile(
      value['id'] as String,
      value['name'] as String,
      value['instructions'] as String? ?? '',
      value['model'] as String? ?? '',
      mcp: value['mcp'] != false,
    );
  }

  static AssistantProfile? decode(String? value) {
    try {
      return value == null ? null : fromJson(jsonDecode(value));
    } catch (_) {
      return null;
    }
  }
}

class McpServer {
  const McpServer(
    this.id,
    this.name,
    this.url,
    this.bearer, {
    this.enabled = true,
  });
  final String id, name, url, bearer;
  final bool enabled;
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'bearer': bearer,
    'enabled': enabled,
  };
  static McpServer? fromJson(Object? value) {
    if (value is! Map ||
        value['id'] is! String ||
        value['name'] is! String ||
        value['url'] is! String) {
      return null;
    }
    final server = McpServer(
      value['id'] as String,
      value['name'] as String,
      value['url'] as String,
      value['bearer'] as String? ?? '',
      enabled: value['enabled'] != false,
    );
    return server.endpoint == null ? null : server;
  }

  Uri? get endpoint {
    final uri = Uri.tryParse(url);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty &&
            !uri.hasFragment
        ? uri
        : null;
  }

  McpServer withEnabled(bool value) =>
      McpServer(id, name, url, bearer, enabled: value);
}

class AssistantConfig {
  const AssistantConfig({
    this.assistants = const [],
    this.servers = const [],
    this.smartRouting = false,
  });
  final List<AssistantProfile> assistants;
  final List<McpServer> servers;
  final bool smartRouting;
  AssistantConfig copyWith({
    List<AssistantProfile>? assistants,
    List<McpServer>? servers,
    bool? smartRouting,
  }) => AssistantConfig(
    assistants: assistants ?? this.assistants,
    servers: servers ?? this.servers,
    smartRouting: smartRouting ?? this.smartRouting,
  );
}
