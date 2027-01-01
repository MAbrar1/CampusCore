import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_app/platform/unsupported_feature_notice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OsVersion', () {
    test('parses numeric versions with one, two or three parts', () {
      final full = OsVersion.tryParse('10.0.19045');
      expect(full, const OsVersion(10, 0, 19045));
      expect(full!.major, 10);
      expect(full.minor, 0);
      expect(full.patch, 19045);

      expect(OsVersion.tryParse('15.0'), const OsVersion(15, 0, 0));
      expect(OsVersion.tryParse('v12'), const OsVersion(12, 0, 0));
      expect(OsVersion.tryParse(' 7 '), const OsVersion(7, 0, 0));
    });

    test('rejects labels, negative numbers and extra parts', () {
      expect(OsVersion.tryParse(''), isNull);
      expect(OsVersion.tryParse('Windows 10'), isNull);
      expect(OsVersion.tryParse('10.x'), isNull);
      expect(OsVersion.tryParse('-1.0'), isNull);
      expect(OsVersion.tryParse('10.0.0.1'), isNull);
    });

    test('compares versions by major, minor then patch', () {
      expect(const OsVersion(10, 0).compareTo(const OsVersion(10, 0)), 0);
      expect(const OsVersion(10, 0).compareTo(const OsVersion(10, 0, 1)), -1);
      expect(const OsVersion(10, 1).compareTo(const OsVersion(10, 0, 99)), 1);
      expect(const OsVersion(9, 9).isBelow(const OsVersion(10, 0)), isTrue);
      expect(
        const OsVersion(10, 0, 19045).isBelow(const OsVersion(10, 0)),
        isFalse,
      );
      expect(const OsVersion(10, 0, 1), isNot(const OsVersion(10, 0, 2)));
    });
  });

  group('OsSupportPolicy', () {
    const policy = OsSupportPolicy();

    test('uses the documented OS floors', () {
      expect(
        OsSupportPolicy.minimumVersions[SupportedOs.windows],
        const OsVersion(10, 0),
      );
      expect(
        OsSupportPolicy.minimumVersions[SupportedOs.macOS],
        const OsVersion(12, 0),
      );
      expect(
        OsSupportPolicy.minimumVersions[SupportedOs.android],
        const OsVersion(7, 0),
      );
      expect(
        OsSupportPolicy.minimumVersions[SupportedOs.iOS],
        const OsVersion(15, 0),
      );
    });

    test('allows every non-hardware feature on each supported floor', () {
      final devices = <DeviceOs>[
        const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(10, 0, 19045),
        ),
        const DeviceOs(os: SupportedOs.macOS, version: OsVersion(12, 0)),
        const DeviceOs(os: SupportedOs.android, version: OsVersion(7, 0)),
        const DeviceOs(os: SupportedOs.iOS, version: OsVersion(15, 0)),
      ];
      const features = <PlatformFeature>[
        PlatformFeature.about,
        PlatformFeature.settingsProfile,
        PlatformFeature.crashReporting,
        PlatformFeature.deepLinks,
        PlatformFeature.notificationPreferences,
      ];
      for (final device in devices) {
        for (final feature in features) {
          expect(
            policy.check(device, feature),
            isNull,
            reason: '${device.os} ${feature.name}',
          );
        }
      }
    });

    test('marks an older OS as too old on every platform', () {
      final devices = <DeviceOs>[
        const DeviceOs(os: SupportedOs.windows, version: OsVersion(6, 3)),
        const DeviceOs(os: SupportedOs.macOS, version: OsVersion(11, 7)),
        const DeviceOs(os: SupportedOs.android, version: OsVersion(6, 0)),
        const DeviceOs(os: SupportedOs.iOS, version: OsVersion(14, 8)),
      ];
      for (final device in devices) {
        expect(
          policy.check(device, PlatformFeature.about),
          FeatureLimit.operatingSystemTooOld,
          reason: '${device.os}',
        );
      }
    });

    test(
      'rejects unknown platforms and 32-bit devices before version checks',
      () {
        const unknown = DeviceOs(version: OsVersion(99, 0));
        expect(
          policy.check(unknown, PlatformFeature.about),
          FeatureLimit.unsupportedOperatingSystem,
        );

        const windows32 = DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(10, 0),
          is64Bit: false,
        );
        expect(
          policy.check(windows32, PlatformFeature.about),
          FeatureLimit.unsupportedArchitecture,
        );

        const oldWindows32 = DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(6, 3),
          is64Bit: false,
        );
        expect(
          policy.check(oldWindows32, PlatformFeature.about),
          FeatureLimit.unsupportedArchitecture,
        );
      },
    );

    test('biometric lock needs supported OS and biometric hardware', () {
      const supportedNoHardware = DeviceOs(
        os: SupportedOs.android,
        version: OsVersion(7, 0),
        hasBiometricHardware: false,
      );
      expect(
        policy.check(supportedNoHardware, PlatformFeature.biometricAppLock),
        FeatureLimit.hardwareMissing,
      );

      const unknownHardware = DeviceOs(
        os: SupportedOs.android,
        version: OsVersion(7, 0),
      );
      expect(
        policy.check(unknownHardware, PlatformFeature.biometricAppLock),
        isNull,
      );

      const supportedWithHardware = DeviceOs(
        os: SupportedOs.android,
        version: OsVersion(7, 0),
        hasBiometricHardware: true,
      );
      expect(
        policy.check(supportedWithHardware, PlatformFeature.biometricAppLock),
        isNull,
      );

      const oldWithHardware = DeviceOs(
        os: SupportedOs.iOS,
        version: OsVersion(14, 8),
        hasBiometricHardware: true,
      );
      expect(
        policy.check(oldWithHardware, PlatformFeature.biometricAppLock),
        FeatureLimit.operatingSystemTooOld,
      );
    });
  });

  group('UnsupportedFeatureNotice', () {
    Future<void> pumpNotice(
      WidgetTester tester, {
      VoidCallback? onAlternative,
      String title = 'Biometric unlock is not available',
      String message = 'This device has no supported biometric sensor.',
      String alternative = 'Use your PIN instead',
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnsupportedFeatureNotice(
              title: title,
              message: message,
              alternativeLabel: alternative,
              onAlternative: onAlternative,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'shows the title, message and plain-text alternative without a callback',
      (tester) async {
        await pumpNotice(tester);
        expect(
          find.byKey(const Key('unsupported_feature_notice')),
          findsOneWidget,
        );
        expect(find.text('Biometric unlock is not available'), findsOneWidget);
        expect(
          find.text('This device has no supported biometric sensor.'),
          findsOneWidget,
        );
        expect(find.text('Use your PIN instead'), findsOneWidget);
        expect(find.byType(FilledButton), findsNothing);
      },
    );

    testWidgets(
      'alternative button calls the callback and meets the touch target',
      (tester) async {
        var taps = 0;
        await pumpNotice(tester, onAlternative: () => taps++);
        final button = find.byKey(const Key('unsupported_feature_alternative'));
        expect(find.byType(FilledButton), findsOneWidget);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(taps, 1);
      },
    );

    test('every feature and limit has a clear title, message and alternative', () {
      for (final feature in PlatformFeature.values) {
        expect(platformFeatureTitle(feature).trim(), isNotEmpty);
        expect(platformFeatureAlternative(feature).trim(), isNotEmpty);
        for (final limit in FeatureLimit.values) {
          final message = platformFeatureUnavailableMessage(feature, limit);
          expect(message.trim(), isNotEmpty);
          expect(message, contains(featureLimitMessage(limit)));
        }
      }
      expect(platformFeatureLimit(null, PlatformFeature.about), isNull);
    });

    test('the capability matrix covers every feature in CI', () {
      const policy = OsSupportPolicy();
      const features = PlatformFeature.values;
      final supported = <DeviceOs>[
        for (final os in SupportedOs.values)
          DeviceOs(
            os: os,
            version: OsSupportPolicy.minimumVersions[os]!,
            hasBiometricHardware: true,
          ),
      ];
      for (final device in supported) {
        for (final feature in features) {
          expect(
            policy.check(device, feature),
            isNull,
            reason: '${device.os} ${feature.name}',
          );
        }
      }

      final old = <DeviceOs>[
        const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(6, 3),
          hasBiometricHardware: true,
        ),
        const DeviceOs(
          os: SupportedOs.macOS,
          version: OsVersion(11, 7),
          hasBiometricHardware: true,
        ),
        const DeviceOs(
          os: SupportedOs.android,
          version: OsVersion(6, 0),
          hasBiometricHardware: true,
        ),
        const DeviceOs(
          os: SupportedOs.iOS,
          version: OsVersion(14, 8),
          hasBiometricHardware: true,
        ),
      ];
      for (final device in old) {
        for (final feature in features) {
          expect(
            policy.check(device, feature),
            FeatureLimit.operatingSystemTooOld,
            reason: '${device.os} ${feature.name}',
          );
        }
      }

      final thirtyTwoBit = <DeviceOs>[
        for (final os in SupportedOs.values)
          DeviceOs(
            os: os,
            version: OsSupportPolicy.minimumVersions[os]!,
            is64Bit: false,
            hasBiometricHardware: true,
          ),
      ];
      for (final device in thirtyTwoBit) {
        for (final feature in features) {
          expect(
            policy.check(device, feature),
            FeatureLimit.unsupportedArchitecture,
            reason: '${device.os} ${feature.name}',
          );
        }
      }

      for (final feature in features) {
        expect(
          policy.check(const DeviceOs(), feature),
          FeatureLimit.unsupportedOperatingSystem,
          reason: feature.name,
        );
      }

      for (final os in SupportedOs.values) {
        final noHardware = DeviceOs(
          os: os,
          version: OsSupportPolicy.minimumVersions[os]!,
          hasBiometricHardware: false,
        );
        for (final feature in features) {
          expect(
            policy.check(noHardware, feature),
            feature == PlatformFeature.biometricAppLock
                ? FeatureLimit.hardwareMissing
                : isNull,
            reason: '${os.name} ${feature.name}',
          );
        }
      }

      const oldNoHardware = DeviceOs(
        os: SupportedOs.windows,
        version: OsVersion(6, 3),
        hasBiometricHardware: false,
      );
      for (final feature in features) {
        expect(
          policy.check(oldNoHardware, feature),
          FeatureLimit.operatingSystemTooOld,
          reason: 'old OS wins over missing hardware: ${feature.name}',
        );
      }
    });

    testWidgets('does not overflow on a narrow screen', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pumpNotice(
        tester,
        title: 'Deep links are not available on this operating system',
        message: 'This version of the operating system cannot open CampusCore links. You can still open the receipt from the fees screen.',
        alternative: 'Open the fees screen and search for the receipt',
        onAlternative: () {},
      );
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('unsupported_feature_notice')),
        findsOneWidget,
      );
    });
  });
}
