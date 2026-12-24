import 'dart:io';

/// Opens the platform dialer and WhatsApp without adding a plugin (A-02).
///
/// The URI launcher is injected so a test proves the exact `tel:` and
/// `https://wa.me/` links without opening an app.
class AdmissionsContactActions {
  AdmissionsContactActions({Future<void> Function(Uri uri)? launcher})
      : _launch = launcher ?? _launchSystem;

  final Future<void> Function(Uri uri) _launch;

  Uri callUri(String phone) => Uri(scheme: 'tel', path: phone.trim());

  Uri whatsAppUri(String phone, String message) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    return Uri.https('wa.me', '/$digits', message.trim().isEmpty ? null : {'text': message.trim()});
  }

  Future<void> call(String phone) => _launch(callUri(phone));

  Future<void> whatsApp(String phone, String message) =>
      _launch(whatsAppUri(phone, message));

  static Future<void> _launchSystem(Uri uri) async {
    final String executable;
    final List<String> arguments;
    switch (Platform.operatingSystem) {
      case 'windows':
        executable = 'cmd.exe';
        arguments = <String>['/c', 'start', '', uri.toString()];
      case 'macos':
        executable = 'open';
        arguments = <String>[uri.toString()];
      case 'linux':
        executable = 'xdg-open';
        arguments = <String>[uri.toString()];
      default:
        throw UnsupportedError('no URI launcher for ${Platform.operatingSystem}');
    }
    final result = await Process.run(executable, arguments);
    if (result.exitCode != 0) {
      throw StateError('launcher exited ${result.exitCode}');
    }
  }
}
