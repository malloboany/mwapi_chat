import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mwapi_chat/backup_store.dart';
import 'package:mwapi_chat/backup_sync.dart';
import 'package:mwapi_chat/chat.dart';

class _Store extends Fake implements BackupStore {
  _Store(String contents, {this.base, bool empty = false})
    : local = BackupSnapshot(utf8.encode(contents), empty: empty);

  BackupSnapshot local;
  String? base;
  int restores = 0;

  @override
  Future<BackupSnapshot> snapshot() async => local;

  @override
  Future<String?> syncBase(Uri endpoint) async => base;

  @override
  Future<void> rememberSnapshot(Uri endpoint, BackupSnapshot snapshot) async =>
      base = snapshot.digest;

  @override
  Future<BackupSnapshot?> merge(
    Uri endpoint,
    String commonDigest,
    BackupSnapshot local,
    Uint8List remote,
  ) async => null;

  @override
  Future<void> restore(
    Uint8List clear, {
    ({Uri endpoint, String remoteDigest, String expectedLocal})? sync,
  }) async {
    expect(sync?.expectedLocal, local.digest);
    restores++;
    local = BackupSnapshot(clear, empty: false);
    base = sync?.remoteDigest;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('mwapi/backup');
  final endpoint = Uri.parse('https://dav.example.com/backups/test.mwbackup');

  setUp(() {
    // Simulate the native envelope to exercise sync independently of platform channels.
    messenger.setMockMethodCallHandler(channel, (call) async {
      final data = (call.arguments as Map)['data'] as Uint8List;
      return switch (call.method) {
        'encrypt' => Uint8List.fromList([
          ...Uint8List(12),
          ...data,
          ...Uint8List(16),
        ]),
        'decrypt' => Uint8List.sublistView(data, 12, data.length - 16),
        _ => throw MissingPluginException(),
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'a fresh device pulls an existing snapshot with the same recovery key',
    () async {
      final key = BackupCipher.newKey();
      final store = _Store('empty', empty: true);
      final remote = await BackupCipher.encrypt(
        utf8.encode('sample backup'),
        key,
      );
      final client = MockClient((request) async {
        expect(request.url, endpoint);
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        return http.Response.bytes(
          remote,
          200,
          headers: {'etag': '"revision-1"'},
        );
      });
      final sync = BackupSync(
        store,
        client,
        endpoint,
        key,
        username: '',
        password: '',
      );
      expect(
        await sync.run((_) async => fail('No conflict expected')),
        SyncResult.downloaded,
      );
      expect(utf8.decode(store.local.bytes), 'sample backup');
      expect(store.restores, 1);
      expect(store.base, store.local.digest);
    },
  );

  test(
    'divergent snapshots prompt and a stale remote tag cannot overwrite data',
    () async {
      final key = BackupCipher.newKey();
      final common = BackupSnapshot(utf8.encode('shared'), empty: false).digest;
      final store = _Store('local change', base: common);
      final remote = await BackupCipher.encrypt(
        utf8.encode('remote change'),
        key,
      );
      var writes = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response.bytes(
            remote,
            200,
            headers: {'etag': '"old-tag"'},
          );
        }
        writes++;
        expect(request.method, 'PUT');
        expect(request.headers['If-Match'], '"old-tag"');
        expect(request.followRedirects, isFalse);
        return http.Response('', 412);
      });
      final sync = BackupSync(
        store,
        client,
        endpoint,
        key,
        username: '',
        password: '',
      );

      expect(
        await sync.run((missing) async {
          expect(missing, isFalse);
          return null;
        }),
        SyncResult.cancelled,
      );
      expect(writes, 0);

      await expectLater(
        sync.run((_) async => SyncChoice.keepDevice),
        throwsA(isA<ChatError>()),
      );
      expect(writes, 1);
      expect(store.restores, 0);
      expect(store.base, common);
    },
  );
}
