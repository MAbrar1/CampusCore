import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/parent/parent_http_source.dart';
import 'package:campuscore_app/features/parent/parent_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the HTTP parent source sends the session token and parses home data', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? seenSession;
    String? seenQuranSession;
    String? seenQuranGuardian;
    Map<String, Object?>? seenActivateBody;
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'POST' && request.uri.path == '/v1/parent/activate') {
        final body = await utf8.decoder.bind(request).join();
        seenActivateBody = Map<String, Object?>.from(jsonDecode(body) as Map);
        request.response.write(jsonEncode(<String, Object?>{
          'token': 'server-token-1',
          'guardianId': 'g1',
          'guardianName': 'Mr. Raza',
          'children': <Object?>[
            <String, Object?>{
              'id': 'c1',
              'legalName': 'Hassan Raza',
              'callName': 'Hassan',
              'classLabel': '7',
              'sectionLabel': 'B',
              'admissionNumber': 'GR-2042',
            },
          ],
        }));
      } else if (request.method == 'GET' && request.uri.path == '/v1/parent/home') {
        seenSession = request.headers.value('x-parent-session');
        request.response.write(jsonEncode(<String, Object?>{
          'guardianId': request.uri.queryParameters['guardianId'],
          'childId': request.uri.queryParameters['childId'],
          'feeItems': <Object?>[
            <String, Object?>{
              'id': 'fee-c1',
              'title': 'Outstanding fees',
              'childId': 'c1',
              'amountMinor': 1200000,
              'currency': 'PKR',
              'dueOn': '2026-12-15',
              'paymentId': 'PAY-GR-2042-PKR',
            },
          ],
          'attendance': <String, Object?>{
            'percent': 91,
            'presentDays': 10,
            'absentDays': 1,
            'lateDays': 0,
          },
          'notice': <String, Object?>{'title': 'Notice', 'body': 'Winter break.'},
          'estimatedBytes': 8704,
        }));
      } else if (request.method == 'GET' && request.uri.path == '/v1/quran/parent/c1') {
        seenQuranSession = request.headers.value('x-parent-session');
        seenQuranGuardian = request.uri.queryParameters['guardianId'];
        request.response.write(jsonEncode(<String, Object?>{
          'studentId': 'c1',
          'visibility': 'summary',
          'visible': true,
          'track': 'hifz',
          'progressPercent': 60,
          'streakDays': 3,
          'sabaqCount': 2,
          'sabqiCount': 1,
          'manzilCount': 0,
          'revisionDebt': 1,
          'remark': 'Keep the madd',
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(jsonEncode(<String, Object?>{
          'code': 'not_found',
          'detail': 'No such route.',
        }));
      }
      await request.response.close();
    });

    final source = HttpParentDataSource(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    final repository = ParentRepository(source: source);
    final session = await repository.activate(
      schoolCode: 'SCH-1',
      activationCode: 'ACT-123456',
      pin: '1234',
    );
    expect(session.sessionToken, 'server-token-1');
    expect(seenActivateBody, <String, Object?>{
      'schoolCode': 'SCH-1',
      'activationCode': 'ACT-123456',
      'pin': '1234',
    });

    final result = await repository.loadHome(session: session, childId: 'c1');
    expect(result.fromCache, isFalse);
    expect(seenSession, 'server-token-1');
    expect(result.home.feeItems.single.amountMinor, 1200000);
    expect(result.home.attendance.percent, 91);
    expect(result.home.notice?.body, 'Winter break.');

    final quran = await repository.loadQuranSummary(session: session, childId: 'c1');
    expect(seenQuranSession, 'server-token-1');
    expect(seenQuranGuardian, 'g1');
    expect(quran.visible, isTrue);
    expect(quran.track, 'hifz');
    expect(quran.remark, 'Keep the madd');
  });
}
