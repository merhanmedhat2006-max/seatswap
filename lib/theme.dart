import 'package:flutter/material.dart';

/// Brand colours taken from the SeatSwap logo.
class C {
  static const Color navy = Color(0xFF16265E);
  static const Color navyDeep = Color(0xFF0B1739);
  static const Color cyan = Color(0xFF00AECB);
  static const Color cyanDeep = Color(0xFF00869B);
  static const Color bg = Color(0xFFF3F6FB);
  static const Color ink = Color(0xFF1A1F2B);
  static const Color muted = Color(0xFF6B7488);
  static const Color line = Color(0xFFE3E9F3);
  static const Color green = Color(0xFF17A673);
  static const Color amber = Color(0xFFEE9F24);
  static const Color red = Color(0xFFD64B4B);
  static const Color card = Colors.white;
}

/// One transition everywhere: the new page fades in while it settles from a
/// hair smaller, the page underneath dips slightly. Direction-agnostic, so it
/// reads correctly in Arabic RTL and English alike.
class SeatSwapPageTransition extends PageTransitionsBuilder {
  const SeatSwapPageTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.of(context).disableAnimations) return child;
    final Animation<double> enter = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.12, 1, curve: Curves.easeOutCubic),
    );
    final Animation<double> scale = Tween<double>(begin: 0.985, end: 1)
        .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
    final Animation<double> dip = Tween<double>(begin: 1, end: 0.94).animate(
      CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeInCubic),
    );
    return FadeTransition(
      opacity: enter,
      child: ScaleTransition(
        scale: scale,
        child: FadeTransition(opacity: dip, child: child),
      ),
    );
  }
}

ThemeData buildTheme() {
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: C.navy,
    primary: C.navy,
    secondary: C.cyan,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: SeatSwapPageTransition(),
        TargetPlatform.iOS: SeatSwapPageTransition(),
        TargetPlatform.linux: SeatSwapPageTransition(),
        TargetPlatform.macOS: SeatSwapPageTransition(),
        TargetPlatform.windows: SeatSwapPageTransition(),
      },
    ),
    scaffoldBackgroundColor: C.bg,
    appBarTheme: const AppBarTheme(
      backgroundColor: C.bg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: C.navy,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: C.navy,
        fontSize: 20,
        fontWeight: FontWeight.w800,
      ),
    ),
    dividerColor: C.line,
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: C.navyDeep,
      contentTextStyle: TextStyle(color: Colors.white),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: C.navy,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: C.navy,
        minimumSize: const Size.fromHeight(50),
        side: const BorderSide(color: C.line, width: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: C.cyanDeep),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: C.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: C.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: C.cyan, width: 1.6),
      ),
    ),
  );
}
