import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seatswap/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // Exercise navigation and layout on a narrow phone without host-specific fonts.
  testWidgets('preview: config missing screen', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    expect(find.text('تجربة الوضع التجريبي'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview: rider home', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تجربة الوضع التجريبي'));
    await tester.pumpAndSettle();
    expect(find.text('أهلاً ميرهان'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview: driver side', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تجربة الوضع التجريبي'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.switch_account_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('واجهة السائق').last);
    await tester.pumpAndSettle();
    expect(find.text('انشر كراسي'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview: rider profile', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تجربة الوضع التجريبي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حسابي'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('اللغة الإنجليزية'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('اللغة الإنجليزية'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview: driver profile', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تجربة الوضع التجريبي'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.switch_account_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('واجهة السائق').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حسابي'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('اللغة الإنجليزية'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('اللغة الإنجليزية'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
