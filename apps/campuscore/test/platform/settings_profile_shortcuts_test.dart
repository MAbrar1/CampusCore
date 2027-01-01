import 'package:campuscore_app/platform/settings_profile.dart';
import 'package:campuscore_app/platform/settings_profile_panel.dart';
import 'package:campuscore_app/platform/settings_profile_shortcuts.dart';
import 'package:campuscore_app/platform/settings_profile_store.dart';
import 'package:campuscore_app/shell/shell_scaffold.dart';
import 'package:campuscore_app/shell/sync_status.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'shortcut parser reads modifiers, letters, digits and function keys',
    () {
      final chord =
          parseSettingsShortcutChord('Ctrl+Shift+S') as SingleActivator;
      expect(chord.trigger, LogicalKeyboardKey.keyS);
      expect(chord.control, isTrue);
      expect(chord.shift, isTrue);
      expect(chord.alt, isFalse);
      expect(chord.meta, isFalse);

      final f2 = parseSettingsShortcutChord('F2') as SingleActivator;
      expect(f2.trigger, LogicalKeyboardKey.f2);
      expect(f2.control, isFalse);

      final digit = parseSettingsShortcutChord('Alt+8') as SingleActivator;
      expect(digit.trigger, LogicalKeyboardKey.digit8);
      expect(digit.alt, isTrue);

      expect(parseSettingsShortcutChord('Ctrl+Space'), isNotNull);
      expect(parseSettingsShortcutChord('S'), isNull);
      expect(parseSettingsShortcutChord('Enter'), isNull);
      expect(parseSettingsShortcutChord('Ctrl+Nope'), isNull);
      expect(parseSettingsShortcutChord('Nope+K'), isNull);
      expect(parseSettingsShortcutChord(''), isNull);
    },
  );

  testWidgets('shell applies sidebar width and shortcuts from the profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final selected = <String>[];
    final controller = SettingsProfileController(
      initial: const SettingsProfile(
        shortcuts: <String, String>{
          'openSettings': 'Ctrl+Shift+S',
          'collectFee': 'F2',
        },
        layouts: <String, String>{'sidebarWidth': '300'},
      ),
    );

    await tester.pumpWidget(
      SettingsProfileStoreScope(
        controller: controller,
        child: SyncStatusScope(
          notifier: ValueNotifier<SyncSnapshot>(const SyncSnapshot()),
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CampusCoreShell(
              destinations: const <ShellDestination>[],
              selectedPath: '/',
              onSelect: selected.add,
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byKey(const Key('cc-sidebar'))).width, 300);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(selected, <String>['/settings']);

    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    expect(selected, <String>['/settings', '/fees']);

    controller.apply(
      const SettingsProfile(
        shortcuts: <String, String>{'openSettings': 'Ctrl+Shift+S'},
        layouts: <String, String>{'sidebarWidth': '260'},
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('cc-sidebar'))).width, 260);
  });
}
