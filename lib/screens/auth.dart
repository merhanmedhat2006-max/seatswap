import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../i18n.dart';
import '../theme.dart';
import '../widgets.dart';
import '../errors.dart';

/// Sign up / sign in for the rider side and the driver side.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.onDemo});

  final VoidCallback onDemo;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  String? _role;
  bool _signUp = false;
  bool _busy = false;
  String? _error;

  final TextEditingController _name = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _plate = TextEditingController();
  String _vehicleType = 'microbus';

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _phone.dispose();
    _plate.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String email = _email.text.trim();
    final String password = _password.text;
    if (!email.contains('@') || password.length < 6) {
      setState(() => _error = T('إيميل صحيح وكلمة سر ٦ حروف على الأقل.',
          'A valid email and a password of at least 6 characters.'));
      return;
    }
    if (_signUp && _role == 'driver' && _plate.text.trim().isEmpty) {
      setState(() => _error = T('رقم اللوحة مطلوب للسائق.',
          'The vehicle plate number is required for a driver.'));
      return;
    }
    if (_signUp && _name.text.trim().isEmpty) {
      setState(() => _error = T('اكتبي الاسم.', 'Enter your name.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final SupabaseClient client = Supabase.instance.client;
    try {
      if (_signUp) {
        final AuthResponse res = await client.auth.signUp(
          email: email,
          password: password,
          data: <String, dynamic>{
            'full_name': _name.text.trim(),
            'role': _role,
            'phone': _phone.text.trim(),
            if (_role == 'driver') ...<String, dynamic>{
              'plate': _plate.text.trim(),
              'vehicle_type': _vehicleType,
            },
          },
        );
        if (res.session == null && mounted) {
          setState(() {
            _busy = false;
            _signUp = false;
          });
          await showDialog<void>(
            context: context,
            builder: (BuildContext context) => AlertDialog(
              title: Text(T('اتعمل الحساب', 'Account created')),
              content: Text(T(
                  'بعتنا رسالة تأكيد على الإيميل. فعّليها وبعدين سجلي دخول. (أو اقفلي Confirm email من إعدادات Auth عشان الدخول يبقى فوري.)',
                  'A confirmation email was sent. Confirm it, then sign in. (Or turn off Confirm email in Auth settings to sign in immediately.)')),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(T('تمام', 'OK')),
                ),
              ],
            ),
          );
        }
      } else {
        await client.auth.signInWithPassword(email: email, password: password);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = friendly(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          children: <Widget>[
            Center(child: LogoEmblem(size: 76)),
            const SizedBox(height: 10),
            const Center(child: Wordmark(size: 28)),
            const SizedBox(height: 6),
            Center(
              child: Text(
                T('سمارت ترانزيت ومشاركة الباصات', 'Smart Transit & Bus Sharing'),
                style: const TextStyle(fontSize: 12.5, color: C.muted, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 28),
            if (_role == null) ...<Widget>[
              Text(
                T('اختاري واجهتك', 'Choose your side'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: C.ink),
              ),
              const SizedBox(height: 12),
              _roleCard(
                role: 'rider',
                title: T('راكب', 'Rider'),
                subtitle: T('احجزي كرسي في ميكروباص أو باص، وباص الجامعة',
                    'Book a microbus or bus seat, plus the campus bus'),
                icon: Icons.airline_seat_recline_normal_rounded,
                color: C.cyan,
              ),
              const SizedBox(height: 12),
              _roleCard(
                role: 'driver',
                title: T('سائق', 'Driver'),
                subtitle: T('انشر الكراسي الفاضية وتابع الحجوزات',
                    'Publish empty seats and manage bookings'),
                icon: Icons.directions_bus_filled_rounded,
                color: C.navy,
              ),
            ] else ...<Widget>[
              Row(
                children: <Widget>[
                  IconButton(
                    onPressed: () => setState(() => _role = null),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: T('رجوع', 'Back'),
                  ),
                  Text(
                    _role == 'driver' ? T('واجهة السائق', 'Driver side') : T('واجهة الراكب', 'Rider side'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: <ButtonSegment<bool>>[
                  ButtonSegment<bool>(value: false, label: Text(T('دخول', 'Sign in'))),
                  ButtonSegment<bool>(value: true, label: Text(T('حساب جديد', 'Sign up'))),
                ],
                selected: <bool>{_signUp},
                onSelectionChanged: (Set<bool> v) => setState(() {
                  _signUp = v.first;
                  _error = null;
                }),
              ),
              const SizedBox(height: 16),
              if (_signUp) ...<Widget>[
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: T('الاسم', 'Full name'),
                    prefixIcon: const Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: T('الموبايل (اختياري)', 'Phone (optional)'),
                    prefixIcon: const Icon(Icons.phone_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                if (_role == 'driver') ...<Widget>[
                  TextField(
                    controller: _plate,
                    decoration: InputDecoration(
                      labelText: T('رقم اللوحة', 'Vehicle plate'),
                      prefixIcon: const Icon(Icons.confirmation_number_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: <ButtonSegment<String>>[
                      ButtonSegment<String>(
                          value: 'microbus', label: Text(T('ميكروباص', 'Microbus'))),
                      ButtonSegment<String>(value: 'bus', label: Text(T('أتوبيس', 'Bus'))),
                      ButtonSegment<String>(
                          value: 'minibus', label: Text(T('ميني باص', 'Minibus'))),
                    ],
                    selected: <String>{_vehicleType},
                    onSelectionChanged: (Set<String> v) =>
                        setState(() => _vehicleType = v.first),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  prefixIcon: Icon(Icons.alternate_email),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: T('كلمة السر', 'Password'),
                  prefixIcon: const Icon(Icons.lock_outline),
                ),
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: C.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(_error!,
                      style: const TextStyle(fontSize: 12.5, color: C.red, height: 1.5)),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(_signUp ? T('إنشاء الحساب', 'Create account') : T('دخول', 'Sign in')),
              ),
            ],
            const SizedBox(height: 22),
            Center(
              child: TextButton.icon(
                onPressed: widget.onDemo,
                icon: const Icon(Icons.science_outlined, size: 15),
                label: Text(
                  T('تجربة الوضع التجريبي', 'Open demo mode'),
                  style: const TextStyle(fontSize: 11.5, color: C.muted),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roleCard({
    required String role,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return SsCard(
      onTap: () => setState(() {
        _role = role;
        _signUp = true;
        _error = null;
      }),
      child: Row(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: color, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(subtitle,
                    style: const TextStyle(fontSize: 12, color: C.muted, height: 1.45)),
              ],
            ),
          ),
          const Icon(Icons.chevron_left, color: C.muted),
        ],
      ),
    );
  }
}
