import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'i18n.dart';
import 'location.dart';
import 'models.dart';
import 'repo.dart';
import 'screens/auth.dart';
import 'screens/shells.dart';
import 'screens/public_track.dart';
import 'notify_system.dart';
import 'share_token.dart';
import 'theme.dart';
import 'widgets.dart';
import 'errors.dart';

enum Boot { loading, configMissing, ready, demo }

/// Holds where the app is in its boot sequence and the live/demo backend.
class Session extends ChangeNotifier {
  Boot boot = Boot.loading;
  String? error;
  DemoRepo? demoRepo;
  bool _supabaseReady = false;

  Future<void> init() async {
    await AppConfig.load();
    if (!AppConfig.hasCredentials) {
      boot = Boot.configMissing;
      notifyListeners();
      return;
    }
    await _connect();
  }

  Future<void> _connect() async {
    try {
      if (!_supabaseReady) {
        await Supabase.initialize(url: AppConfig.url, publishableKey: AppConfig.anonKey);
        _supabaseReady = true;
      }
      boot = Boot.ready;
      error = null;
    } catch (e) {
      boot = Boot.configMissing;
      error = friendly(e);
    }
    notifyListeners();
  }

  void startDemo() {
    demoRepo = DemoRepo();
    boot = Boot.demo;
    notifyListeners();
  }

  void exitDemo() {
    demoRepo = null;
    boot = AppConfig.hasCredentials ? Boot.ready : Boot.configMissing;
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
    locationService.init();
    // Channels are created at boot; the permission itself is asked the first
    // time something actually needs to ring.
    notifier.init();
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
      case Boot.configMissing:
        return ConfigMissingScreen(onDemo: _session.startDemo);
      case Boot.demo:
        return DemoShell(onExit: _session.exitDemo);
      case Boot.ready:
        return AuthGate(onDemo: _session.startDemo);
    }
  }

  /// A link like .../seatswap/`#t=<token>` opens the public tracking page for
  /// anyone, signed in or not. The token travels in the fragment, which no
  /// server ever receives.
  String? get _shareToken {
    // Captured from the fragment before the loader rewrote the address bar;
    // the fragment is still checked as a fallback for a normal load.
    final String? captured = pageShareToken();
    if (captured != null && captured.isNotEmpty) return captured;
    final String frag = Uri.base.fragment;
    if (frag.startsWith('t=') && frag.length > 2) return frag.substring(2);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_session, settings, locationService]),
      builder: (BuildContext context, Widget? child) {
        return MaterialApp(
          navigatorKey: appNavigatorKey,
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
          home: _shareToken == null
              ? _home()
              : PublicTrackScreen(token: _shareToken!),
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
/// Shown only if a build somehow ships without its server config. No inputs:
/// there is nothing a user could type here.
class ConfigMissingScreen extends StatelessWidget {
  const ConfigMissingScreen({super.key, required this.onDemo});

  final VoidCallback onDemo;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const LogoEmblem(size: 84),
              const SizedBox(height: 12),
              const Wordmark(size: 26),
              const SizedBox(height: 20),
              Text(
                T('النسخة دي مش متظبطة على السيرفر، فمفيش تسجيل دخول.',
                    'This build has no server configuration, so sign-in is unavailable.'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13.5, color: C.muted, height: 1.6),
              ),
              const SizedBox(height: 18),
              TextButton.icon(
                onPressed: onDemo,
                icon: const Icon(Icons.science_outlined, size: 16),
                label: Text(T('تجربة الوضع التجريبي', 'Open demo mode')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.onDemo});

  final VoidCallback onDemo;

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
      Map<String, dynamic>? row = await client.from('my_profile').select().maybeSingle();
      if (row == null) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        row = await client.from('my_profile').select().maybeSingle();
      }
      if (row == null) {
        throw Exception(T(
            'مفيش صف بروفايل للحساب ده. شغّلي schema.sql تاني في Supabase.',
            'No profile row for this account. Run schema.sql again in Supabase.'));
      }
      final Profile me = Profile.fromMap(Map<String, dynamic>.from(row));
      if (!mounted) return;
      final SupabaseRepo repo = SupabaseRepo(client, me);
      setState(() {
        _repo = repo;
        _loading = false;
        _error = null;
      });
      // A driver who signed up with a plate keeps it: copy it from the sign-up
      // metadata the first time the profile has none.
      if (me.isDriver && me.plate.isEmpty) {
        final Map<String, dynamic> meta = client.auth.currentUser?.userMetadata ?? <String, dynamic>{};
        final String plate = (meta['plate'] ?? '').toString().trim();
        final String type = (meta['vehicle_type'] ?? '').toString().trim();
        if (plate.isNotEmpty) {
          try {
            await repo.updateVehicle(plate, type.isEmpty ? 'microbus' : type);
          } catch (_) {}
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = friendly(e);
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
    if (repo == null) {
      return AuthScreen(onDemo: widget.onDemo);
    }
    if (repo.profile.isAdmin) {
      return AdminShell(repo: repo, onSignOut: () => repo.signOut());
    }
    if (repo.profile.isDriver) {
      return DriverShell(repo: repo, onSignOut: () => repo.signOut());
    }
    return RiderShell(repo: repo, onSignOut: () => repo.signOut());
  }
}
