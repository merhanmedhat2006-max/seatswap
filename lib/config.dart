import 'package:shared_preferences/shared_preferences.dart';

/// Build-time configuration for the Supabase project.
///
/// Values come from --dart-define=SUPABASE_URL=... and
/// --dart-define=SUPABASE_ANON_KEY=..., or from what the user pastes into the
/// setup screen (stored locally). Nothing is hardcoded.
class AppConfig {
  static const String urlFromEnv = String.fromEnvironment('SUPABASE_URL');
  static const String keyFromEnv = String.fromEnvironment('SUPABASE_ANON_KEY');

  static const String _kUrl = 'seatswap.supabase.url';
  static const String _kKey = 'seatswap.supabase.anon';

  static String url = '';
  static String anonKey = '';

  static bool get hasCredentials => url.isNotEmpty && anonKey.isNotEmpty;

  static bool get fromBuild => urlFromEnv.isNotEmpty && keyFromEnv.isNotEmpty;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString(_kUrl) ?? '';
    final savedKey = prefs.getString(_kKey) ?? '';
    url = (urlFromEnv.isNotEmpty ? urlFromEnv : savedUrl).trim();
    anonKey = (keyFromEnv.isNotEmpty ? keyFromEnv : savedKey).trim();
  }

  static Future<void> save(String u, String k) async {
    url = u.trim();
    anonKey = k.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUrl, url);
    await prefs.setString(_kKey, anonKey);
  }

  static Future<void> clear() async {
    url = '';
    anonKey = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kUrl);
    await prefs.remove(_kKey);
  }
}
