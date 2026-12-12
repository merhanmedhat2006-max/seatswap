import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seatswap/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _openDemo(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  await tester.pumpWidget(const SeatSwapApp());
  await tester.pumpAndSettle();

  await tester.tap(find.text('تجربة الوضع التجريبي'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no config: short error screen, no inputs, demo still reachable',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('مفيش تسجيل دخول'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('تجربة الوضع التجريبي'), findsOneWidget);
  });

  testWidgets('demo mode renders the rider side with seeded rides',
      (WidgetTester tester) async {
    await _openDemo(tester);

    expect(find.text('أهلاً ميرهان'), findsOneWidget);
    expect(find.textContaining('رحلة قريبة'), findsOneWidget);
    expect(find.textContaining('الرحاب'), findsWidgets);
  });

  testWidgets('demo mode switches to the driver side',
      (WidgetTester tester) async {
    await _openDemo(tester);

    await tester.tap(find.byIcon(Icons.switch_account_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('واجهة السائق').last);
    await tester.pumpAndSettle();

    expect(find.text('رحلاتي'), findsWidgets);
    expect(find.text('انشر كراسي'), findsOneWidget);
  });
}
