import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/branding/branding_contrast.dart';
import 'package:campuscore_app/features/branding/branding_models.dart';
import 'package:campuscore_app/features/branding/branding_repository.dart';
import 'package:campuscore_app/features/branding/branding_screen.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBrandingRepository implements BrandingRepository {
  final List<BrandVersion> versions = <BrandVersion>[];
  final List<BrandDraft> publishCalls = <BrandDraft>[];
  int activeVersion = 0;

  @override
  Future<BrandVersion?> activeBrand() async {
    if (activeVersion == 0) return null;
    return versions.firstWhere((version) => version.version == activeVersion);
  }

  @override
  Future<List<BrandVersion>> listVersions() async {
    return <BrandVersion>[
      for (final version in versions)
        BrandVersion(
          version: version.version,
          tenantId: version.tenantId,
          nameLatin: version.nameLatin,
          nameUrdu: version.nameUrdu,
          logoUrl: version.logoUrl,
          primaryColor: version.primaryColor,
          receiptFooter: version.receiptFooter,
          idFooter: version.idFooter,
          active: version.version == activeVersion,
        ),
    ];
  }

  @override
  Future<BrandVersion> publish(
    BrandDraft draft, {
    required String actor,
  }) async {
    publishCalls.add(draft);
    final report = evaluateBrandContrast(draft.primaryColor);
    if (!report.passed) {
      throw BrandingRepositoryException(
        'brand_contrast_failed',
        report.noteFor(normalizeHexColor(draft.primaryColor)),
        contrast: report,
      );
    }
    final next = versions.length + 1;
    final published = BrandVersion(
      version: next,
      tenantId: 'tenant-1',
      nameLatin: draft.nameLatin,
      nameUrdu: draft.nameUrdu,
      logoUrl: draft.logoUrl,
      primaryColor: normalizeHexColor(draft.primaryColor),
      receiptFooter: draft.receiptFooter,
      idFooter: draft.idFooter,
      publishedAt: DateTime.utc(2026, 12, 16, 8),
      publishedBy: actor,
      active: true,
    );
    versions.add(published);
    activeVersion = next;
    return published;
  }

  @override
  Future<BrandVersion> rollback(int version) async {
    activeVersion = version;
    return versions.firstWhere((item) => item.version == version);
  }
}

Future<void> _pumpScreen(
  WidgetTester tester,
  _FakeBrandingRepository repository,
) async {
  tester.view.physicalSize = const Size(1400, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: CampusCoreTheme.light(),
      home: Scaffold(
        body: BrandingScreen(repository: repository, actorId: 'admin-1'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _fillIdentity(
  WidgetTester tester, {
  String name = 'Al Noor Public School',
  String urdu = 'النور پبلک سکول',
  String color = '#0B6B58',
}) async {
  await tester.enterText(find.byKey(const Key('brand-name-latin')), name);
  await tester.enterText(find.byKey(const Key('brand-name-urdu')), urdu);
  await tester.enterText(
    find.byKey(const Key('brand-logo')),
    'tenant/logo.png',
  );
  await tester.enterText(find.byKey(const Key('brand-primary-color')), color);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'studio shows contrast ratio, publishes and rolls back versions',
    (tester) async {
      final platformPrimary = CampusCoreTheme.light().colorScheme.primary;
      final repository = _FakeBrandingRepository();
      await _pumpScreen(tester, repository);
      expect(find.byKey(const Key('brand-versions-empty')), findsOneWidget);

      await _fillIdentity(tester);
      final note = tester
          .widget<Text>(find.byKey(const Key('brand-contrast-note')))
          .data!;
      expect(note, contains('Contrast checked:'));
      expect(note, contains('passes AA.'));
      expect(
        tester
            .widget<Text>(find.byKey(const Key('brand-preview-school-name')))
            .data,
        'Al Noor Public School',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('brand-preview-school-name-urdu')),
            )
            .data,
        'النور پبلک سکول',
      );

      await tester.enterText(
        find.byKey(const Key('brand-receipt-footer')),
        'Fee receipt footer',
      );
      await tester.tap(find.byKey(const Key('brand-publish')));
      await tester.pumpAndSettle();

      expect(repository.publishCalls, hasLength(1));
      expect(repository.publishCalls.single.nameLatin, 'Al Noor Public School');
      expect(repository.publishCalls.single.nameUrdu, 'النور پبلک سکول');
      expect(repository.publishCalls.single.primaryColor, '#0B6B58');
      expect(repository.activeVersion, 1);
      expect(
        tester.widget<Text>(find.byKey(const Key('brand-notice'))).data,
        'Published version 1.',
      );
      expect(find.byKey(const Key('brand-version-1')), findsOneWidget);
      expect(find.byKey(const Key('brand-active-version')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('brand-preview-receipt-footer')))
            .data,
        'Fee receipt footer',
      );

      // Publishing a brand version never changes the platform chrome theme.
      final context = tester.element(find.byKey(const Key('brand-publish')));
      expect(Theme.of(context).colorScheme.primary, platformPrimary);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('brand-platform-chrome-note')))
            .data,
        'Platform navigation and console chrome stay CampusCore.',
      );

      await _fillIdentity(
        tester,
        name: 'Al Noor Academy',
        urdu: 'النور اکیڈمی',
        color: '#064E3B',
      );
      await tester.tap(find.byKey(const Key('brand-publish')));
      await tester.pumpAndSettle();
      expect(repository.activeVersion, 2);
      expect(find.byKey(const Key('brand-version-2')), findsOneWidget);
      expect(find.byKey(const Key('brand-rollback-1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('brand-rollback-1')));
      await tester.pumpAndSettle();
      expect(repository.activeVersion, 1);
      expect(
        tester.widget<Text>(find.byKey(const Key('brand-notice'))).data,
        'Rolled back to version 1.',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('brand-name-latin')))
            .controller
            ?.text,
        'Al Noor Public School',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('brand-primary-color')))
            .controller
            ?.text,
        '#0B6B58',
      );
    },
  );

  testWidgets('low-contrast colour is refused with the ratio shown', (
    tester,
  ) async {
    final repository = _FakeBrandingRepository();
    await _pumpScreen(tester, repository);
    await _fillIdentity(tester, color: '#F0CF7A');

    final note = tester
        .widget<Text>(find.byKey(const Key('brand-contrast-note')))
        .data!;
    expect(note, contains('fails contrast'));
    expect(note, contains('#F0CF7A'));
    expect(note, contains('1.'));
    expect(note, contains(':1'));

    await tester.tap(find.byKey(const Key('brand-publish')));
    await tester.pumpAndSettle();
    final error = tester
        .widget<Text>(find.byKey(const Key('brand-error')))
        .data!;
    expect(error, contains('#F0CF7A'));
    expect(error, contains(':1'));
    expect(error, contains('below 4.5:1'));
    expect(repository.publishCalls, isEmpty);
    expect(repository.activeVersion, 0);

    // The preview keeps the platform guardrail while the draft is invalid.
    final context = tester.element(find.byKey(const Key('brand-live-preview')));
    final previewContainer = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(const Key('brand-live-preview')),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(previewContainer.color, CampusCoreTheme.light().colorScheme.primary);
    expect(
      Theme.of(context).colorScheme.primary,
      CampusCoreTheme.light().colorScheme.primary,
    );
  });

  testWidgets('required identity fields are validated before publish', (
    tester,
  ) async {
    final repository = _FakeBrandingRepository();
    await _pumpScreen(tester, repository);
    await tester.tap(find.byKey(const Key('brand-publish')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('brand-error'))).data,
      'Latin school name is required.',
    );
    expect(repository.publishCalls, isEmpty);
  });

  test(
    'HTTP repository uses brand routes and returns the contrast report',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final uris = <Uri>[];
      final bodies = <Map<String, Object?>>[];
      String? auth;
      var status = 200;
      var reply = <String, Object?>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        uris.add(request.uri);
        auth = request.headers.value(HttpHeaders.authorizationHeader);
        final text = await utf8.decoder.bind(request).join();
        if (text.trim().isNotEmpty) {
          bodies.add(Map<String, Object?>.from(jsonDecode(text) as Map));
        }
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(reply));
        await request.response.close();
      });
      final repository = HttpBrandingRepository(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        token: () => 'token-1',
      );

      reply = <String, Object?>{
        'version': 1,
        'tenantId': 'tenant-1',
        'nameLatin': 'Al Noor',
        'nameUrdu': 'النور',
        'logoUrl': 'tenant/logo.png',
        'primaryColor': '#0B6B58',
        'active': true,
      };
      final active = await repository.activeBrand();
      expect(auth, 'Bearer token-1');
      expect(uris.last.path, '/v1/brand/active');
      expect(active!.version, 1);

      reply = <String, Object?>{
        'versions': <Object?>[reply],
      };
      final versions = await repository.listVersions();
      expect(uris.last.path, '/v1/brand/versions');
      expect(versions.single.active, isTrue);

      reply = <String, Object?>{
        'version': 2,
        'tenantId': 'tenant-1',
        'nameLatin': 'Al Noor Academy',
        'nameUrdu': 'النور',
        'logoUrl': 'tenant/logo.png',
        'primaryColor': '#064E3B',
        'active': true,
      };
      final published = await repository.publish(
        const BrandDraft(
          nameLatin: 'Al Noor Academy',
          nameUrdu: 'النور',
          logoUrl: 'tenant/logo.png',
          primaryColor: '#064E3B',
        ),
        actor: 'admin-1',
      );
      expect(uris.last.path, '/v1/brand/versions');
      expect(bodies.last['nameLatin'], 'Al Noor Academy');
      expect(bodies.last['primaryColor'], '#064E3B');
      expect(published.version, 2);

      reply = <String, Object?>{
        'version': 1,
        'tenantId': 'tenant-1',
        'nameLatin': 'Al Noor',
        'nameUrdu': 'النور',
        'logoUrl': 'tenant/logo.png',
        'primaryColor': '#0B6B58',
        'active': true,
      };
      final rolled = await repository.rollback(1);
      expect(uris.last.path, '/v1/brand/rollback');
      expect(bodies.last['version'], 1);
      expect(rolled.version, 1);

      status = 422;
      reply = <String, Object?>{
        'code': 'brand_contrast_failed',
        'detail': 'Brand colour #F0CF7A fails contrast: brand text on surface ratio 1.64:1 is below 4.5:1 (#F0CF7A on #FFFFFF).',
        'contrast': <String, Object?>{
          'passed': false,
          'checks': <Object?>[
            <String, Object?>{
              'name': 'Brand text on surface',
              'foreground': '#F0CF7A',
              'background': '#FFFFFF',
              'ratio': 1.64,
              'required': 4.5,
              'passed': false,
            },
          ],
        },
      };
      await expectLater(
        repository.publish(
          const BrandDraft(
            nameLatin: 'Al Noor',
            nameUrdu: 'النور',
            logoUrl: 'tenant/logo.png',
            primaryColor: '#F0CF7A',
          ),
          actor: 'admin-1',
        ),
        throwsA(
          isA<BrandingRepositoryException>()
              .having((error) => error.code, 'code', 'brand_contrast_failed')
              .having((error) => error.message, 'message', contains('1.64:1'))
              .having(
                (error) => error.contrast?.passed,
                'contrast passed',
                isFalse,
              ),
        ),
      );
    },
  );
}
