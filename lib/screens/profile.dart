import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../i18n.dart';
import '../location.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_picker.dart';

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

  Future<void> _editVehicle(Profile me) async {
    final TextEditingController plate = TextEditingController(text: me.plate);
    String type = me.vehicleType.isEmpty ? 'microbus' : me.vehicleType;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, void Function(void Function()) setD) =>
            AlertDialog(
          title: Text(T('بيانات العربية', 'Vehicle details')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: plate,
                decoration: InputDecoration(
                  labelText: T('رقم اللوحة', 'Plate number'),
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: <ButtonSegment<String>>[
                  ButtonSegment<String>(
                      value: 'microbus', label: Text(T('ميكروباص', 'Microbus'))),
                  ButtonSegment<String>(value: 'bus', label: Text(T('أتوبيس', 'Bus'))),
                  ButtonSegment<String>(
                      value: 'minibus', label: Text(T('ميني باص', 'Minibus'))),
                ],
                selected: <String>{type},
                onSelectionChanged: (Set<String> v) => setD(() => type = v.first),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(T('إلغاء', 'Cancel'))),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(T('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (plate.text.trim().isEmpty) {
      if (mounted) {
        toast(context, T('رقم اللوحة مطلوب', 'The plate number is required'));
      }
      return;
    }
    try {
      await widget.repo.updateVehicle(plate.text.trim(), type);
      if (!mounted) return;
      setState(() {});
      toast(context, T('اتحفظت بيانات العربية', 'Vehicle details saved'));
    } catch (e) {
      if (mounted) toast(context, T('فشل الحفظ: $e', 'Could not save: $e'));
    }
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
                    const Icon(Icons.directions_car_outlined, color: C.navy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(T('العربية', 'My vehicle'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                    ),
                    TextButton(
                      onPressed: () => _editVehicle(me),
                      child: Text(T('تعديل', 'Edit')),
                    ),
                  ],
                ),
                InfoRow(
                  icon: Icons.confirmation_number_outlined,
                  label: T('رقم اللوحة', 'Plate'),
                  value: me.plate.isEmpty ? T('مش متسجل', 'Not set') : me.plate,
                  valueColor: me.plate.isEmpty ? C.red : C.ink,
                ),
                InfoRow(
                  icon: Icons.category_outlined,
                  label: T('نوع العربية', 'Vehicle type'),
                  value: me.vehicleType.isEmpty
                      ? T('مش متسجل', 'Not set')
                      : vehicleLabel(me.vehicleType),
                ),
                if (me.plate.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      T('رقم اللوحة مطلوب قبل نشر أي كراسي.',
                          'A plate number is required before you can post seats.'),
                      style: const TextStyle(fontSize: 11.5, color: C.amber),
                    ),
                  ),
              ],
            ),
          ),
        ],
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
                if (me.licencePath.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  _LicenceThumb(repo: widget.repo, path: me.licencePath),
                ],
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _uploadLicence,
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(44)),
                        icon: _busy
                            ? const SizedBox(
                                height: 16,
                                width: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.upload_file, size: 18),
                        label: Text(_busy
                            ? T('بيرفع...', 'Uploading...')
                            : me.licencePath.isEmpty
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SectionTitle(T('موقعي', 'My location')),
              Row(
                children: <Widget>[
                  Icon(locationService.isReal ? Icons.my_location : Icons.place_outlined,
                      size: 18, color: C.cyan),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      locationService.isReal
                          ? locationService.label
                          : T('${locationService.label} (افتراضي)',
                              '${locationService.label} (default)'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<bool>(
                              builder: (_) => const MapPickerScreen()),
                        );
                        if (mounted) setState(() {});
                      },
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: Text(T('على الخريطة', 'On the map')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await locationService.useDevice();
                        if (!mounted) return;
                        setState(() {});
                        if (locationService.permissionDenied) {
                          toast(
                              context,
                              T('مفيش إذن للموقع، تقدري تختاري مكانك على الخريطة',
                                  'No location permission. Pick your spot on the map'));
                        }
                      },
                      icon: const Icon(Icons.gps_fixed, size: 18),
                      label: Text(T('موقعي الحالي', 'My GPS spot')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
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
      ],
    );
  }
}

/// Reads the uploaded licence back from the private bucket through a signed URL
/// (the bucket is private, so the app never holds a public link).
class _LicenceThumb extends StatefulWidget {
  const _LicenceThumb({required this.repo, required this.path});

  final SeatRepo repo;
  final String path;

  @override
  State<_LicenceThumb> createState() => _LicenceThumbState();
}

class _LicenceThumbState extends State<_LicenceThumb> {
  String? _url;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final String? url = await widget.repo.signedLicenceUrl(widget.path);
    if (mounted) {
      setState(() {
        _url = url;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox(
        height: 96,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: C.cyan)),
      );
    }
    if (_url == null) {
      return Container(
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: C.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: C.line),
        ),
        child: Text(T('الصورة مش متاحة دلوقتي', 'The image is not available right now'),
            style: const TextStyle(fontSize: 11.5, color: C.muted)),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        _url!,
        height: 150,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (BuildContext c, Object e, StackTrace? st) => Container(
          height: 96,
          alignment: Alignment.center,
          color: C.bg,
          child: Text(T('مش قادر أعرض الصورة', 'Could not load the image'),
              style: const TextStyle(fontSize: 11.5, color: C.muted)),
        ),
      ),
    );
  }
}
