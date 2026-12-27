import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'backup_store.dart';
import 'backup_sync.dart';
import 'chat.dart';
import 'localization.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({
    super.key,
    required this.store,
    required this.client,
    required this.onRestored,
  });

  final BackupStore store;
  final http.Client client;
  final Future<void> Function() onRestored;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final recoveryKey = TextEditingController();
  final url = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  bool showKey = false;
  String? status;

  @override
  void dispose() {
    recoveryKey.dispose();
    url.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> work(Future<String?> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = null;
    });
    String? message;
    try {
      message = await action();
    } catch (error) {
      message = error is ChatError
          ? error.message
          : appSource.theBackupOrSyncOperationFailed;
    } finally {
      if (mounted) {
        setState(() {
          status = message;
          busy = false;
        });
      }
    }
  }

  Future<String?> export() async {
    final snapshot = await widget.store.snapshot();
    final data = await BackupCipher.encrypt(snapshot.bytes, recoveryKey.text);
    final date = DateTime.now().toIso8601String().substring(0, 10);
    final location = await FilePicker.saveFile(
      fileName: 'mwapi-backup-$date.mwbackup',
      bytes: data,
      darwinOptions: const DarwinOptions(saveExtensions: ['mwbackup']),
    );
    return location == null ? null : appSource.encryptedBackupSaved;
  }

  Future<String?> restore() async {
    final file = await FilePicker.pickFile();
    if (file == null) return null;
    final clear = await BackupCipher.decrypt(
      await readBackupBytes(file.readAsByteStream()),
      recoveryKey.text,
    );
    if (!mounted) return null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.restoreBackup),
        content: Text(dialog.l10n.theBackupWillReplaceThisDeviceS),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.restore),
          ),
        ],
      ),
    );
    if (confirmed != true) return null;
    await widget.store.restore(clear);
    await widget.onRestored();
    return appSource.backupRestored;
  }

  Future<String?> sync() async {
    final endpoint = BackupSync.address(url.text);
    if (endpoint == null) {
      throw ChatError(appSource.enterTheHttpsUrlOfTheWebdav);
    }
    final result = await BackupSync(
      widget.store,
      widget.client,
      endpoint,
      recoveryKey.text,
      username: username.text.trim(),
      password: password.text,
    ).run(resolveConflict);
    if (result == SyncResult.downloaded || result == SyncResult.merged) {
      await widget.onRestored();
    }
    return switch (result) {
      SyncResult.unchanged => appSource.theDeviceAndServerCopiesMatch,
      SyncResult.uploaded => appSource.encryptedBackupUploaded,
      SyncResult.downloaded => appSource.serverCopySyncedToThisDevice,
      SyncResult.merged => appSource.deviceAndServerChangesMerged,
      SyncResult.cancelled => null,
    };
  }

  Future<SyncChoice?> resolveConflict(bool remoteMissing) async {
    if (!mounted) return null;
    return showDialog<SyncChoice>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.syncConflict),
        content: Text(
          dialog.tr(
            remoteMissing
                ? appSource.theServerFileIsMissingCreateIt
                : appSource.theDeviceAndServerCopiesDifferThe,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.l10n.cancel),
          ),
          if (!remoteMissing)
            OutlinedButton(
              onPressed: () => Navigator.pop(dialog, SyncChoice.keepServer),
              child: Text(dialog.l10n.useServerCopy),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, SyncChoice.keepDevice),
            child: Text(dialog.l10n.useDeviceCopy),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: Text(context.l10n.backupAndSync)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  context
                      .l10n
                      .encryptedBackupsIncludeChatsProjectsMemoryTemplates,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: recoveryKey,
                  enabled: !busy,
                  obscureText: !showKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: context.l10n.recoveryKey,
                    suffixIcon: IconButton(
                      tooltip: context.tr(
                        showKey
                            ? appSource.hideRecoveryKey
                            : appSource.showRecoveryKey,
                      ),
                      icon: Icon(
                        showKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () => setState(() => showKey = !showKey),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    ValueListenableBuilder(
                      valueListenable: recoveryKey,
                      builder: (context, value, _) => TextButton(
                        onPressed: busy || value.text.isNotEmpty
                            ? null
                            : () => recoveryKey.text = BackupCipher.newKey(),
                        child: Text(context.l10n.generateKey),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: recoveryKey,
                      builder: (context, value, _) => TextButton(
                        onPressed: busy || value.text.trim().isEmpty
                            ? null
                            : () async {
                                await Clipboard.setData(
                                  ClipboardData(text: value.text.trim()),
                                );
                                if (mounted) {
                                  setState(
                                    () => status = appSource.recoveryKeyCopied,
                                  );
                                }
                              },
                        child: Text(context.l10n.copyRecoveryKey),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: busy ? null : () => work(export),
                      icon: const Icon(Icons.download_outlined),
                      label: Text(context.l10n.exportEncryptedBackup),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => work(restore),
                      icon: const Icon(Icons.restore),
                      label: Text(context.l10n.restoreFromFile),
                    ),
                  ],
                ),
                const Divider(height: 32),
                Text(
                  context.l10n.webdavSync,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(context.l10n.useTheSameFileUrlAndRecovery),
                const SizedBox(height: 12),
                TextField(
                  controller: url,
                  enabled: !busy,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: context.l10n.webdavFileUrl,
                    hintText: 'https://example.com/dav/mwapi.mwbackup',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: username,
                  enabled: !busy,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: context.l10n.webdavUsername,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: password,
                  enabled: !busy,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.webdavPassword,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.tonalIcon(
                    onPressed: busy ? null : () => work(sync),
                    icon: const Icon(Icons.sync),
                    label: Text(context.l10n.syncNow),
                  ),
                ),
                if (busy) const LinearProgressIndicator(),
                if (status case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(context.tr(message)),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
