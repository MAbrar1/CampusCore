import 'package:campuscore_app/platform/deep_link.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:flutter_test/flutter_test.dart';

const DeviceOs _supported = DeviceOs(
  os: SupportedOs.windows,
  version: OsVersion(10, 0),
);

void main() {
  group('DeepLinkParser', () {
    test('opens a student record with an opaque identifier only', () {
      final result = DeepLinkParser.parse(
        'campuscore://students/stu-1001',
        deviceOs: _supported,
      );
      expect(result.isAvailable, isTrue);
      expect(result.target, DeepLinkTarget.student);
      expect(result.route, '/students/stu-1001');
      expect(result.parameters, <String, String>{'studentId': 'stu-1001'});
      expect(result.limit, isNull);
    });

    test('opens the fees screen for a receipt link', () {
      final result = DeepLinkParser.parse(
        'campuscore://receipts/rcpt-42',
        deviceOs: _supported,
      );
      expect(result.isAvailable, isTrue);
      expect(result.target, DeepLinkTarget.receipt);
      expect(result.route, '/fees?receipt=rcpt-42');
      expect(result.parameters['receiptId'], 'rcpt-42');
    });

    test('opens report-card verification with a one-time token', () {
      final result = DeepLinkParser.parse(
        'campuscore://academics/report-cards/verify/token-parity',
        deviceOs: _supported,
      );
      expect(result.isAvailable, isTrue);
      expect(result.target, DeepLinkTarget.reportCardVerification);
      expect(result.route, '/academics?verify=token-parity');
      expect(result.parameters['token'], 'token-parity');
    });

    test('opens certificate verification and encodes its query values', () {
      final result = DeepLinkParser.parse(
        'campuscore://verify/certificate/t/b/CERT-000002?token=tok-once-123',
        deviceOs: _supported,
      );
      expect(result.isAvailable, isTrue);
      expect(result.target, DeepLinkTarget.certificateVerification);
      expect(result.parameters['tenant'], 't');
      expect(result.parameters['branch'], 'b');
      expect(result.parameters['serial'], 'CERT-000002');
      expect(result.parameters['token'], 'tok-once-123');
      expect(result.route, contains('/public?'));
      expect(result.route, contains('serial=CERT-000002'));
      expect(result.route, contains('token=tok-once-123'));
    });

    test('refuses an unknown host with a safe message and no echo', () {
      final result = DeepLinkParser.parse(
        'campuscore://parents/Ahmed%20Khan?token=secret-token',
        deviceOs: _supported,
      );
      expect(result.isAvailable, isFalse);
      expect(result.requiresNotice, isTrue);
      expect(result.target, isNull);
      expect(result.message, contains('not valid or has expired'));
      expect(result.message, isNot(contains('Ahmed')));
      expect(result.message, isNot(contains('secret-token')));
      expect(result.title, isNotEmpty);
      expect(result.alternativeLabel, isNotEmpty);
    });

    test('refuses wrong schemes, user info, ports and fragments', () {
      for (final raw in <String>[
        'https://students/stu-1',
        'campuscore://user:pass@students/stu-1',
        'campuscore://students:80/stu-1',
        'campuscore://students/stu-1#fragment',
        'campuscore://',
        '',
      ]) {
        final result = DeepLinkParser.parse(raw, deviceOs: _supported);
        expect(result.isAvailable, isFalse, reason: raw);
        expect(result.message, contains('not valid or has expired'), reason: raw);
      }
    });

    test('refuses traversal, encoded separators and extra path parts', () {
      for (final raw in <String>[
        'campuscore://students/..',
        'campuscore://students/a%2Fb',
        'campuscore://students/a/b',
        'campuscore://students/stu-1?token=abc',
        'campuscore://receipts',
        'campuscore://academics/report-cards/verify',
        'campuscore://verify/certificate/t/b/CERT-1',
        'campuscore://verify/certificate/t/b/CERT-1?token=abc&extra=1',
        'campuscore://verify/certificate/t/b/CERT-1?token=a&token=b',
        'campuscore://verify/certificate/t/b/CERT-1?token=',
      ]) {
        final result = DeepLinkParser.parse(raw, deviceOs: _supported);
        expect(result.isAvailable, isFalse, reason: raw);
        expect(result.message, isNotEmpty, reason: raw);
      }
    });

    test('refuses a link over the length limit', () {
      final raw = 'campuscore://students/${'a' * DeepLinkParser.maxLength}';
      final result = DeepLinkParser.parse(raw, deviceOs: _supported);
      expect(result.isAvailable, isFalse);
      expect(result.message, contains('not valid or has expired'));
    });

    test('AP-11 gate refuses links on an old or unsupported OS', () {
      final old = DeepLinkParser.parse(
        'campuscore://students/stu-1001',
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(6, 3),
        ),
      );
      expect(old.isAvailable, isFalse);
      expect(old.limit, FeatureLimit.operatingSystemTooOld);
      expect(old.message, contains('This operating system version is too old'));
      expect(old.message, contains('Open the screen manually'));

      final unsupported = DeepLinkParser.parse(
        'campuscore://students/stu-1001',
        deviceOs: const DeviceOs(),
      );
      expect(unsupported.isAvailable, isFalse);
      expect(unsupported.limit, FeatureLimit.unsupportedOperatingSystem);

      final thirtyTwoBit = DeepLinkParser.parse(
        'campuscore://students/stu-1001',
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(10, 0),
          is64Bit: false,
        ),
      );
      expect(thirtyTwoBit.isAvailable, isFalse);
      expect(thirtyTwoBit.limit, FeatureLimit.unsupportedArchitecture);
    });

    test('without device facts the parser stays pure for callers', () {
      final result = DeepLinkParser.parse(
        'campuscore://students/stu-1001',
      );
      expect(result.isAvailable, isTrue);
      expect(result.route, '/students/stu-1001');
    });
  });
}
