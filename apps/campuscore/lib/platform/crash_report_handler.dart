import 'dart:async';

import 'package:flutter/foundation.dart';

import 'crash_report_consent.dart';

/// Installs one process-wide crash hook that records errors locally through
/// [CrashReportService].
///
/// [install] replaces the service when the workspace reopens after enrolment,
/// so hooks are never stacked. The previous [FlutterError.onError] and
/// [PlatformDispatcher.onError] handlers still run after a crash is recorded.
/// The workspace supplies the optional transport. Without one, or without
/// consent and school policy, crashes stay in the local log only.
class CrashReportHandler {
  CrashReportHandler._();

  static CrashReportService? _service;
  static bool _installed = false;
  static FlutterExceptionHandler? _previousFlutterError;
  static bool Function(Object, StackTrace)? _previousPlatformError;

  /// Starts recording crashes through [service].
  static void install(CrashReportService service) {
    _service = service;
    if (_installed) return;
    _installed = true;
    _previousFlutterError = FlutterError.onError;
    FlutterError.onError = _onFlutterError;
    _previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = _onPlatformError;
  }

  /// Restores the handlers that were active before [install].
  static void restore() {
    if (_installed) {
      FlutterError.onError = _previousFlutterError;
      PlatformDispatcher.instance.onError = _previousPlatformError;
    }
    _installed = false;
    _service = null;
    _previousFlutterError = null;
    _previousPlatformError = null;
  }

  static void _onFlutterError(FlutterErrorDetails details) {
    _record(details.exception, details.stack ?? StackTrace.empty);
    final previous = _previousFlutterError;
    if (previous != null) {
      previous(details);
    } else {
      FlutterError.presentError(details);
    }
  }

  static bool _onPlatformError(Object error, StackTrace stack) {
    _record(error, stack);
    final previous = _previousPlatformError;
    if (previous != null) return previous(error, stack);
    return false;
  }

  static void _record(Object error, StackTrace stack) {
    final service = _service;
    if (service == null) return;
    try {
      final event = CrashEvent.fromError(error, stack);
      // A logging failure must never throw inside an error hook.
      unawaited(service.recordCrash(event).catchError((Object _) {}));
    } catch (_) {
      // Never rethrow from a global crash hook.
    }
  }
}
