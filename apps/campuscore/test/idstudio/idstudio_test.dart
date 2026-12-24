import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/idstudio/idstudio_models.dart';
import 'package:campuscore_app/features/idstudio/idstudio_preflight.dart';
import 'package:campuscore_app/features/idstudio/idstudio_screen.dart';
import 'package:campuscore_app/features/idstudio/idstudio_store.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, IdStudioScreen screen) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: CampusCoreTheme.light(),
    home: Scaffold(body: screen),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('template model, schema and preflight', () {
    test('starter templates validate against the schema and pass preflight', () {
      for (final subject in <String>['student', 'staff']) {
        for (final orientation in <String>['landscape', 'portrait']) {
          final template = starterIdStudioTemplate(
            subjectType: subject,
            orientation: orientation,
          );
          final result = preflightIdStudioTemplate(template);
          expect(result.schemaErrors, isEmpty, reason: '$subject $orientation');
          expect(result.errors, isEmpty, reason: '$subject $orientation');
          expect(result.valid, isTrue);
          expect(validateIdCardTemplateSchema(template.toJson()), isEmpty);
          if (orientation == 'landscape') {
            expect(result.pixelWidth, 1011);
            expect(result.pixelHeight, 638);
          } else {
            expect(result.pixelWidth, 638);
            expect(result.pixelHeight, 1011);
          }
        }
      }
    });

    test('engine starter JSON files pass the Dart schema and preflight', () {
      for (final name in <String>[
        'student-classic-landscape.json',
        'student-classic-portrait.json',
        'staff-classic-landscape.json',
      ]) {
        final raw = File('../../packages/id_card_engine/templates/$name').readAsStringSync();
        final json = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        expect(validateIdCardTemplateSchema(Map<String, Object?>.from(json)), isEmpty, reason: name);
        final template = IdStudioTemplate.fromJson(json);
        final result = preflightIdStudioTemplate(template);
        expect(result.errors, isEmpty, reason: name);
      }
    });

    test('schema rejects extra keys, bad constants and wrong QR profile', () {
      final template = starterIdStudioTemplate();
      final json = Map<String, Object?>.from(template.toJson());
      json['unexpected'] = true;
      json['qr'] = <String, Object?>{
        ...(json['qr'] as Map).cast<String, Object?>(),
        'credentialProfile': 'signed-plaintext-v1',
        'plaintextPii': true,
      };
      final errors = validateIdCardTemplateSchema(json);
      expect(errors.any((e) => e.contains('Unexpected top-level property')), isTrue);
      expect(errors.any((e) => e.contains('credentialProfile')), isTrue);
      expect(errors.any((e) => e.contains('plaintextPii')), isTrue);
    });

    test('preflight blocks unsafe fields, plaintext QR binding and 7 custom fields', () {
      final base = starterIdStudioTemplate();
      final unsafe = base.withField(
        base.fields.firstWhere((f) => f.key == 'full_name' && f.side == 'front').copyWith(xMm: 80),
      );
      expect(preflightIdStudioTemplate(unsafe).valid, isFalse);
      expect(
        preflightIdStudioTemplate(unsafe).errors.any((e) => e.contains('safe area')),
        isTrue,
      );

      final badQr = base.withField(
        base.fields.firstWhere((f) => f.isQr).copyWith(binding: 'subject.full_name'),
      );
      expect(preflightIdStudioTemplate(badQr).errors.any((e) => e.contains('opaque credential')), isTrue);

      var tooMany = base;
      for (var i = 0; i < 7; i++) {
        tooMany = tooMany.copyWith(fields: <IdStudioField>[
          ...tooMany.fields,
          IdStudioField(
            key: 'custom_f$i',
            side: 'back',
            xMm: 4,
            yMm: 40,
            widthMm: 5,
            heightMm: 3,
            fontSizePt: 6,
            binding: 'custom.f$i',
          ),
        ]);
      }
      expect(preflightIdStudioTemplate(tooMany).errors.any((e) => e.contains('At most 6')), isTrue);
    });

    test('store refuses unsafe drafts and increments saved versions', () async {
      final store = MemoryIdStudioTemplateStore();
      final draft = starterIdStudioTemplate();
      final first = await store.save(draft);
      expect(first.version, 1);
      final second = await store.save(draft);
      expect(second.version, 2);
      expect(store.versions(draft.templateId).map((t) => t.version), <int>[1, 2]);

      final unsafe = draft.withField(
        draft.fields.firstWhere((f) => f.key == 'full_name' && f.side == 'front').copyWith(xMm: 80),
      );
      await expectLater(
        store.save(unsafe.copyWith(templateId: 'unsafe-template')),
        throwsA(isA<IdStudioSaveException>()),
      );
      expect(store.versions('unsafe-template'), isEmpty);
    });
  });

  group('ID Studio screen', () {
    testWidgets('shows trim, bleed and safe guides and switches orientation', (tester) async {
      await _pump(tester, const IdStudioScreen());

      expect(find.byKey(const Key('idstudio-bleed-guide')), findsOneWidget);
      expect(find.byKey(const Key('idstudio-trim-guide')), findsOneWidget);
      expect(find.byKey(const Key('idstudio-safe-guide')), findsOneWidget);
      expect(find.byKey(const Key('idstudio-qr-preview')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-preflight-status'))).data,
        'Preflight passed',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-schema-status'))).data,
        'Schema valid',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-card-size'))).data,
        contains('85.6 × 53.98 mm'),
      );

      await tester.tap(find.byKey(const Key('idstudio-orientation-portrait')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-card-size'))).data,
        contains('53.98 × 85.6 mm'),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-preflight-status'))).data,
        'Preflight passed',
      );
      await tester.tap(find.byKey(const Key('idstudio-side-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('idstudio-field-back-qr')), findsOneWidget);

      await tester.tap(find.byKey(const Key('idstudio-undo')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-card-size'))).data,
        contains('85.6 × 53.98 mm'),
      );
      await tester.tap(find.byKey(const Key('idstudio-redo')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-card-size'))).data,
        contains('53.98 × 85.6 mm'),
      );
    });

    testWidgets('QR binding is opaque only and custom fields stop at six', (tester) async {
      await _pump(tester, const IdStudioScreen());

      await tester.tap(find.byKey(const Key('idstudio-field-front-qr')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('idstudio-qr-binding')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-qr-binding'))).data,
        'credential.opaque',
      );
      expect(find.byKey(const Key('idstudio-qr-note')), findsOneWidget);
      expect(find.byKey(const Key('idstudio-binding-dropdown')), findsNothing);

      for (var i = 0; i < 6; i++) {
        await tester.enterText(find.byKey(const Key('idstudio-custom-name-field')), 'field$i');
        await tester.tap(find.byKey(const Key('idstudio-add-custom-field')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('idstudio-field-front-custom_field5')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-custom-count'))).data,
        '6 of 6 used',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-preflight-status'))).data,
        'Preflight passed',
      );

      await tester.enterText(find.byKey(const Key('idstudio-custom-name-field')), 'extra');
      await tester.tap(find.byKey(const Key('idstudio-add-custom-field')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-custom-error'))).data,
        contains('At most 6'),
      );
      expect(find.byKey(const Key('idstudio-field-front-custom_extra')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-custom-count'))).data,
        '6 of 6 used',
      );

      await tester.tap(find.byKey(const Key('idstudio-undo')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-custom-count'))).data,
        '5 of 6 used',
      );
      await tester.tap(find.byKey(const Key('idstudio-redo')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-custom-count'))).data,
        '6 of 6 used',
      );
    });

    testWidgets('undo/redo restores geometry and locked fields do not move', (tester) async {
      await _pump(tester, const IdStudioScreen());

      await tester.tap(find.byKey(const Key('idstudio-layer-front-full_name')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30');

      await tester.tap(find.byKey(const Key('idstudio-nudge-right')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30.5');

      await tester.tap(find.byKey(const Key('idstudio-undo')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30');

      await tester.tap(find.byKey(const Key('idstudio-redo')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30.5');

      await tester.tap(find.byKey(const Key('idstudio-lock-field')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('idstudio-nudge-right')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30.5');
    });

    testWidgets('unsafe geometry fails preflight and blocks save; valid saves version up', (tester) async {
      final store = MemoryIdStudioTemplateStore();
      await _pump(tester, IdStudioScreen(store: store));

      await tester.tap(find.byKey(const Key('idstudio-layer-front-full_name')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('idstudio-x-field')), '80');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-preflight-status'))).data,
        'Preflight failed',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-preflight-error-0'))).data,
        contains('safe area'),
      );
      await tester.tap(find.byKey(const Key('idstudio-save-button')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-save-message'))).data,
        contains('not saved'),
      );
      expect(store.versions('cc8-student-classic-landscape'), isEmpty);

      await tester.tap(find.byKey(const Key('idstudio-nudge-left')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('idstudio-x-field')), '30');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-preflight-status'))).data,
        'Preflight passed',
      );

      await tester.tap(find.byKey(const Key('idstudio-save-button')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-save-message'))).data,
        'Saved version 1',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-version-label'))).data,
        'Version 1',
      );

      await tester.tap(find.byKey(const Key('idstudio-nudge-right')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('idstudio-undo')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30');
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-version-label'))).data,
        'Version 1',
      );
      await tester.tap(find.byKey(const Key('idstudio-redo')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('idstudio-x-field'))).controller?.text, '30.5');
      await tester.tap(find.byKey(const Key('idstudio-save-button')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-save-message'))).data,
        'Saved version 2',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('idstudio-version-label'))).data,
        'Version 2',
      );
      final versions = store.versions('cc8-student-classic-landscape');
      expect(versions.map((t) => t.version), <int>[1, 2]);
      expect(versions[0].fields.firstWhere((f) => f.key == 'full_name').xMm, 30);
      expect(versions[1].fields.firstWhere((f) => f.key == 'full_name').xMm, 30.5);
    });
  });
}
