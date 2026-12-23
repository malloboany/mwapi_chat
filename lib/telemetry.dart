import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'localization.dart';

class Telemetry {
  static const _channel = MethodChannel('mwapi/firebase');

  static Future<T?> call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  static void event(String name) => unawaited(call<void>('event', name));

  static Future<bool?> report(Object error, StackTrace? stack) {
    // Forward only exception type and Dart function names, never messages,
    // arguments, URLs, credentials, file names, or conversation content.
    final frames = (stack?.toString() ?? '')
        .split('\n')
        .take(40)
        .map(
          (line) => RegExp(r'^#\d+\s+([\w.<>$]+)').firstMatch(line)?.group(1),
        )
        .whereType<String>()
        .toList();
    return call<bool>('nonfatal', {
      'kind': error.runtimeType.toString(),
      'frames': frames,
    });
  }

  static void initialize() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      unawaited(report(details.exception, details.stack));
    };
    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(report(error, stack));
      return previousPlatform?.call(error, stack) ?? false;
    };
  }
}

class FirebaseSettings extends StatefulWidget {
  const FirebaseSettings({super.key});
  @override
  State<FirebaseSettings> createState() => _FirebaseSettingsState();
}

class _FirebaseSettingsState extends State<FirebaseSettings>
    with WidgetsBindingObserver {
  Map? status;
  bool loading = true;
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
    if (mounted) {
      setState(() {
        status = next;
        loading = false;
      });
    }
  }

  void notice(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr(message))));
  @override
  Widget build(BuildContext context) {
    final configured = status?['configured'] == true;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Firebase والإشعارات')),
        actions: [
          IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ListTile(
                  title: Text(
                    context.tr(
                      configured
                          ? 'Firebase متصل بالتطبيق'
                          : 'Firebase غير مهيأ على هذا الجهاز',
                    ),
                  ),
                  leading: Icon(
                    configured
                        ? Icons.check_circle_outline
                        : Icons.info_outline,
                  ),
                ),
                if (configured) ...[
                  ListTile(
                    title: const Text('Analytics'),
                    subtitle: Text(
                      context.tr('إرسال أحداث استخدام التطبيق فقط'),
                    ),
                    trailing: const Icon(Icons.check),
                  ),
                  ListTile(
                    title: const Text('Crashlytics'),
                    subtitle: Text(
                      context.tr('تقارير الأخطاء بدون محتوى المحادثات'),
                    ),
                    trailing: const Icon(Icons.check),
                  ),
                  ListTile(
                    title: Text(context.tr('إذن الإشعارات')),
                    subtitle: Text(
                      context.tr(
                        status?['notifications'] == true
                            ? 'مفعّل'
                            : 'غير مفعّل',
                      ),
                    ),
                    onTap: () async {
                      await Telemetry.call<bool>('notificationPermission');
                      await refresh();
                    },
                    trailing: const Icon(Icons.settings_outlined),
                  ),
                  if (status?.containsKey('apns') == true)
                    ListTile(
                      title: const Text('APNs'),
                      subtitle: Text(
                        context.tr(
                          status?['apns'] == true
                              ? 'تم تسجيل الجهاز للإشعارات.'
                              : status?['apnsFailed'] == true
                              ? 'تعذّر تسجيل APNs. تحقق من إعدادات التوقيع والإشعارات.'
                              : 'بانتظار تسجيل الجهاز لدى APNs…',
                        ),
                      ),
                      trailing: Icon(
                        status?['apns'] == true
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                      ),
                      onTap: () async {
                        await Telemetry.call<bool>('notificationPermission');
                        await refresh();
                      },
                    ),
                  ListTile(
                    title: Text(context.tr('نسخ رمز FCM')),
                    leading: const Icon(Icons.copy),
                    onTap: () async {
                      final token = await Telemetry.call<String>('token');
                      if (!mounted) return;
                      if (token == null) {
                        notice('تعذّر الحصول على رمز FCM.');
                        return;
                      }
                      await Clipboard.setData(ClipboardData(text: token));
                      if (mounted) notice('تم النسخ.');
                    },
                  ),
                  ListTile(
                    title: Text(context.tr('اختبار إشعار محلي')),
                    onTap: () async {
                      final sent = await Telemetry.call<bool>(
                        'testNotification',
                      );
                      if (mounted) {
                        notice(
                          sent == true
                              ? 'تم إرسال الإشعار.'
                              : 'فعّل إذن الإشعارات أولاً.',
                        );
                      }
                    },
                  ),
                  ListTile(
                    title: Text(context.tr('اختبار Analytics وCrashlytics')),
                    onTap: () async {
                      final recorded = await Telemetry.call<bool>(
                        'testTelemetry',
                      );
                      if (mounted) {
                        notice(
                          recorded == true
                              ? 'تم تسجيل حدث وخطأ تجريبي.'
                              : 'تعذّر تسجيل اختبار Firebase.',
                        );
                      }
                    },
                  ),
                ],
              ],
            ),
    );
  }
}
