import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_language.dart';
import 'brand.dart';
import 'localization.dart';
import 'preferences.dart';
import 'voice.dart';
import 'telemetry.dart';

Future<void> savePreferences(BuildContext context, AppPreferences next) async {
  final scope = PreferencesScope.maybeOf(context);
  if (scope == null) return;
  try {
    await scope.save(next);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.couldNotSaveSettings)),
      );
    }
  }
}

/// The same language control is available during setup and in settings.
class AppLanguagePicker extends StatelessWidget {
  const AppLanguagePicker({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = PreferencesScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.translate_outlined),
      title: Text(context.l10n.appLanguage),
      subtitle: DropdownButton<String>(
        value: scope.preferences.language,
        isExpanded: true,
        onChanged: (language) {
          if (language != null) {
            savePreferences(
              context,
              scope.preferences.copyWith(language: language),
            );
          }
        },
        items: [
          for (final language in AppLanguage.values)
            DropdownMenuItem(
              value: language.tag,
              child: Text(
                lookupAppLocalizations(language.locale).languageName,
                textDirection: language == AppLanguage.arabic
                    ? TextDirection.rtl
                    : TextDirection.ltr,
              ),
            ),
        ],
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.openMemory,
    required this.openPrompts,
    this.openBackup,
    required this.openAssistantSettings,
    required this.openKeys,
    required this.openGateways,
    required this.openUsage,
    required this.supportsUsage,
    required this.deleteAll,
  });

  final Future<void> Function() openMemory,
      openPrompts,
      openAssistantSettings,
      openKeys,
      openGateways,
      openUsage;
  final Future<void> Function()? openBackup;
  final bool Function() supportsUsage;
  final Future<bool> Function() deleteAll;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _NotificationPermissionTile extends StatefulWidget {
  const _NotificationPermissionTile();

  @override
  State<_NotificationPermissionTile> createState() =>
      _NotificationPermissionTileState();
}

class _NotificationPermissionTileState
    extends State<_NotificationPermissionTile>
    with WidgetsBindingObserver {
  Map? status;
  bool requesting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> refresh() async {
    final next = await Telemetry.call<Map>('status');
    if (mounted) setState(() => status = next);
  }

  Future<void> request() async {
    setState(() => requesting = true);
    await Telemetry.call<bool>('notificationPermission');
    await refresh();
    if (mounted) setState(() => requesting = false);
  }

  @override
  Widget build(BuildContext context) {
    if (status?['configured'] != true ||
        status?['permissionRequired'] != true) {
      return const SizedBox.shrink();
    }
    final enabled = status?['notifications'] == true;
    return ListTile(
      leading: const Icon(Icons.notifications_outlined),
      title: Text(context.l10n.notificationPermission),
      subtitle: Text(
        context.tr(enabled ? appSource.enabled : appSource.disabled),
      ),
      trailing: Icon(
        enabled ? Icons.check_circle_outline : Icons.chevron_right,
      ),
      onTap: enabled || requesting ? null : request,
    );
  }
}

class _SettingsPageState extends State<SettingsPage> {
  Future<void> open(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final usageSupported = widget.supportsUsage();
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.settings)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const AppLanguagePicker(),
            ListTile(
              leading: const Icon(Icons.record_voice_over_outlined),
              title: Text(context.l10n.voiceAndSpeech),
              trailing: const Icon(Icons.keyboard_arrow_down_rounded),
              onTap: () => showVoiceSettings(context),
            ),
            const _NotificationPermissionTile(),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(context.l10n.balanceAndUsage),
              subtitle: usageSupported
                  ? null
                  : Text(context.l10n.thisGatewayDoesNotProvideBalanceAnd),
              enabled: usageSupported,
              onTap: usageSupported ? () => open(widget.openUsage) : null,
            ),
            ListTile(
              leading: const Icon(Icons.psychology_outlined),
              title: Text(context.l10n.memory),
              onTap: () => open(widget.openMemory),
            ),
            ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text(context.l10n.assistantsRoutingAndMcp),
              onTap: () => open(widget.openAssistantSettings),
            ),
            ListTile(
              leading: const Icon(Icons.bookmarks_outlined),
              title: Text(context.l10n.promptLibrary),
              onTap: () => open(widget.openPrompts),
            ),
            ListTile(
              leading: const Icon(Icons.key_outlined),
              title: Text(context.l10n.keys),
              onTap: () => open(widget.openKeys),
            ),
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(context.l10n.gatewaySettings),
              onTap: () => open(widget.openGateways),
            ),
            if (widget.openBackup case final backup?)
              ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: Text(context.l10n.backupAndSync),
                onTap: () => open(backup),
              ),
            const Divider(),
            Text(
              context.l10n.chatsAndPrivacy,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ListTile(
              leading: Icon(
                Icons.delete_sweep_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(context.l10n.deleteAllConversations),
              subtitle: Text(
                context.l10n.clearTheGeneralAndProjectConversationHistory,
              ),
              onTap: () async {
                if (await widget.deleteAll() && context.mounted) {
                  Navigator.pop(context);
                }
              },
            ),
            const Divider(height: 32),
            const AppFooter(),
          ],
        ),
      ),
    );
  }
}

/// The same controls used from Settings and when speech playback fails.
Future<void> showVoiceSettings(
  BuildContext context, {
  String? failedLanguage,
}) async {
  final action = await showDialog<String>(
    context: context,
    builder: (dialog) => _VoiceSettingsDialog(failedLanguage: failedLanguage),
  );
  if (!context.mounted || action == null) return;
  var opened = false;
  try {
    opened = switch (action) {
      'settings' => await VoiceService.openTtsSettings(),
      'install' => await VoiceService.installTtsData(),
      'google' => await launchUrl(
        Uri.https('play.google.com', '/store/apps/details', {
          'id': 'com.google.android.tts',
        }),
        mode: LaunchMode.externalApplication,
      ),
      _ => false,
    };
  } catch (_) {
    // Device-specific speech settings may be unavailable.
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.couldNotOpenThePageSearchDevice)),
    );
  }
}

class _VoiceSettingsDialog extends StatelessWidget {
  const _VoiceSettingsDialog({this.failedLanguage});
  final String? failedLanguage;

  @override
  Widget build(BuildContext context) {
    final preferences = context.preferences;
    final android = defaultTargetPlatform == TargetPlatform.android;
    final title = failedLanguage == null
        ? appSource.voiceAndSpeech
        : failedLanguage!.startsWith('ar')
        ? appSource.arabicVoiceSetup
        : appSource.textToSpeechSetup;
    return AlertDialog(
      scrollable: true,
      title: Text(context.tr(title)),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('dictation-${preferences.dictationLanguage}'),
            initialValue: preferences.dictationLanguage,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.l10n.dictationLanguage,
            ),
            items: [
              DropdownMenuItem(
                value: 'ar-SY',
                child: Text(appSource.languageName),
              ),
              DropdownMenuItem(
                value: 'en-US',
                child: Text(
                  lookupAppLocalizations(const Locale('en')).languageName,
                ),
              ),
            ],
            onChanged: (language) {
              if (language != null) {
                savePreferences(
                  context,
                  preferences.copyWith(dictationLanguage: language),
                );
              }
            },
          ),
          DropdownButtonFormField<String>(
            key: ValueKey('reading-${preferences.readingLanguage}'),
            initialValue: preferences.readingLanguage,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.l10n.readAloudLanguage,
            ),
            items: [
              DropdownMenuItem(
                value: 'auto',
                child: Text(context.l10n.automaticReplyLanguage),
              ),
              DropdownMenuItem(
                value: 'ar',
                child: Text(appSource.languageName),
              ),
              DropdownMenuItem(
                value: 'en-US',
                child: Text(
                  lookupAppLocalizations(const Locale('en')).languageName,
                ),
              ),
            ],
            onChanged: (language) {
              if (language != null) {
                savePreferences(
                  context,
                  preferences.copyWith(readingLanguage: language),
                );
              }
            },
          ),
          if (android) ...[
            Text(context.l10n.openTextToSpeechSettingsAndChoose),
            Text(context.l10n.inTheEngineSettingsChooseInstallVoice),
            Text(context.l10n.onSamsungDevicesSettingsGeneralManagementText),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, 'settings'),
              icon: const Icon(Icons.settings_outlined),
              label: Text(context.l10n.openSpeechSettings),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, 'install'),
              icon: const Icon(Icons.download_outlined),
              label: Text(context.l10n.installVoiceData),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'google'),
              icon: const Icon(Icons.shop_outlined),
              label: Text(context.l10n.installOrUpdateGoogleSpeechEngine),
            ),
          ] else
            Text(context.l10n.onAppleDevicesManageSystemVoicesIn),
          if (failedLanguage != null)
            Text(context.l10n.afterInstallingTheVoiceReturnToThe),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }
}
