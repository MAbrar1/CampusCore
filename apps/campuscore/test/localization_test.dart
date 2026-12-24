import 'package:campuscore_app/app.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final _urduScript = RegExp(r'[\u0600-\u06FF]');

void main() {
  testWidgets('English is the resolved default direction', (tester) async {
    await tester.pumpWidget(const CampusCoreApp(localeOverride: Locale('en')));

    final context = tester.element(find.byType(Scaffold));
    expect(Directionality.of(context), TextDirection.ltr);
    final title = AppLocalizations.of(context).identitySetupTitle;
    expect(find.text(title), findsOneWidget);
    expect(_urduScript.hasMatch(title), isFalse);
  });

  testWidgets('Urdu mirrors the layout and renders Urdu copy', (tester) async {
    await tester.pumpWidget(const CampusCoreApp(localeOverride: Locale('ur')));

    final context = tester.element(find.byType(Scaffold));
    expect(Directionality.of(context), TextDirection.rtl);
    final title = AppLocalizations.of(context).identitySetupTitle;
    expect(_urduScript.hasMatch(title), isTrue, reason: 'Urdu locale must resolve Urdu strings');
    expect(find.text(title), findsOneWidget);
  });

  testWidgets('Urdu uses Nastaliq with an unclipped line height', (tester) async {
    await tester.pumpWidget(const CampusCoreApp(localeOverride: Locale('ur')));

    final body = Theme.of(tester.element(find.byType(Scaffold))).textTheme.bodyMedium!;
    expect(body.fontFamily, CampusCoreTypography.urdu);
    expect(body.height, CampusCoreTypography.urduLineHeight);
    expect(body.fontSize, greaterThanOrEqualTo(CampusCoreTypography.urduMinimumSize));
  });

  testWidgets('Latin locales keep the Inter typography', (tester) async {
    await tester.pumpWidget(const CampusCoreApp(localeOverride: Locale('en')));

    final theme = Theme.of(tester.element(find.byType(Scaffold)));
    expect(theme.textTheme.bodyMedium?.fontFamily, CampusCoreTypography.latin);
    expect(theme.textTheme.bodyMedium?.height, lessThan(CampusCoreTypography.urduLineHeight));
  });

  test('both locales are supported by the generated delegate', () {
    final codes = AppLocalizations.supportedLocales.map((l) => l.languageCode).toSet();
    expect(codes, containsAll(<String>['en', 'ur']));
  });
}
