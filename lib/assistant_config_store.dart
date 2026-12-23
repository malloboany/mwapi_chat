import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'assistant_models.dart';

class AssistantConfigStore {
  const AssistantConfigStore(this.vault);
  final FlutterSecureStorage vault;
  static const key = 'mwapi.assistant_config';
  Future<AssistantConfig> load() async {
    final value = await vault.read(key: key);
    if (value == null) return const AssistantConfig();
    final json = jsonDecode(value);
    if (json is! Map) return const AssistantConfig();
    return AssistantConfig(
      assistants: (json['assistants'] as List? ?? [])
          .map(AssistantProfile.fromJson)
          .whereType<AssistantProfile>()
          .toList(),
      servers: (json['servers'] as List? ?? [])
          .map(McpServer.fromJson)
          .whereType<McpServer>()
          .toList(),
      smartRouting: json['smartRouting'] == true,
    );
  }

  Future<void> save(AssistantConfig config) => vault.write(
    key: key,
    value: jsonEncode({
      'assistants': config.assistants.map((item) => item.toJson()).toList(),
      'servers': config.servers.map((item) => item.toJson()).toList(),
      'smartRouting': config.smartRouting,
    }),
  );
}
