import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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
