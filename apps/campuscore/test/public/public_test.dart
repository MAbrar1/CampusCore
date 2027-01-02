import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/public/public_models.dart';
import 'package:campuscore_app/features/public/public_repository.dart';
import 'package:campuscore_app/features/public/public_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _pageId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const String _feeId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const String _credId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const String _leadId = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';

class FakePublicSource implements PublicDataSource {
  bool offline = false;
  Object? failWith;
  PublicOverview overview = const PublicOverview(
    site: PublicSiteProfile(
      nameEn: 'Sample Public School',
      nameUr: 'نمونہ پبلک اسکول',
      taglineEn: 'Learn today',
      published: true,
      publishedAt: '2027-03-10T08:00:00Z',
      cacheTtlSeconds: 300,
    ),
    pages: <PublicPageVersion>[
      PublicPageVersion(
        id: _pageId, slug: 'admissions', titleEn: 'Admissions', titleUr: 'داخلے',
        bodyEn: 'How to apply', version: 1, status: 'published',
        updatedAt: '2027-03-10T08:00:00Z', updatedBy: 'principal-1',
      ),
    ],
    leads: <PublicAdmissionLead>[
      PublicAdmissionLead(
        id: _leadId, reference: 'WEB-1A2B3C4D', studentName: 'Sample Student',
        guardianName: 'Sample Guardian', guardianPhone: '0300-1234567',
        classApplied: 'Grade 5', stage: 'enquiry', submittedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    disclosures: <PublicFeeDisclosure>[
      PublicFeeDisclosure(
        id: _feeId, version: 2, effectiveFrom: '2027-04-01', currency: 'PKR',
        rows: <PublicFeeClassRow>[
          PublicFeeClassRow(
            className: 'Grade 5',
            items: <PublicFeeLine>[PublicFeeLine(head: 'Tuition', amountMinor: 2500000)],
            totalMinor: 2500000,
          ),
        ],
        approvalRef: 'FEE-CHANGE-42', status: 'published', publishedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    results: <PublicResultView>[
      PublicResultView(
        rollNumber: 'R-2041', studentName: 'Sample Student', classLabel: 'Grade 5',
        term: 'Term 1', percentageX100: 8750, grade: 'A', publishedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    credentials: <PublicCredential>[
      PublicCredential(
        id: _credId, credRef: 'STUDENT-2041', kind: 'student_card', status: 'active',
        issuedAt: '2027-03-10T08:00:00Z', issuedBy: 'principal-1', expiresAt: '2027-04-09T08:00:00Z',
      ),
    ],
    generatedAt: '2027-03-10T08:00:00Z',
    auditCount: 4,
  );

  final List<String> calls = <String>[];
  final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
  final List<String> verifyCalls = <String>[];
  int loadCalls = 0;
  bool verifyValid = true;

  Future<T> _guard<T>(T Function() result) async {
    if (offline) throw const PublicRepositoryException('offline', 'This device cannot reach the server.');
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<PublicOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<bool> verifyCredential(
    String tenantId,
    String branchId,
    String token,
  ) => _guard(() {
    verifyCalls.add('$tenantId/$branchId/$token');
    return verifyValid;
  });

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) => _guard(() {
        calls.add(kind);
        payloads.add(Map<String, Object?>.from(payload));
        switch (kind) {
          case 'site_publish':
            return <String, Object?>{
              'nameEn': payload['nameEn'], 'nameUr': payload['nameUr'],
              'taglineEn': payload['taglineEn'], 'taglineUr': payload['taglineUr'],
              'published': true, 'publishedAt': '2027-03-10T08:00:00Z', 'cacheTtlSeconds': 300,
            };
          case 'site_unpublish':
            return <String, Object?>{
              'nameEn': 'Sample Public School', 'nameUr': '', 'taglineEn': '', 'taglineUr': '',
              'published': false, 'unpublishedAt': '2027-03-10T08:00:00Z', 'cacheTtlSeconds': 300,
            };
          case 'page_create':
            return <String, Object?>{
              'id': _pageId, 'slug': payload['slug'], 'titleEn': payload['titleEn'],
              'titleUr': payload['titleUr'], 'bodyEn': payload['bodyEn'], 'bodyUr': payload['bodyUr'],
              'version': 2, 'status': 'draft', 'updatedAt': '2027-03-10T08:00:00Z', 'updatedBy': 'principal-1',
            };
          case 'fee_create':
            return <String, Object?>{
              'id': _feeId, 'version': 3, 'effectiveFrom': payload['effectiveFrom'],
              'currency': payload['currency'], 'rows': payload['rows'], 'approvalRef': payload['approvalRef'],
              'status': 'draft', 'createdAt': '2027-03-10T08:00:00Z', 'createdBy': 'principal-1',
            };
          case 'result_publish':
            return <String, Object?>{
              'rollNumber': payload['rollNumber'], 'studentName': payload['studentName'],
              'classLabel': payload['classLabel'], 'term': payload['term'], 'subjects': payload['subjects'],
              'percentageX100': 8750, 'grade': 'A', 'publishedAt': '2027-03-10T08:00:00Z',
            };
          case 'credential_issue':
            return <String, Object?>{
              'id': _credId, 'credRef': payload['credRef'], 'kind': payload['kind'], 'status': 'active',
              'issuedAt': '2027-03-10T08:00:00Z', 'issuedBy': 'principal-1',
              'expiresAt': '2027-04-09T08:00:00Z', 'verifyToken': 'vt-once-token',
            };
          default:
            return <String, Object?>{'id': 'new-id'};
        }
      });
}

Future<void> _pump(
  WidgetTester tester,
  PublicRepository repository, {
  bool write = true,
  bool urdu = false,
  String verifyTenant = '',
  String verifyBranch = '',
  String verifySerial = '',
  String verifyToken = '',
  Key? screenKey,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PublicScreen(
        key: screenKey ?? UniqueKey(),
        repository: repository,
        canWrite: write,
        forceUrdu: urdu,
        verifyTenant: verifyTenant,
        verifyBranch: verifyBranch,
        verifySerial: verifySerial,
        verifyToken: verifyToken,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, String key, String value) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, value);
  await tester.pump();
}

void main() {
  group('public repository', () {
    test('an offline open shows the saved snapshot and marks it as cached', () async {
      final source = FakePublicSource();
      final repo = PublicRepository(source: source);
      final online = await repo.loadOverview();
      expect(online.pages.length, 1);
      expect(repo.servedFromCache, false);

      source.offline = true;
      final cached = await repo.loadOverview();
      expect(cached.pages.length, 1);
      expect(repo.servedFromCache, true);

      source.offline = false;
      await repo.loadOverview();
      expect(repo.servedFromCache, false);
    });

    test('an offline publish is refused and never queued or cached', () async {
      final source = FakePublicSource()..offline = true;
      final repo = PublicRepository(source: source);
      await expectLater(
        repo.publishSite(operationId: 'op-1', nameEn: 'Sample Public School', nameUr: '', taglineEn: '', taglineUr: ''),
        throwsA(isA<PublicRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      expect(source.calls, isEmpty);
      expect(repo.servedFromCache, false);
    });

    test('certificate verification skips blank input and uses the public route', () async {
      final source = FakePublicSource();
      final repo = PublicRepository(source: source);
      expect(
        await repo.verifyCredential(tenantId: ' ', branchId: 'b', token: 't'),
        isFalse,
      );
      expect(source.verifyCalls, isEmpty);
      expect(
        await repo.verifyCredential(tenantId: 't', branchId: 'b', token: 'tok'),
        isTrue,
      );
      expect(source.verifyCalls.single, 't/b/tok');
      source.verifyValid = false;
      expect(
        await repo.verifyCredential(tenantId: 't', branchId: 'b', token: 'bad'),
        isFalse,
      );
    });

    test('HTTP certificate verification calls the anonymous scoped route', () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final paths = <String>[];
      final authHeaders = <String?>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        paths.add(request.uri.path);
        authHeaders.add(
          request.headers.value(HttpHeaders.authorizationHeader),
        );
        final valid =
            request.uri.path == '/v1/website/tenant-a/branch-a/verify/tok-1';
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(<String, Object?>{
            'valid': valid,
            'status': valid ? 'valid' : 'invalid',
          }),
        );
        await request.response.close();
      });
      final source = HttpPublicDataSource(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        branchId: 'branch-a',
        token: () => 'device-secret-token',
      );

      expect(
        await source.verifyCredential('tenant-a', 'branch-a', 'tok-1'),
        isTrue,
      );
      expect(
        await source.verifyCredential('tenant-b', 'branch-b', 'tok-1'),
        isFalse,
      );
      expect(paths, <String>[
        '/v1/website/tenant-a/branch-a/verify/tok-1',
        '/v1/website/tenant-b/branch-b/verify/tok-1',
      ]);
      expect(authHeaders, everyElement(isNull));
    });

    test('rule conflicts are classified for review', () async {
      final source = FakePublicSource()
        ..failWith = const PublicRepositoryException('approval_required', 'Approved fee reference required.');
      final repo = PublicRepository(source: source);
      await expectLater(
        repo.publishFeeDisclosure(operationId: 'op-2', disclosureId: _feeId),
        throwsA(isA<PublicRepositoryException>().having((e) => e.isRuleConflict, 'conflict', true)),
      );
    });
  });

  group('public screen', () {
    testWidgets('certificate link shows only a minimal valid or invalid status', (tester) async {
      final source = FakePublicSource();
      await _pump(
        tester,
        PublicRepository(source: source),
        verifyTenant: 't',
        verifyBranch: 'b',
        verifySerial: 'CERT-1',
        verifyToken: 'tok-valid',
      );
      expect(find.byKey(const Key('public-verification-result')), findsOneWidget);
      expect(find.byKey(const Key('public-verification-valid')), findsOneWidget);
      expect(find.textContaining('CERT-1'), findsOneWidget);
      expect(source.verifyCalls.single, 't/b/tok-valid');

      source.verifyValid = false;
      await _pump(
        tester,
        PublicRepository(source: source),
        verifyTenant: 't',
        verifyBranch: 'b',
        verifySerial: 'CERT-2',
        verifyToken: 'tok-invalid',
      );
      expect(find.byKey(const Key('public-verification-invalid')), findsOneWidget);
      expect(find.byKey(const Key('public-verification-valid')), findsNothing);
    });

    testWidgets('changed certificate link re-verifies on the same screen', (tester) async {
      final source = FakePublicSource();
      await _pump(
        tester,
        PublicRepository(source: source),
        screenKey: const ValueKey('public-link'),
        verifyTenant: 't',
        verifyBranch: 'b',
        verifySerial: 'CERT-1',
        verifyToken: 'tok-valid',
      );
      expect(find.byKey(const Key('public-verification-valid')), findsOneWidget);
      expect(source.verifyCalls, <String>['t/b/tok-valid']);

      source.verifyValid = false;
      await _pump(
        tester,
        PublicRepository(source: source),
        screenKey: const ValueKey('public-link'),
        verifyTenant: 't',
        verifyBranch: 'b',
        verifySerial: 'CERT-2',
        verifyToken: 'tok-invalid',
      );
      expect(source.verifyCalls, <String>['t/b/tok-valid', 't/b/tok-invalid']);
      expect(find.byKey(const Key('public-verification-invalid')), findsOneWidget);
      expect(find.byKey(const Key('public-verification-valid')), findsNothing);
    });

    testWidgets('certificate verification offline shows retry and recovers', (tester) async {
      final source = FakePublicSource()..offline = true;
      await _pump(
        tester,
        PublicRepository(source: source),
        verifyTenant: 't',
        verifyBranch: 'b',
        verifySerial: 'CERT-3',
        verifyToken: 'tok-retry',
      );
      expect(find.byKey(const Key('public-verification-error')), findsOneWidget);
      source.offline = false;
      await _tap(tester, 'public-verification-retry');
      expect(find.byKey(const Key('public-verification-valid')), findsOneWidget);
    });

    testWidgets('English full view shows the site, pages, leads, fees, results and credentials', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source));
      expect(find.byKey(const Key('public-title')), findsOneWidget);
      expect(find.text('Public site'), findsOneWidget);
      expect(find.text('Pages'), findsOneWidget);
      expect(find.text('Online admission leads'), findsOneWidget);
      expect(find.text('Public fee disclosure'), findsOneWidget);
      expect(find.text('Result lookup'), findsOneWidget);
      expect(find.text('QR verification credentials'), findsOneWidget);
      expect(find.byKey(const Key('public-site-status')), findsOneWidget);
      expect(find.textContaining('WEB-1A2B3C4D'), findsOneWidget);
      expect(find.textContaining('R-2041'), findsOneWidget);
      expect(find.textContaining('STUDENT-2041'), findsOneWidget);
      expect(find.byKey(const Key('public-read-only')), findsNothing);
      expect(find.byKey(const Key('public-site-publish')), findsOneWidget);
      expect(find.byKey(const Key('public-page-save')), findsOneWidget);
      expect(find.byKey(const Key('public-fee-save')), findsOneWidget);
      expect(find.byKey(const Key('public-result-save')), findsOneWidget);
      expect(find.byKey(const Key('public-credential-save')), findsOneWidget);
    });

    testWidgets('Urdu view shows right-to-left label and Urdu sections', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source), urdu: true);
      expect(find.text('عوامی ویب سائٹ'), findsWidgets);
      expect(find.text('Public site'), findsNothing);
      expect(find.text('صفحات'), findsOneWidget);
      expect(find.text('آن لائن داخلے کی درخواستیں'), findsOneWidget);
      expect(find.text('نتیجہ تلاش'), findsOneWidget);
    });

    testWidgets('read-only role sees data, no forms and a read-only banner', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source), write: false);
      expect(find.byKey(const Key('public-read-only')), findsOneWidget);
      expect(find.byKey(const Key('public-site-publish')), findsNothing);
      expect(find.byKey(const Key('public-page-save')), findsNothing);
      expect(find.byKey(const Key('public-fee-save')), findsNothing);
      expect(find.byKey(const Key('public-result-save')), findsNothing);
      expect(find.byKey(const Key('public-credential-save')), findsNothing);
      expect(find.byKey(const Key('public-site-status')), findsOneWidget);
    });

    testWidgets('publishing the site sends the profile fields', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source));
      await _fill(tester, 'public-s-name-en', 'Sample Public School');
      await _fill(tester, 'public-s-name-ur', 'نمونہ پبلک اسکول');
      await _fill(tester, 'public-s-tagline-en', 'Learn today');
      await _tap(tester, 'public-site-publish');
      expect(source.calls, contains('site_publish'));
      expect(source.payloads.last['nameEn'], 'Sample Public School');
      expect(source.payloads.last['taglineEn'], 'Learn today');
      expect(find.text('Public site published.'), findsOneWidget);
    });

    testWidgets('page, fee, result and credential commands send the expected kinds', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source));

      await _fill(tester, 'public-p-slug', 'admissions');
      await _fill(tester, 'public-p-title-en', 'Admissions');
      await _fill(tester, 'public-p-title-ur', 'داخلے');
      await _fill(tester, 'public-p-body-en', 'How to apply');
      await _fill(tester, 'public-p-body-ur', 'درخواست کا طریقہ');
      await _tap(tester, 'public-page-save');
      expect(source.calls.contains('page_create'), true);
      expect(source.payloads.last['slug'], 'admissions');

      await _fill(tester, 'public-p-id', _pageId);
      await _tap(tester, 'public-page-publish');
      expect(source.calls.contains('page_publish'), true);
      await _fill(tester, 'public-p-reason', 'Term break');
      await _tap(tester, 'public-page-unpublish');
      expect(source.calls.contains('page_unpublish'), true);
      expect(source.payloads.last['reason'], 'Term break');

      await _fill(tester, 'public-f-approval', 'FEE-CHANGE-42');
      await _fill(tester, 'public-f-rows', 'Grade 5|Tuition=2500000;Books=150000');
      await _tap(tester, 'public-fee-save');
      expect(source.calls.contains('fee_create'), true);
      final rows = source.payloads.last['rows'] as List<Object?>;
      final firstRow = rows.single as Map<String, Object?>;
      expect(firstRow['className'], 'Grade 5');
      expect(((firstRow['items'] as List<Object?>).first as Map<String, Object?>)['amountMinor'], 2500000);
      await _fill(tester, 'public-f-id', _feeId);
      await _tap(tester, 'public-fee-publish');
      expect(source.calls.contains('fee_publish'), true);

      await _fill(tester, 'public-rs-roll', 'R-2041');
      await _fill(tester, 'public-rs-dob', '2014-05-12');
      await _fill(tester, 'public-rs-name', 'Sample Student');
      await _fill(tester, 'public-rs-term', 'Term 1');
      await _fill(tester, 'public-rs-class', 'Grade 5');
      await _fill(tester, 'public-rs-subjects', 'Maths=8500/10000');
      await _tap(tester, 'public-result-save');
      expect(source.calls.contains('result_publish'), true);
      expect(source.payloads.last['dateOfBirth'], '2014-05-12');

      await _fill(tester, 'public-c-ref', 'STUDENT-2041');
      await _tap(tester, 'public-credential-save');
      expect(source.calls.contains('credential_issue'), true);
      expect(find.textContaining('vt-once-token'), findsOneWidget);

      await _fill(tester, 'public-c-id', _credId);
      await _fill(tester, 'public-c-reason', 'Lost card');
      await _tap(tester, 'public-credential-revoke');
      expect(source.calls.contains('credential_revoke'), true);
      expect(source.payloads.last['reason'], 'Lost card');
    });

    testWidgets('malformed fee rows show the error and send nothing', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source));
      await _fill(tester, 'public-f-rows', 'Grade 5 without a pipe');
      await _tap(tester, 'public-fee-save');
      expect(source.calls, isEmpty);
      expect(find.byKey(const Key('public-action-error')), findsOneWidget);
      expect(find.byKey(const Key('public-conflict')), findsOneWidget);
    });

    testWidgets('publishing while offline shows the offline error and sends nothing', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source));
      source.offline = true;
      await _fill(tester, 'public-s-name-en', 'Sample Public School');
      await _tap(tester, 'public-site-publish');
      expect(find.byKey(const Key('public-action-error')), findsOneWidget);
      expect(find.textContaining('Nothing was sent'), findsOneWidget);
      expect(source.calls, isEmpty);
    });

    testWidgets('a rule conflict shows the conflict banner and keeps the form for review', (tester) async {
      final source = FakePublicSource();
      await _pump(tester, PublicRepository(source: source));
      source.failWith = const PublicRepositoryException('approval_required', 'An approved fee-change reference is required before publishing.');
      await _fill(tester, 'public-f-rows', 'Grade 5|Tuition=2500000');
      await _fill(tester, 'public-f-id', _feeId);
      await _tap(tester, 'public-fee-publish');
      expect(find.byKey(const Key('public-conflict')), findsOneWidget);
      expect(find.byKey(const Key('public-action-error')), findsOneWidget);
      expect(find.textContaining('approved fee-change reference'), findsOneWidget);
      expect(find.text(_feeId), findsOneWidget);
    });

    testWidgets('an offline open with a saved snapshot shows the cached banner, not an error', (tester) async {
      final source = FakePublicSource();
      final repo = PublicRepository(source: source);
      await _pump(tester, repo);
      source.offline = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PublicScreen(key: UniqueKey(), repository: repo)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('public-cached')), findsOneWidget);
      expect(find.byKey(const Key('public-error')), findsNothing);
      expect(find.byKey(const Key('public-site-status')), findsOneWidget);
    });

    testWidgets('load failure with no saved snapshot shows the error and retry reloads', (tester) async {
      final source = FakePublicSource()..offline = true;
      await _pump(tester, PublicRepository(source: source));
      expect(find.byKey(const Key('public-error')), findsOneWidget);
      source.offline = false;
      await _tap(tester, 'public-retry');
      expect(find.byKey(const Key('public-error')), findsNothing);
      expect(find.byKey(const Key('public-title')), findsOneWidget);
      expect(source.loadCalls, 2);
    });
  });
}
