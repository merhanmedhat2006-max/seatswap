import 'package:flutter/material.dart';

import '../config.dart';
import '../i18n.dart';
import '../theme.dart';
import '../widgets.dart';

/// Shown when no Supabase URL / anon key is available.
class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.onDemo,
    required this.onConnect,
    this.error,
  });

  final VoidCallback onDemo;
  final Future<void> Function(String url, String key) onConnect;
  final String? error;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _key = TextEditingController();
  bool _busy = false;
  String? _localError;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final String url = _url.text.trim();
    final String key = _key.text.trim();
    if (!url.startsWith('http') || key.length < 20) {
      setState(() => _localError = T(
          'اكتبي رابط المشروع (https://xxxx.supabase.co) والمفتاح anon كامل.',
          'Enter the project URL (https://xxxx.supabase.co) and the full anon key.'));
      return;
    }
    setState(() {
      _busy = true;
      _localError = null;
    });
    await widget.onConnect(url, key);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          children: <Widget>[
            Center(child: LogoEmblem(size: 84)),
            const SizedBox(height: 10),
            const Center(child: Wordmark(size: 30)),
            const SizedBox(height: 6),
            Center(
              child: Text(
                T('سمارت ترانزيت ومشاركة الباصات', 'Smart Transit & Bus Sharing'),
                style: const TextStyle(fontSize: 12.5, color: C.muted, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 26),
            SsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.settings_suggest_outlined, color: C.cyan),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          T('إعداد قاعدة البيانات', 'Database setup'),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    T('التطبيق متوصل بـ Supabase. محتاج بس رابط المشروع والمفتاح anon.',
                        'This app runs on Supabase. It only needs the project URL and anon key.'),
                    style: const TextStyle(fontSize: 13, color: C.muted, height: 1.6),
                  ),
                  const SizedBox(height: 12),
                  _step('1', T('اعملي مشروع جديد على supabase.com',
                      'Create a project at supabase.com')),
                  _step('2', T('شغّلي ملف supabase/migrations/0001_seatswap.sql في SQL Editor',
                      'Run supabase/migrations/0001_seatswap.sql in the SQL Editor')),
                  _step('3', T('من Project Settings ← API خدي Project URL و anon public key',
                      'In Project Settings - API copy the Project URL and anon public key')),
                  _step('4', T('الصقيهم هنا واضغطي اتصال', 'Paste them below and tap connect')),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _url,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: T('رابط المشروع', 'Project URL'),
                hintText: 'https://xxxx.supabase.co',
                prefixIcon: const Icon(Icons.link),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _key,
              textDirection: TextDirection.ltr,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: T('المفتاح anon', 'Anon key'),
                hintText: 'eyJhbGciOi...',
                prefixIcon: const Icon(Icons.vpn_key_outlined),
              ),
            ),
            if (_localError != null || widget.error != null) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: C.red.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _localError ?? widget.error!,
                  style: const TextStyle(fontSize: 12.5, color: C.red, height: 1.5),
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child: _busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(T('اتصال', 'Connect')),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : widget.onDemo,
              icon: const Icon(Icons.science_outlined),
              label: Text(T('تجربة الوضع التجريبي', 'Open demo mode')),
            ),
            const SizedBox(height: 14),
            if (AppConfig.fromBuild)
              Text(
                T('الإعدادات دي جاية من نسخة البيلد (dart-define).',
                    'These settings come from the build (dart-define).'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5, color: C.muted),
              ),
            Text(
              T('الوضع التجريبي بيشتغل ببيانات محلية على الموبايل ومش بيتصل بالسيرفر.',
                  'Demo mode runs on local data on the phone and never touches the server.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: C.muted, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(String n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.navy.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: Text(n,
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w800, color: C.navy)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(fontSize: 12.5, color: C.ink, height: 1.55)),
          ),
        ],
      ),
    );
  }
}
