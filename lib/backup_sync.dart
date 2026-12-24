import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'backup_store.dart';
import 'chat.dart';

class BackupCipher {
  static const _channel = MethodChannel('mwapi/backup');
  static final _magic = Uint8List.fromList(ascii.encode('MWAPIB01'));
  static const _overhead = 8 + 12 + 16;
  static const maxFileBytes = maxBackupBytes + _overhead;

  static String newKey() {
    final random = Random.secure();
    return base64UrlEncode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  static Uint8List _key(String value) {
    try {
      final clean = value.trim();
      if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(clean)) {
        throw const FormatException();
      }
      return base64Url.decode(base64Url.normalize(clean));
    } on FormatException {
      throw const ChatError('أدخل مفتاح استرداد صالحاً.');
    }
  }

  static Future<Uint8List> encrypt(Uint8List clear, String key) async {
    if (clear.length > maxBackupBytes) {
      throw const ChatError('النسخة الاحتياطية تتجاوز 32 ميغابايت.');
    }
    final sealed = await _channel.invokeMethod<Uint8List>('encrypt', {
      'key': _key(key),
      'data': clear,
      'aad': _magic,
    });
    if (sealed == null) throw const ChatError('تعذّر تشفير النسخة الاحتياطية.');
    return Uint8List(_magic.length + sealed.length)
      ..setRange(0, _magic.length, _magic)
      ..setRange(_magic.length, _magic.length + sealed.length, sealed);
  }

  static Future<Uint8List> decrypt(Uint8List data, String key) async {
    if (data.length < _overhead ||
        data.length > maxFileBytes ||
        List.generate(
          _magic.length,
          (i) => i,
        ).any((i) => data[i] != _magic[i])) {
      throw const ChatError('تنسيق النسخة الاحتياطية غير صالح.');
    }
    final recoveryKey = _key(key);
    try {
      final clear = await _channel.invokeMethod<Uint8List>('decrypt', {
        'key': recoveryKey,
        'data': Uint8List.sublistView(data, _magic.length),
        'aad': _magic,
      });
      if (clear != null) return clear;
    } on PlatformException {
      // Authentication failed or the backup was altered.
    }
    throw const ChatError('تعذّر فتح النسخة. تحقّق من مفتاح الاسترداد والملف.');
  }
}

enum SyncChoice { keepDevice, keepServer }

enum SyncResult { unchanged, uploaded, downloaded, merged, cancelled }

class BackupSync {
  BackupSync(
    this.store,
    this.client,
    this.endpoint,
    this.recoveryKey, {
    required String username,
    required String password,
  }) : credentials = username.isEmpty && password.isEmpty
           ? null
           : 'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  final BackupStore store;
  final http.Client client;
  final Uri endpoint;
  final String recoveryKey;
  final String? credentials;

  static Uri? address(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        value.trim().contains(RegExp(r'[\s\\]')) ||
        uri.path.isEmpty ||
        uri.path.endsWith('/')) {
      return null;
    }
    return uri;
  }

  Future<SyncResult> run(
    Future<SyncChoice?> Function(bool remoteMissing) resolveConflict,
  ) async {
    BackupCipher._key(recoveryKey);
    final local = await store.snapshot();
    final base = await store.syncBase(endpoint);
    final remote = await _fetch();
    if (remote == null) {
      if (base != null &&
          await resolveConflict(true) != SyncChoice.keepDevice) {
        return SyncResult.cancelled;
      }
      await _upload(local, null);
      return SyncResult.uploaded;
    }
    final remoteDigest = BackupSnapshot(remote.clear, empty: false).digest;
    if (remoteDigest == local.digest) {
      await store.rememberSnapshot(endpoint, local);
      return SyncResult.unchanged;
    }
    final SyncChoice? choice;
    if (local.digest == base || (base == null && local.empty)) {
      choice = SyncChoice.keepServer;
    } else if (remoteDigest == base) {
      choice = SyncChoice.keepDevice;
    } else {
      final merged = base == null
          ? null
          : await store.merge(endpoint, base, local, remote.clear);
      if (merged != null) {
        await _upload(merged, remote.tag, remember: false);
        await store.restore(
          merged.bytes,
          sync: (
            endpoint: endpoint,
            remoteDigest: merged.digest,
            expectedLocal: local.digest,
          ),
        );
        return SyncResult.merged;
      }
      choice = await resolveConflict(false);
    }
    switch (choice) {
      case SyncChoice.keepDevice:
        await _upload(local, remote.tag);
        return SyncResult.uploaded;
      case SyncChoice.keepServer:
        await store.restore(
          remote.clear,
          sync: (
            endpoint: endpoint,
            remoteDigest: remoteDigest,
            expectedLocal: local.digest,
          ),
        );
        return SyncResult.downloaded;
      case null:
        return SyncResult.cancelled;
    }
  }

  http.AbortableRequest _request(String method, Future<void> abort) =>
      http.AbortableRequest(method, endpoint, abortTrigger: abort)
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': ?credentials,
          'Cache-Control': 'no-cache',
        });

  Future<({Uint8List clear, String tag})?> _fetch() async {
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 60), abort.complete);
    try {
      final response = await client.send(_request('GET', abort.future));
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        if (response.statusCode == 404) return null;
        throw _httpError;
      }
      final tag = response.headers['etag'];
      if (tag == null || !RegExp(r'^"[^"]*"$').hasMatch(tag)) {
        await response.stream.listen(null).cancel();
        throw const ChatError('يجب أن يدعم خادم المزامنة ETag قوياً.');
      }
      final bytes = await readBackupBytes(response.stream);
      return (clear: await BackupCipher.decrypt(bytes, recoveryKey), tag: tag);
    } finally {
      timer.cancel();
    }
  }

  Future<void> _upload(
    BackupSnapshot local,
    String? tag, {
    bool remember = true,
  }) async {
    final data = await BackupCipher.encrypt(local.bytes, recoveryKey);
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 60), abort.complete);
    try {
      final request = _request('PUT', abort.future)
        ..headers.addAll({
          'Content-Type': 'application/octet-stream',
          if (tag == null) 'If-None-Match': '*' else 'If-Match': tag,
        })
        ..bodyBytes = data;
      final response = await client.send(request);
      await response.stream.listen(null).cancel();
      if (response.statusCode == 409 || response.statusCode == 412) {
        throw const ChatError(
          'تغيّرت نسخة الخادم أثناء المزامنة. أعد المحاولة.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _httpError;
      }
      if (remember) await store.rememberSnapshot(endpoint, local);
    } finally {
      timer.cancel();
    }
  }

  static const _httpError = ChatError(
    'تعذّر الوصول إلى ملف المزامنة. تحقّق من العنوان والصلاحيات.',
  );
}

Future<Uint8List> readBackupBytes(Stream<List<int>> stream) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > BackupCipher.maxFileBytes) {
      throw const ChatError('النسخة الاحتياطية تتجاوز 32 ميغابايت.');
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}
