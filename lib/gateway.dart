import 'chat.dart';
import 'localization.dart';

/// Wire format used for chat and the accompanying authentication header.
enum GatewayProtocol {
  sub2api,
  openai,
  anthropic;

  String get label => switch (this) {
    sub2api => appSource.sub2apiAuto,
    openai => 'OpenAI Chat Completions',
    anthropic => 'Anthropic Messages',
  };
}

/// Each saved key belongs to exactly one gateway. The base includes the API
/// prefix, so an endpoint such as /api/v1 is preserved without duplicating /v1.
class Gateway {
  const Gateway(this.name, this.baseUrl, this.protocol);

  final String name;
  final String baseUrl;
  final GatewayProtocol protocol;

  static const mwapi = Gateway(
    'MWAPI',
    'https://api.mwapi.dev/v1',
    GatewayProtocol.sub2api,
  );
  static const presets = [
    mwapi,
    Gateway(
      'OpenRouter',
      'https://openrouter.ai/api/v1',
      GatewayProtocol.openai,
    ),
    Gateway('OpenAI', 'https://api.openai.com/v1', GatewayProtocol.openai),
    Gateway(
      'Anthropic',
      'https://api.anthropic.com/v1',
      GatewayProtocol.anthropic,
    ),
    Gateway('DeepSeek', 'https://api.deepseek.com', GatewayProtocol.openai),
    Gateway('WandAPI', 'https://wandapi.ai/v1', GatewayProtocol.anthropic),
  ];

  bool get supportsUsage => protocol == GatewayProtocol.sub2api;

  /// Validate without connecting. Sub2API provides /v1 at a bare host.
  /// Other providers use their documented API base URL, including bare hosts.
  static Gateway? custom(
    String name,
    String address,
    GatewayProtocol protocol,
  ) {
    final value = address.trim();
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        value.contains(RegExp(r'[\s\\]')) ||
        uri.pathSegments.any((part) => part == '..' || part == '.')) {
      return null;
    }
    final prefix = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (RegExp(
      r'/(?:chat/completions|messages|models|images/(?:generations|edits)|usage|responses)$',
    ).hasMatch(prefix)) {
      return null;
    }
    final base = uri.replace(
      path: prefix.isEmpty && protocol == GatewayProtocol.sub2api
          ? '/v1'
          : prefix,
    );
    return Gateway(
      name.trim().isEmpty ? base.host : name.trim(),
      base.toString(),
      protocol,
    );
  }

  /// Callers use the canonical Sub2API paths; replace their /v1 prefix
  /// with the configured service base path.
  Uri endpoint(String path) {
    final base = Uri.parse(baseUrl);
    return base.replace(path: '${base.path}${path.substring('/v1'.length)}');
  }

  Map<String, String> credentials(String key) =>
      protocol == GatewayProtocol.anthropic
      ? {'x-api-key': key}
      : {'Authorization': 'Bearer $key'};

  bool owns(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      Uri.parse(baseUrl).origin == uri.origin;

  Json toJson() => {
    'name': name,
    'baseUrl': baseUrl,
    'protocol': protocol.name,
  };

  static Gateway? fromJson(Object? json) {
    if (json is! Map || json['name'] is! String || json['baseUrl'] is! String) {
      return null;
    }
    final protocol = GatewayProtocol.values
        .where((p) => p.name == json['protocol'])
        .firstOrNull;
    if (protocol == null) return null;
    return custom(json['name'] as String, json['baseUrl'] as String, protocol);
  }
}
