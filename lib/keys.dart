import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'chat.dart';
import 'gateway.dart';
import 'localization.dart';

/// A named gateway key and the model last used with it.
class ApiKey {
  const ApiKey(
    this.id,
    this.name,
    this.secret, {
    this.model = '',
    this.gateway = Gateway.mwapi,
  });
  final String id;
  final String name;
  final String secret;
  final String model;
  final Gateway gateway;

  /// The last characters of the key, enough to tell keys apart.
  String get hint => secret.length <= 4
      ? '••••'
      : '••••${secret.substring(secret.length - 4)}';

  ApiKey copyWith({String? name, String? model}) => ApiKey(
    id,
    name ?? this.name,
    secret,
    model: model ?? this.model,
    gateway: gateway,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'key': secret,
    'model': model,
    'gateway': gateway.toJson(),
  };

  static ApiKey? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'], secret = json['key'];
    if (id is! String || name is! String || secret is! String) return null;
    if (secret.isEmpty) return null;
    final model = json['model'];
    // Old keyrings were exclusively MWAPI. Never send a key with an invalid
    // stored gateway to a different service.
    final gateway = json.containsKey('gateway')
        ? Gateway.fromJson(json['gateway'])
        : Gateway.mwapi;
    if (gateway == null) return null;
    return ApiKey(
      id,
      name,
      secret,
      model: model is String ? model : '',
      gateway: gateway,
    );
  }
}

/// The saved keys and which one the app uses. Changes return a new ring.
class Keyring {
  const Keyring(this.keys, this.activeId);
  final List<ApiKey> keys;
  final String? activeId;

  static const empty = Keyring([], null);

  ApiKey? get active =>
      keys.where((k) => k.id == activeId).firstOrNull ?? keys.firstOrNull;

  ApiKey? byId(String? id) => keys.where((k) => k.id == id).firstOrNull;

  /// Detect duplicate credentials, and prevent reusing a saved secret on a
  /// different origin. Alternative API paths/protocols on one origin are allowed.
  ApiKey? bySecret(String secret, {Gateway? gateway}) => keys
      .where(
        (k) =>
            k.secret == secret &&
            (gateway == null ||
                !k.gateway.owns(Uri.parse(gateway.baseUrl)) ||
                (k.gateway.baseUrl == gateway.baseUrl &&
                    k.gateway.protocol == gateway.protocol)),
      )
      .firstOrNull;

  /// The default name for the next key: «مفتاح 1», «مفتاح 2»…
  String get nextName {
    for (var n = keys.length + 1; ; n++) {
      final name = appSource.numberedKey((n).toString());
      if (keys.every((k) => k.name != name)) return name;
    }
  }

  /// Adds [secret] and makes it the active key.
  Keyring add(String name, String secret, {Gateway gateway = Gateway.mwapi}) {
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final label = name.trim().isEmpty ? nextName : name.trim();
    return Keyring([...keys, ApiKey(id, label, secret, gateway: gateway)], id);
  }

  Keyring select(String id) => byId(id) == null ? this : Keyring(keys, id);

  Keyring rename(String id, String name) => name.trim().isEmpty
      ? this
      : _map(id, (k) => k.copyWith(name: name.trim()));

  Keyring setModel(String id, String model) =>
      _map(id, (k) => k.copyWith(model: model));

  /// Removes a key, unless it is the last one: the app needs at least one.
  Keyring remove(String id) {
    if (keys.length <= 1 || byId(id) == null) return this;
    final rest = keys.where((k) => k.id != id).toList();
    return Keyring(rest, activeId == id ? rest.first.id : activeId);
  }

  Keyring _map(String id, ApiKey Function(ApiKey) change) =>
      Keyring([for (final k in keys) k.id == id ? change(k) : k], activeId);
}

/// Keeps the keyring in the device's secure storage.
class KeyStore {
  const KeyStore(this.vault);
  final FlutterSecureStorage vault;

  static const _keys = 'mwapi.keys';
  static const _active = 'mwapi.active_key';
  // Before named keys, the app kept a single key here.
  static const _legacy = 'mwapi.api_key';

  Future<Keyring> load() async {
    final raw = await vault.read(key: _keys);
    final decoded = raw == null ? null : jsonDecode(raw);
    final keys = decoded is List
        ? decoded.map(ApiKey.fromJson).whereType<ApiKey>().toList()
        : <ApiKey>[];
    if (keys.isEmpty) {
      final legacy = (await vault.read(key: _legacy))?.trim() ?? '';
      if (legacy.isEmpty) return Keyring.empty;
      final ring = Keyring.empty.add(appSource.primaryKey, legacy);
      await save(ring);
      await vault.delete(key: _legacy);
      return ring;
    }
    final ring = Keyring(keys, await vault.read(key: _active));
    return Keyring(ring.keys, ring.active!.id);
  }

  Future<void> save(Keyring ring) async {
    await vault.write(
      key: _keys,
      value: jsonEncode([for (final k in ring.keys) k.toJson()]),
    );
    final active = ring.active;
    if (active == null) {
      await vault.delete(key: _active);
    } else {
      await vault.write(key: _active, value: active.id);
    }
  }
}
