import 'package:flutter_test/flutter_test.dart';
import 'package:campuscore_super_admin/app.dart';

void main() {
  testWidgets('shows the neutral platform console bootstrap screen', (tester) async {
    await tester.pumpWidget(const CampusCoreConsoleApp());
    expect(find.text('CampusCore Platform Console'), findsOneWidget);
  });
}
