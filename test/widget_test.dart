import 'package:bill_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Bill app launches successfully', (
      WidgetTester tester,
      ) async {
    await tester.pumpWidget(const BillApp());

    expect(find.byType(BillApp), findsOneWidget);
  });
}