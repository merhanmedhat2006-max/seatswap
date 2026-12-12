import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seatswap/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Renders the app with real fonts so the layout can be inspected as pixels.
/// Skipped anywhere the fonts are not present (CI runners), so it never gates
/// the build - run it locally with `flutter test --update-goldens`.
const String arabicFont = '/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf';
const String iconFont =
    '/home/sandbox/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';

Future<void> _load(String family, String path) async {
  final Uint8List bytes = File(path).readAsBytesSync();
  final FontLoader loader = FontLoader(family)
    ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await loader.load();
}

void main() {
  final bool haveFonts =
      File(arabicFont).existsSync() && File(iconFont).existsSync();

  testWidgets('preview: config missing screen', (WidgetTester tester) async {
    await _load('Roboto', arabicFont);
    await _load('MaterialIcons', iconFont);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await expectLater(find.byType(SeatSwapApp),
        matchesGoldenFile(Uri.file('/downloads/ui-preview/01-setup.png')));
  }, skip: !haveFonts);

  testWidgets('preview: rider home', (WidgetTester tester) async {
    await _load('Roboto', arabicFont);
    await _load('MaterialIcons', iconFont);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تجربة الوضع التجريبي'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(SeatSwapApp),
        matchesGoldenFile(Uri.file('/downloads/ui-preview/02-rider-home.png')));
  }, skip: !haveFonts);

  testWidgets('preview: driver side', (WidgetTester tester) async {
    await _load('Roboto', arabicFont);
    await _load('FlutterTest', arabicFont);
    await _load('MaterialIcons', iconFont);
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
    await expectLater(find.byType(SeatSwapApp),
        matchesGoldenFile(Uri.file('/downloads/ui-preview/03-driver.png')));
  }, skip: !haveFonts);

  testWidgets('preview: rider profile', (WidgetTester tester) async {
    await _load('Roboto', arabicFont);
    await _load('FlutterTest', arabicFont);
    await _load('MaterialIcons', iconFont);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1080, 2100);
    tester.view.devicePixelRatio = 2.6;
    await tester.pumpWidget(const SeatSwapApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('تجربة الوضع التجريبي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حسابي'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(SeatSwapApp),
        matchesGoldenFile(Uri.file('/downloads/ui-preview/04-rider-profile.png')));
  }, skip: !haveFonts);

  testWidgets('preview: driver profile', (WidgetTester tester) async {
    await _load('Roboto', arabicFont);
    await _load('FlutterTest', arabicFont);
    await _load('MaterialIcons', iconFont);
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
    await expectLater(find.byType(SeatSwapApp),
        matchesGoldenFile(Uri.file('/downloads/ui-preview/05-driver-profile.png')));
  }, skip: !haveFonts);
}
