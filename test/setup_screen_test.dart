import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_erp/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('missing Firebase setup is clearly explained', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SetupScreen()));
    expect(find.text('Firebase setup required'), findsOneWidget);
    expect(find.textContaining('README.md'), findsOneWidget);
  });
}
