import 'package:flutter_test/flutter_test.dart';

import 'package:igris_mobile/main.dart';

void main() {
  testWidgets('App boots to Devices screen', (WidgetTester tester) async {
    await tester.pumpWidget(const IgrisApp());
    await tester.pump();
    expect(find.text('IGRIS Ecosystem'), findsOneWidget);
  });
}
