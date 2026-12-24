import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

void main() {
  group('canonicalJson', () {
    test('sorts keys so the hash does not depend on map order', () {
      final a = <String, Object?>{'b': 2, 'a': 1};
      final b = <String, Object?>{'a': 1, 'b': 2};
      expect(canonicalJson(a), '{"a":1,"b":2}');
      expect(canonicalJson(b), canonicalJson(a));
      expect(payloadHash(a), payloadHash(b));
    });

    test('encodes nested objects, lists and strings', () {
      expect(
        canonicalJson(<String, Object?>{
          'name': 'a "quoted" name',
          'rows': <Object?>[1, true, null, 'x'],
        }),
        '{"name":"a \\"quoted\\" name","rows":[1,true,null,"x"]}',
      );
    });

    test('prints a whole double as an integer', () {
      expect(canonicalJson(<String, Object?>{'m': 1000.0}), '{"m":1000}');
      expect(canonicalJson(<String, Object?>{'m': 1000}), '{"m":1000}');
    });

    test('refuses values JSON cannot carry', () {
      expect(() => canonicalJson(<String, Object?>{'when': DateTime(2026)}),
          throwsArgumentError);
      expect(() => canonicalJson(<Object?, Object?>{1: 'x'}), throwsArgumentError);
    });

    test('SHA-256 matches the published vectors', () {
      expect(
        sha256Hex(<int>[]),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        sha256Hex('abc'.codeUnits),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        sha256Hex('The quick brown fox jumps over the lazy dog'.codeUnits),
        'd7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592',
      );
    });
  });

  group('EntityRegistry', () {
    test('classifies every canonical type', () {
      expect(
        EntityRegistry.standard.policyFor('finance_ledger').syncClass,
        SyncClass.appendOnly,
      );
      expect(
        EntityRegistry.standard.policyFor('attendance_event').syncClass,
        SyncClass.appendOnly,
      );
      expect(EntityRegistry.standard.policyFor('identity').syncClass, SyncClass.review);
      expect(
        EntityRegistry.standard.policyFor('setting').requiresPublishApproval,
        isTrue,
      );
      expect(EntityRegistry.standard.entityTypes, hasLength(9));
    });

    test('fails closed on an unknown type', () {
      expect(
        () => EntityRegistry.standard.policyFor('report_card'),
        throwsA(isA<UnknownEntityException>()),
      );
    });
  });
}
