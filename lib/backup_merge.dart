import 'dart:convert';

import 'package:crypto/crypto.dart';

typedef SnapshotRows = Map<String, List<Map<String, Object?>>>;

const _numberedTables = [
  'projects',
  'threads',
  'turns',
  'project_files',
  'generated_files',
  'memories',
  'prompt_templates',
];

const _references = <String, Map<String, String>>{
  'project_files': {'project': 'projects'},
  'threads': {'project': 'projects', 'parent': 'threads'},
  'turns': {'chat': 'threads'},
  'generated_files': {'turn': 'turns'},
  'artifact_versions': {'chat': 'threads'},
  'library_items': {'thread_id': 'threads', 'turn_id': 'turns'},
};

String _identity(String table, Map<String, Object?> row) => switch (table) {
  'settings' => row['key'] as String,
  'artifact_versions' =>
    '${row['chat']}:${row['turn_index']}:${row['artifact_index']}:${row['revision']}',
  _ => row['id'].toString(),
};

String _digest(Map<String, Object?> row) =>
    sha256.convert(utf8.encode(jsonEncode(row))).toString();

Map<String, String> snapshotManifest(SnapshotRows tables) => {
  for (final entry in tables.entries)
    for (final row in entry.value)
      '${entry.key}|${_identity(entry.key, row)}': _digest(row),
};

/// Merge edits against the last shared manifest. New rows can share a numeric
/// ID across devices. Remap the server's new rows and repair their references.
SnapshotRows? mergeWorkspaceSnapshots(
  SnapshotRows local,
  SnapshotRows remote,
  Map<String, String> base,
) {
  final remapping = <String, Map<int, int>>{};
  for (final table in _numberedTables) {
    final mine = {for (final row in local[table]!) row['id'] as int: row};
    final theirs = remote[table]!;
    var next = 0;
    for (final id in [...mine.keys, ...theirs.map((row) => row['id'] as int)]) {
      if (id > next) next = id;
    }
    final ids = <int, int>{};
    var moveFollowing = false;
    for (final row in theirs) {
      final id = row['id'] as int;
      if (base.containsKey('$table|$id')) continue;
      if (mine.containsKey(id)) moveFollowing = true;
      if (moveFollowing) ids[id] = ++next;
    }
    remapping[table] = ids;
  }

  // Artifact revisions use turn positions. Only combine concurrent appends
  // to a shared conversation when neither device has position-based revisions.
  final indexedChats = {
    for (final revision in [
      ...local['artifact_versions']!,
      ...remote['artifact_versions']!,
    ])
      revision['chat'],
  };
  const lastUsed = {'updated', 'model', 'key'};
  final merged = <String, List<Map<String, Object?>>>{};
  for (final table in local.keys) {
    final mine = {for (final row in local[table]!) _identity(table, row): row};
    final theirs = <String, Map<String, Object?>>{};
    for (final row in remote[table]!) {
      final shifted = {...row};
      if (row['id'] case final int id?) {
        shifted['id'] = remapping[table]?[id] ?? id;
      }
      for (final reference
          in (_references[table] ?? const <String, String>{}).entries) {
        if (row[reference.key] case final int id?) {
          shifted[reference.key] = remapping[reference.value]?[id] ?? id;
        }
      }
      final identity = _identity(table, shifted);
      if (theirs.containsKey(identity)) return null;
      theirs[identity] = shifted;
    }
    final rows = <Map<String, Object?>>[];
    for (final id in {...mine.keys, ...theirs.keys}) {
      final before = base['$table|$id'];
      final left = mine[id];
      final right = theirs[id];
      final a = left == null ? null : _digest(left);
      final b = right == null ? null : _digest(right);
      final Map<String, Object?>? chosen;
      if (a == b || b == before) {
        chosen = left;
      } else if (a == before) {
        chosen = right;
      } else if (table == 'threads' &&
          before != null &&
          left != null &&
          right != null &&
          !indexedChats.contains(left['id']) &&
          left.keys
              .where((key) => !lastUsed.contains(key))
              .every((key) => left[key] == right[key]) &&
          left['updated'] is int &&
          right['updated'] is int) {
        chosen = (left['updated'] as int) >= (right['updated'] as int)
            ? left
            : right;
      } else {
        return null;
      }
      if (chosen != null) rows.add(chosen);
    }
    if (table == 'memories') {
      final names = <String>{};
      rows.retainWhere(
        (row) => names.add(
          (row['text'] as String).replaceAllMapped(
            RegExp('[A-Z]'),
            (match) => match[0]!.toLowerCase(),
          ),
        ),
      );
    }
    rows.sort((left, right) {
      if (table == 'artifact_versions') {
        for (final key in [
          'chat',
          'turn_index',
          'artifact_index',
          'revision',
        ]) {
          final order = (left[key] as int).compareTo(right[key] as int);
          if (order != 0) return order;
        }
      }
      if (left['id'] case final int id?) {
        return id.compareTo(right['id'] as int);
      }
      return _identity(table, left).compareTo(_identity(table, right));
    });
    merged[table] = rows;
  }

  // A deletion and a new child on the other device cannot be combined safely.
  for (final entry in _references.entries) {
    for (final reference in entry.value.entries) {
      if (entry.key == 'threads' && reference.key == 'parent') continue;
      final parents = merged[reference.value]!.map((row) => row['id']).toSet();
      if (merged[entry.key]!.any(
        (row) =>
            row[reference.key] != null && !parents.contains(row[reference.key]),
      )) {
        return null;
      }
    }
  }
  return merged;
}
