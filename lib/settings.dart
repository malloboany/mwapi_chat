import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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
        SnackBar(content: Text(context.tr('تعذّر حفظ الإعدادات.'))),
      );
    }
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
      title: Text(context.tr('إذن الإشعارات')),
      subtitle: Text(context.tr(enabled ? 'مفعّل' : 'غير مفعّل')),
      trailing: Icon(
        enabled ? Icons.check_circle_outline : Icons.chevron_right,
      ),
      onTap: enabled || requesting ? null : request,
    );
  }
}

class _SettingsPageState extends State<SettingsPage> {
  late final Future<String?> version = _version();

  Future<String?> _version() async {
    try {
      return await const MethodChannel('mwapi/app')
          .invokeMethod<String>('version');
    } catch (_) {
      return null;
    }
  }

  Future<void> open(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final preferences = context.preferences;
    final usageSupported = widget.supportsUsage();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الإعدادات'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              leading: const Icon(Icons.translate_outlined),
              title: Text(context.tr('لغة التطبيق')),
              trailing: DropdownButton<String>(
                value: preferences.language,
                onChanged: PreferencesScope.maybeOf(context) == null
                    ? null
                    : (language) {
                        if (language != null) {
                          savePreferences(
                            context,
                            preferences.copyWith(language: language),
                          );
                        }
                      },
                items: const [
                  DropdownMenuItem(value: 'ar', child: Text('العربية')),
                  DropdownMenuItem(value: 'en', child: Text('English')),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.record_voice_over_outlined),
              title: Text(context.tr('الصوت والنطق')),
              trailing: const Icon(Icons.keyboard_arrow_down_rounded),
              onTap: () => showVoiceSettings(context),
            ),
            const _NotificationPermissionTile(),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(context.tr('الرصيد والاستخدام')),
              subtitle: usageSupported
                  ? null
                  : Text(
                      context.tr(
                        'هذه البوابة لا توفر بيانات الرصيد والاستخدام.',
                      ),
                    ),
              enabled: usageSupported,
              onTap: usageSupported ? () => open(widget.openUsage) : null,
            ),
            ListTile(
              leading: const Icon(Icons.psychology_outlined),
              title: Text(context.tr('الذاكرة')),
              onTap: () => open(widget.openMemory),
            ),
            ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text(context.tr('المساعدون والتوجيه وMCP')),
              onTap: () => open(widget.openAssistantSettings),
            ),
            ListTile(
              leading: const Icon(Icons.bookmarks_outlined),
              title: Text(context.tr('مكتبة البرومبتات')),
              onTap: () => open(widget.openPrompts),
            ),
            ListTile(
              leading: const Icon(Icons.key_outlined),
              title: Text(context.tr('المفاتيح')),
              onTap: () => open(widget.openKeys),
            ),
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(context.tr('إعدادات البوابات')),
              onTap: () => open(widget.openGateways),
            ),
            if (widget.openBackup case final backup?)
              ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: Text(context.tr('النسخ الاحتياطي والمزامنة')),
                onTap: () => open(backup),
              ),
            const Divider(),
            Text(
              context.tr('المحادثات والخصوصية'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ListTile(
              leading: Icon(
                Icons.delete_sweep_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(context.tr('حذف جميع المحادثات')),
              subtitle: Text(
                context.tr('حذف السجل العام وسجل جميع المشاريع من الجهاز.'),
              ),
              onTap: () async {
                if (await widget.deleteAll() && context.mounted) {
                  Navigator.pop(context);
                }
              },
            ),
            const Divider(height: 32),
            FutureBuilder<String?>(
              future: version,
              builder: (context, snapshot) => Center(
                child: Text(
                  '${context.tr('رقم النسخة')} ${snapshot.data ?? '—'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            const Center(child: Credit()),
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
      SnackBar(
        content: Text(
          context.tr(
            'تعذّر فتح الصفحة. ابحث في إعدادات الجهاز عن «تحويل النص إلى كلام»، أو عن Speech Recognition & Synthesis في Google Play.',
          ),
        ),
      ),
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
        ? 'الصوت والنطق'
        : failedLanguage!.startsWith('ar')
        ? 'إعداد الصوت العربي'
        : 'إعداد قراءة النصوص';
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
              labelText: context.tr('لغة الإملاء الصوتي'),
            ),
            items: const [
              DropdownMenuItem(value: 'ar-SY', child: Text('العربية')),
              DropdownMenuItem(value: 'en-US', child: Text('English')),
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
              labelText: context.tr('لغة قراءة الردود'),
            ),
            items: [
              DropdownMenuItem(
                value: 'auto',
                child: Text(context.tr('تلقائي حسب لغة الرد')),
              ),
              const DropdownMenuItem(value: 'ar', child: Text('العربية')),
              const DropdownMenuItem(value: 'en-US', child: Text('English')),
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
            Text(
              context.tr(
                'افتح إعدادات تحويل النص إلى كلام واختر محركاً يدعم اللغة، مثل محرك Google.',
              ),
            ),
            Text(
              context.tr(
                'من إعدادات المحرك اختر «تثبيت بيانات الصوت» ونزّل اللغة المطلوبة.',
              ),
            ),
            Text(
              context.tr(
                'على أجهزة Samsung: الإعدادات ← الإدارة العامة ← تحويل النص إلى كلام.',
              ),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, 'settings'),
              icon: const Icon(Icons.settings_outlined),
              label: Text(context.tr('فتح إعدادات النطق')),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, 'install'),
              icon: const Icon(Icons.download_outlined),
              label: Text(context.tr('تثبيت بيانات الصوت')),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'google'),
              icon: const Icon(Icons.shop_outlined),
              label: Text(context.tr('تثبيت أو تحديث محرك Google')),
            ),
          ] else
            Text(
              context.tr(
                'على أجهزة Apple، أدر أصوات النظام من إعدادات تسهيلات الاستخدام والصوت.',
              ),
            ),
          if (failedLanguage != null)
            Text(
              context.tr(
                'بعد تثبيت الصوت، ارجع إلى المحادثة واضغط زر قراءة الرد مجدداً.',
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('إغلاق')),
        ),
      ],
    );
  }
}
