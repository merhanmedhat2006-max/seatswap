import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';
import '../widgets.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.repo,
    required this.onSignOut,
    this.onExitDemo,
  });

  final SeatRepo repo;
  final VoidCallback onSignOut;
  final VoidCallback? onExitDemo;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _busy = false;

  String get _licenceLabel {
    switch (widget.repo.profile.licenceStatus) {
      case 'pending':
        return T('قيد المراجعة', 'Pending review');
      case 'approved':
        return T('موثقة', 'Verified');
      case 'rejected':
        return T('مرفوضة', 'Rejected');
      default:
        return T('مرفوعة', 'Not uploaded');
    }
  }

  Color get _licenceColor {
    switch (widget.repo.profile.licenceStatus) {
      case 'pending':
        return C.amber;
      case 'approved':
        return C.green;
      case 'rejected':
        return C.red;
      default:
        return C.muted;
    }
  }

  Future<void> _uploadLicence() async {
    setState(() => _busy = true);
    try {
      final XFile? picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 75,
        maxWidth: 1800,
      );
      if (picked == null) return;
      final Uint8List bytes = await picked.readAsBytes();
      final String name = picked.name.toLowerCase();
      final String ext = name.endsWith('.png') ? 'png' : 'jpeg';
      await widget.repo.uploadLicence(bytes, ext);
      if (!mounted) return;
      toast(context, T('اترخصت الرخصة وبقت قيد المراجعة',
          'Licence uploaded and waiting for review'));
    } catch (e) {
      if (mounted) toast(context, T('فشل رفع الرخصة: $e', 'Upload failed: $e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _viewLicence(String path) async {
    final String? url = await widget.repo.signedLicenceUrl(path);
    if (!mounted) return;
    if (url == null) {
      toast(context, T('مش قادر أفتح الصورة دلوقتي', 'Cannot open the image right now'));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(
                url,
                fit: BoxFit.contain,
                errorBuilder: (BuildContext c, Object e, StackTrace? s) => Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(T('مش قادر أعرض الصورة', 'Could not load the image')),
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(T('إغلاق', 'Close')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Profile me = widget.repo.profile;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        SsCard(
          child: Row(
            children: <Widget>[
              CircleAvatar(
                radius: 26,
                backgroundColor: C.navy,
                child: Text(
                  me.initials,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(me.fullName,
                        style: const TextStyle(
                            fontSize: 16.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Pill(
                          text: me.isAdmin
                              ? T('مشرف', 'Admin')
                              : me.isDriver
                                  ? T('سائق', 'Driver')
                                  : T('راكب', 'Rider'),
                          color: C.navy,
                          small: true,
                        ),
                        const SizedBox(width: 6),
                        Stars(value: me.rating, size: 13),
                      ],
                    ),
                  ],
                ),
              ),
              ScoreBadge(score: me.commitmentScore, size: 52),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SectionTitle(T('الالتزام والتقييم', 'Commitment & rating')),
              InfoRow(
                icon: Icons.verified_user_outlined,
                label: T('درجة الالتزام', 'Commitment score'),
                value: '${me.commitmentScore}/100',
                valueColor: me.commitmentScore >= 90
                    ? C.green
                    : me.commitmentScore >= 75
                        ? C.amber
                        : C.red,
              ),
              InfoRow(
                icon: Icons.star_rounded,
                label: T('متوسط التقييم', 'Average rating'),
                value: me.ratingCount == 0
                    ? T('لسه', 'None yet')
                    : '${me.rating.toStringAsFixed(1)} (${me.ratingCount})',
                valueColor: C.amber,
              ),
              InfoRow(
                icon: Icons.info_outline,
                label: T('الإلغاء المتأخر', 'Late cancellation'),
                value: T('-٨ درجات', '-8 points'),
              ),
              InfoRow(
                icon: Icons.person_off_outlined,
                label: T('عدم الحضور', 'No show'),
                value: T('-١٥ درجة', '-15 points'),
              ),
            ],
          ),
        ),
        if (me.isDriver) ...<Widget>[
          const SizedBox(height: 12),
          SsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.badge_outlined, color: C.navy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(T('رخصة القيادة', 'Driving licence'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                    ),
                    Pill(text: _licenceLabel, color: _licenceColor),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  T('الرخصة بتتراجع من الإدارة قبل ما حسابك يبقى موثق. الملفات خاصة ومحدش غيرك وغير الإدارة يقدر يشوفها.',
                      'An admin reviews your licence before your account is verified. Files are private: only you and the admin can open them.'),
                  style: const TextStyle(fontSize: 12, color: C.muted, height: 1.5),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _uploadLicence,
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(44)),
                        icon: const Icon(Icons.upload_file, size: 18),
                        label: Text(me.licencePath.isEmpty
                            ? T('ارفع الرخصة', 'Upload licence')
                            : T('تغيير الرخصة', 'Replace licence')),
                      ),
                    ),
                    if (me.licencePath.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 10),
                      IconButton(
                        onPressed: () => _viewLicence(me.licencePath),
                        icon: const Icon(Icons.visibility_outlined),
                        tooltip: T('عرض', 'View'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        SsCard(
          // Material here so ListTile ink and background paint on top of the
          // card decoration instead of being hidden by it.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
            children: <Widget>[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: !settings.isArabic,
                onChanged: (bool v) => settings.setArabic(!v),
                title: Text(T('اللغة الإنجليزية', 'English'),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                subtitle: Text(T('التبديل بين العربي والإنجليزي', 'Switch between Arabic and English'),
                    style: const TextStyle(fontSize: 11.5, color: C.muted)),
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.logout, color: C.red),
                title: Text(T('تسجيل الخروج', 'Sign out'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700, color: C.red)),
                onTap: widget.onSignOut,
              ),
              if (widget.onExitDemo != null) ...<Widget>[
                const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.science_outlined, color: C.amber),
                  title: Text(T('إغلاق الوضع التجريبي', 'Close demo mode'),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700, color: C.amber)),
                  onTap: widget.onExitDemo,
                ),
              ],
            ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Center(child: LogoEmblem(size: 54)),
        const SizedBox(height: 6),
        const Center(child: Wordmark(size: 18)),
        const SizedBox(height: 4),
        Center(
          child: Text('SeatSwap 1.0.0',
              style: const TextStyle(fontSize: 11, color: C.muted)),
        ),
        const SizedBox(height: 10),
        Text(
          T('منصة حجز كراسي الميكروباص والباصات وباص الجامعة. الإيراد من عمولة الحجز، وترخيص الجامعات، والاشتراك الشهري للسائقين.',
              'Seat booking for microbuses, buses and the campus bus. Revenue comes from a booking commission, university licensing and a monthly driver subscription.'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, color: C.muted, height: 1.6),
        ),
      ],
    );
  }
}
