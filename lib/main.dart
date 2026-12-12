import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'i18n.dart';
import 'models.dart';
import 'repo.dart';
import 'screens/auth.dart';
import 'screens/setup_screen.dart';
import 'screens/shells.dart';
import 'theme.dart';
import 'widgets.dart';

enum Boot { loading, setup, ready, demo }

/// Holds where the app is in its boot sequence and the live/demo backend.
class Session extends ChangeNotifier {
  Boot boot = Boot.loading;
  String? error;
  DemoRepo? demoRepo;
  bool _supabaseReady = false;

  Future<void> init() async {
    await AppConfig.load();
    if (!AppConfig.hasCredentials) {
      boot = Boot.setup;
      notifyListeners();
      return;
    }
    await _connect();
  }

  Future<void> _connect() async {
    try {
      if (!_supabaseReady) {
        await Supabase.initialize(url: AppConfig.url, anonKey: AppConfig.anonKey);
        _supabaseReady = true;
      }
      boot = Boot.ready;
      error = null;
    } catch (e) {
      boot = Boot.setup;
      error = T('مش قادر أتصل بإعدادات Supabase: $e',
          'Could not start Supabase with these settings: $e');
    }
    notifyListeners();
  }

  Future<void> connect(String url, String key) async {
    await AppConfig.save(url, key);
    boot = Boot.loading;
    notifyListeners();
    await _connect();
  }

  void startDemo() {
    demoRepo = DemoRepo();
    boot = Boot.demo;
    notifyListeners();
  }

  void exitDemo() {
    demoRepo = null;
    boot = AppConfig.hasCredentials ? Boot.ready : Boot.setup;
    notifyListeners();
  }

  void openSettings() {
    boot = Boot.setup;
    notifyListeners();
  }
}

void main() {
  runApp(const SeatSwapApp());
}

class SeatSwapApp extends StatefulWidget {
  const SeatSwapApp({super.key});

  @override
  State<SeatSwapApp> createState() => _SeatSwapAppState();
}

class _SeatSwapAppState extends State<SeatSwapApp> {
  final Session _session = Session();

  @override
  void initState() {
    super.initState();
    _session.init();
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  Widget _home() {
    switch (_session.boot) {
      case Boot.loading:
        return const SplashScreen();
      case Boot.setup:
        return SetupScreen(
          onDemo: _session.startDemo,
          onConnect: _session.connect,
          error: _session.error,
        );
      case Boot.demo:
        return DemoShell(onExit: _session.exitDemo);
      case Boot.ready:
        return AuthGate(onOpenSettings: _session.openSettings);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_session, settings]),
      builder: (BuildContext context, Widget? child) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'SeatSwap',
          theme: buildTheme(),
          locale: settings.isArabic ? const Locale('ar') : const Locale('en'),
          supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (BuildContext context, Widget? child) {
            return Directionality(
              textDirection:
                  settings.isArabic ? TextDirection.rtl : TextDirection.ltr,
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: _home(),
        );
      },
    );
  }
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            LogoEmblem(size: 96),
            const SizedBox(height: 12),
            const Wordmark(size: 30),
            const SizedBox(height: 6),
            Text(
              T('سمارت ترانزيت ومشاركة الباصات', 'Smart Transit & Bus Sharing'),
              style: const TextStyle(fontSize: 12.5, color: C.muted),
            ),
            const SizedBox(height: 26),
            const SizedBox(
              height: 22,
              width: 22,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: C.cyan),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sends the user to the sign-in / sign-up screens, or into the app once a
/// profile is loaded.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  StreamSubscription<AuthState>? _sub;
  SeatRepo? _repo;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = Supabase.instance.client.auth.onAuthStateChange.listen((AuthState state) {
      if (mounted) _loadRepo();
    });
    _loadRepo();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _loadRepo() async {
    final SupabaseClient client = Supabase.instance.client;
    final User? user = client.auth.currentUser;
    if (user == null) {
      if (mounted) {
        setState(() {
          _repo = null;
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      Map<String, dynamic>? row =
          await client.from('profiles').select().eq('id', user.id).maybeSingle();
      if (row == null) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        row = await client.from('profiles').select().eq('id', user.id).maybeSingle();
      }
      if (row == null) {
        throw Exception(T(
            'مفيش صف بروفايل للحساب ده. شغّلي schema.sql تاني في Supabase.',
            'No profile row for this account. Run schema.sql again in Supabase.'));
      }
      final Profile me = Profile.fromMap(Map<String, dynamic>.from(row));
      if (!mounted) return;
      setState(() {
        _repo = SupabaseRepo(client, me);
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SplashScreen();
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.error_outline, size: 44, color: C.red),
                const SizedBox(height: 12),
                Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13, color: C.ink, height: 1.5)),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: _loadRepo,
                  child: Text(T('حاول تاني', 'Try again')),
                ),
                TextButton(
                  onPressed: () async {
                    await Supabase.instance.client.auth.signOut();
                  },
                  child: Text(T('تسجيل الخروج', 'Sign out')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final SeatRepo? repo = _repo;
    if (repo == null) return AuthScreen(onOpenSettings: widget.onOpenSettings);
    if (repo.profile.isAdmin) {
      return AdminShell(repo: repo, onSignOut: () => repo.signOut());
    }
    if (repo.profile.isDriver) {
      return DriverShell(repo: repo, onSignOut: () => repo.signOut());
    }
    return RiderShell(repo: repo, onSignOut: () => repo.signOut());
  }
}
