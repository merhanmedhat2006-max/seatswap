import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seatswap/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _openDemo(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  await tester.pumpWidget(const SeatSwapApp());
  await tester.pumpAndSettle();

  final Finder demo = find.text('تجربة الوضع التجريبي');
  await tester.scrollUntilVisible(demo, 250,
      scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(demo);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no config: shows the setup screen with the demo fallback',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();

    expect(find.text('إعداد قاعدة البيانات'), findsOneWidget);
    expect(find.text('رابط المشروع'), findsOneWidget);

    final Finder demo = find.text('تجربة الوضع التجريبي');
    await tester.scrollUntilVisible(demo, 250,
        scrollable: find.byType(Scrollable).first);
    expect(demo, findsOneWidget);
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
