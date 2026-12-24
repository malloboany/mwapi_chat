import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mwapi_chat/backup_merge.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/conversation_export.dart';

SnapshotRows workspace({
  List<Map<String, Object?>> threads = const [],
  List<Map<String, Object?>> turns = const [],
  List<Map<String, Object?>> files = const [],
  List<Map<String, Object?>> favorites = const [],
}) => {
  'projects': [],
  'project_files': [],
  'threads': threads,
  'turns': turns,
  'generated_files': files,
  'artifact_versions': [],
  'memories': [],
  'prompt_templates': [],
  'library_items': favorites,
  'settings': [],
};

void main() {
  test('concurrent new threads retain their turns, attachment refs and favorites despite ID collisions', () {
    final base = workspace();
    final mine = workspace(
      threads: [
        {'id': 1, 'title': 'Mine'},
      ],
      turns: [
        {'id': 1, 'chat': 1, 'text': 'First'},
      ],
    );
    final theirs = workspace(
      threads: [
        {'id': 1, 'title': 'Theirs'},
      ],
      turns: [
        {'id': 1, 'chat': 1, 'text': 'Earlier'},
        {'id': 2, 'chat': 1, 'text': 'Later'},
      ],
      files: [
        {'id': 1, 'turn': 1},
      ],
      favorites: [
        {'id': 'example-favorite', 'thread_id': 1, 'turn_id': 2},
      ],
    );
    final result = mergeWorkspaceSnapshots(
      mine,
      theirs,
      snapshotManifest(base),
    )!;
    expect(result['threads']!.map((row) => row['title']), ['Mine', 'Theirs']);
    final remoteThread = result['threads']!.last['id'];
    final remoteTurns = result['turns']!
        .where((row) => row['chat'] == remoteThread)
        .toList();
    expect(remoteTurns.map((row) => row['text']), ['Earlier', 'Later']);
    expect(result['generated_files']!.single['turn'], remoteTurns.first['id']);
    expect(result['library_items']!.single['turn_id'], remoteTurns.last['id']);
  });

  test('concurrent appends to a shared conversation keep both new turns', () {
    final base = workspace(
      threads: [
        {
          'id': 1,
          'title': 'Shared',
          'updated': 100,
          'model': 'first',
          'key': 'old',
        },
      ],
      turns: [
        {'id': 1, 'chat': 1, 'text': 'Shared start'},
      ],
    );
    final mine = workspace(
      threads: [
        {...base['threads']!.single, 'updated': 200, 'key': 'first-device'},
      ],
      turns: [
        ...base['turns']!,
        {'id': 2, 'chat': 1, 'text': 'My reply'},
      ],
    );
    final theirs = workspace(
      threads: [
        {...base['threads']!.single, 'updated': 300, 'key': 'second-device'},
      ],
      turns: [
        ...base['turns']!,
        {'id': 2, 'chat': 1, 'text': 'Server reply'},
      ],
    );
    final result = mergeWorkspaceSnapshots(
      mine,
      theirs,
      snapshotManifest(base),
    )!;
    expect(result['threads']!.single['key'], 'second-device');
    expect(result['turns']!.map((row) => row['text']), [
      'Shared start',
      'My reply',
      'Server reply',
    ]);
  });

  test('deleting and modifying the same saved thread requires a decision', () {
    final base = workspace(
      threads: [
        {'id': 1, 'title': 'Shared'},
      ],
    );
    final mine = workspace();
    final theirs = workspace(
      threads: [
        {'id': 1, 'title': 'Edited'},
      ],
    );
    expect(
      mergeWorkspaceSnapshots(mine, theirs, snapshotManifest(base)),
      isNull,
    );
  });

  test('export packages the Markdown with safe attachment paths and optional sources', () async {
    final exported = await buildConversationExport(
      'Example conversation',
      [
        (
          label: 'User',
          turn: Turn(
            'user',
            'Illustrative question',
            attachment: Attachment(
              utf8.encode('Example attachment'),
              'text/plain',
              name: '../private.txt',
            ),
          ),
        ),
        (
          label: 'Assistant',
          turn: const Turn(
            'assistant',
            'Illustrative answer',
            sources: [
              WebSource(
                'Example reference',
                'https://example.com/reference',
                read: true,
              ),
            ],
          ),
        ),
      ],
      pdf: false,
      sources: false,
      attachments: true,
    );
    final files = ZipDecoder().decodeBytes(exported.bytes).files;
    expect(files.map((file) => file.name), [
      'attachments/1-1-.._private.txt',
      'conversation.md',
    ]);
    final markdown = utf8.decode(files.last.content);
    expect(markdown, contains('Illustrative answer'));
    expect(markdown, contains('](attachments/1-1-.._private.txt)'));
    expect(markdown, isNot(contains('https://example.com/reference')));
  });
}
