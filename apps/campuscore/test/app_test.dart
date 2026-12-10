import 'package:flutter_test/flutter_test.dart';
import 'package:campuscore_app/app.dart';

void main() {
  testWidgets('shows the neutral school identity setup screen', (tester) async {
    await tester.pumpWidget(const CampusCoreApp());
    expect(find.text('Set up your school identity'), findsOneWidget);
  });
}
