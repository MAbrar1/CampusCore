import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app.dart';
import 'core/console_api.dart';

/// `flutter run --dart-define=CAMPUSCORE_API_URL=https://api.example \
///   --dart-define=CAMPUSCORE_ACCESS_TOKEN=...`
/// Without a URL the console stays on its neutral bootstrap screen.
const _apiUrl = String.fromEnvironment('CAMPUSCORE_API_URL');
const _accessToken = String.fromEnvironment('CAMPUSCORE_ACCESS_TOKEN');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final api = _apiUrl.isEmpty
      ? null
      : ConsoleApi(
          baseUrl: Uri.parse(_apiUrl),
          bearerToken: _accessToken.isEmpty ? null : _accessToken,
        );
  runZonedGuarded(
    () => runApp(CampusCoreConsoleApp(api: api)),
    (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
    },
  );
}
