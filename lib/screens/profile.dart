import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../i18n.dart';
import '../photos.dart';
import '../location.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_picker.dart';
import '../errors.dart';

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
  int? _ridesDone;
  bool _busyAvatar = false;

  Future<void> _uploadAvatar() async {
    setState(() => _busyAvatar = true);
    try {
      final XFile? picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 75,
        maxWidth: 900,
      );
      if (picked == null) return;
      final Uint8List bytes = await picked.readAsBytes();
      final String name = picked.name.toLowerCase();
      final String ext = name.endsWith('.png') ? 'png' : 'jpeg';
      await widget.repo.uploadAvatar(bytes, ext);
      if (!mounted) return;
      toast(context, T('صورتك اتحدثت', 'Your photo was updated'));
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل رفع الصورة', 'Photo upload failed')));
    } finally {
      if (mounted) setState(() => _busyAvatar = false);
    }
  }


  @override
  void initState() {
    super.initState();
    _loadRideCount();
  }

  /// Counted by the database (driver_stats), not by walking a page of rides.
  Future<void> _loadRideCount() async {
    try {
      final Map<String, int> counts = await widget.repo.driverRideCounts();
      if (!mounted) return;
      setState(() => _ridesDone = counts[widget.repo.profile.id] ?? 0);
    } catch (_) {
      // the count is a nice-to-have: no row means no count, not an error
    }
  }

  String? _busyDoc;

  String _docLabel(String status) {
    switch (status) {
      case 'pending':
        return T('قيد المراجعة', 'Pending review');
      case 'approved':
        return T('مرفوعة ومعتمدة', 'Uploaded');
      case 'rejected':
        return T('مرفوضة', 'Rejected');
      default:
        return T('ناقصة', 'Not uploaded');
    }
  }

  Color _docColor(String status) {
    switch (status) {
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

  Future<void> _upload(String docType) async {
    setState(() => _busyDoc = docType);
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
      await widget.repo.uploadDocument(docType, bytes, ext);
      if (!mounted) return;
      toast(context, T('اترفع واتعتمد على طول', 'Uploaded and approved'));
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل الرفع', 'Upload failed')));
    } finally {
      if (mounted) setState(() => _busyDoc = null);
    }
  }

  Widget _docCard({
    required IconData icon,
    required String title,
    required String blurb,
    required String path,
    required String status,
    required String docType,
    required String bucket,
    required String pickLabel,
    required String replaceLabel,
  }) {
    final bool busy = _busyDoc == docType;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SsCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, color: C.navy),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w800)),
                ),
                Pill(text: _docLabel(status), color: _docColor(status)),
              ],
            ),
            const SizedBox(height: 8),
            Text(blurb,
                style: const TextStyle(fontSize: 12, color: C.muted, height: 1.5)),
            if (path.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              _LicenceThumb(repo: widget.repo, path: path, bucket: bucket),
            ],
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : () => _upload(docType),
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44)),
                    icon: busy
                        ? const SizedBox(
                            height: 16,
                            width: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.upload_file, size: 18),
                    label: Text(busy
                        ? T('بيرفع...', 'Uploading...')
                        : path.isEmpty
                            ? pickLabel
                            : replaceLabel),
                  ),
                ),
                if (path.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 10),
                  IconButton(
                    onPressed: () => _viewDoc(path, bucket),
                    icon: const Icon(Icons.visibility_outlined),
                    tooltip: T('عرض', 'View'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _viewDoc(String path, String bucket) async {
    final String? url =
        await widget.repo.signedLicenceUrl(path, bucket: bucket);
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

  /// The car is not typed over. A plate and a type belong to the car in the
  /// photo, so changing either means presenting a different car: a new photo,
  /// and the plate and type that go with it, in the same step.
  Future<void> _editVehicle(Profile me) async {
    final bool hasCar = me.plate.isNotEmpty;
    final TextEditingController plate = TextEditingController(text: me.plate);
    String type = me.vehicleType.isEmpty ? 'microbus' : me.vehicleType;
    Uint8List? photo;
    String photoExt = 'jpeg';
    String? error;

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, void Function(void Function()) setD) =>
            AlertDialog(
          title: Text(hasCar
              ? T('تغيير العربية', 'Change the car')
              : T('بيانات العربية', 'Vehicle details')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (hasCar) ...<Widget>[
                  Text(
                    T('اللوحة والنوع مش بيتعدلوا لوحدهم. لو العربية اتغيرت، ارفع صورة العربية الجديدة واكتب لوحتها ونوعها مع بعض.',
                        'The plate and type are not edited on their own. If the car changed, upload the new car photo and enter its plate and type together.'),
                    style: const TextStyle(
                        fontSize: 12, color: C.muted, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          final XFile? picked = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              imageQuality: 75,
                              maxWidth: 1800);
                          if (picked == null) return;
                          final Uint8List bytes = await picked.readAsBytes();
                          final String name = picked.name.toLowerCase();
                          setD(() {
                            photo = bytes;
                            photoExt = name.endsWith('.png') ? 'png' : 'jpeg';
                            error = null;
                          });
                        } catch (e) {
                          setD(() => error = friendly(e,
                              fallback: T('مش قادر أقرأ الصورة',
                                  'Could not read the photo')));
                        }
                      },
                      icon: Icon(photo == null
                          ? Icons.add_a_photo_outlined
                          : Icons.check_circle_outline),
                      label: Text(photo == null
                          ? T('صورة العربية الجديدة', 'New car photo')
                          : T('الصورة اتاختارت', 'Photo selected')),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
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
                        value: 'microbus',
                        label: Text(T('ميكروباص', 'Microbus'))),
                    ButtonSegment<String>(
                        value: 'bus', label: Text(T('أتوبيس', 'Bus'))),
                    ButtonSegment<String>(
                        value: 'minibus',
                        label: Text(T('ميني باص', 'Minibus'))),
                  ],
                  selected: <String>{type},
                  onSelectionChanged: (Set<String> v) =>
                      setD(() => type = v.first),
                ),
                if (error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(error!,
                      style: const TextStyle(fontSize: 12, color: C.red)),
                ],
                if (hasCar && photo == null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    T('من غير صورة العربية الجديدة مش هينفع أغير اللوحة.',
                        'Without a new car photo the plate cannot be changed.'),
                    style: const TextStyle(fontSize: 12, color: C.amber),
                  ),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(T('إلغاء', 'Cancel'))),
            FilledButton(
                onPressed: (hasCar && photo == null)
                    ? null
                    : () {
                        if (plate.text.trim().isEmpty) {
                          setD(() => error = T(
                              'رقم اللوحة مطلوب', 'The plate number is required'));
                          return;
                        }
                        Navigator.of(context).pop(true);
                      },
                child: Text(hasCar
                    ? T('احفظ العربية الجديدة', 'Save the new car')
                    : T('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      // Photo first: the new plate and type only go in once the car they
      // describe is on file.
      if (photo != null) {
        await widget.repo.uploadDocument('vehicle', photo!, photoExt);
      }
      await widget.repo.updateVehicle(plate.text.trim(), type);
      if (!mounted) return;
      setState(() {});
      toast(
          context,
          hasCar
              ? T('اتغيرت العربية', 'The car was changed')
              : T('اتحفظت بيانات العربية', 'Vehicle details saved'));
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل الحفظ', 'Could not save')));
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
          child: Row(
            children: <Widget>[
              AvatarPhoto(
                repo: widget.repo,
                path: me.avatarPath,
                name: me.fullName,
                size: 60,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(T('صورتك', 'Your photo'),
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(T('بتظهر للركاب مع رحلتك', 'Riders see it with your ride'),
                        style: const TextStyle(fontSize: 11.5, color: C.muted)),
                  ],
                ),
              ),
              TextButton(
                onPressed: _busyAvatar ? null : _uploadAvatar,
                child: Text(_busyAvatar
                    ? T('بيرفع...', 'Uploading...')
                    : me.avatarPath.isEmpty
                        ? T('ارفع صورة', 'Upload')
                        : T('تغيير', 'Change')),
              ),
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
              if (me.isDriver)
                InfoRow(
                  icon: Icons.check_circle_outline,
                  label: T('رحلات خلصتها', 'Rides completed'),
                  value: _ridesDone == null ? '—' : '$_ridesDone',
                  valueColor: C.green,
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
          Text(
            T('المستندات بتتعتمد فورًا مع الرفع. البطاقة والرخصة خاصة، وصورة العربية بيشوفها الركاب.',
                'Documents are approved as soon as you upload them. The ID and the licence stay private; riders see the car photo.'),
            style: const TextStyle(fontSize: 11.5, color: C.muted, height: 1.5),
          ),
          const SizedBox(height: 10),
          _docCard(
            icon: Icons.credit_card,
            title: T('بطاقة الرقم القومي', 'National ID card'),
            blurb: T('خاصة: مش بتظهر لحد غيرك وغير الإدارة.',
                'Private: only you and the admin can open it.'),
            path: me.idPath,
            status: me.idStatus,
            docType: 'national_id',
            bucket: 'identity',
            pickLabel: T('ارفع البطاقة', 'Upload ID'),
            replaceLabel: T('تغيير البطاقة', 'Replace ID'),
          ),
          _docCard(
            icon: Icons.badge_outlined,
            title: T('رخصة القيادة', 'Driving licence'),
            blurb: T('خاصة: مش بتظهر لحد غيرك وغير الإدارة.',
                'Private: only you and the admin can open it.'),
            path: me.licencePath,
            status: me.licenceStatus,
            docType: 'licence',
            bucket: 'identity',
            pickLabel: T('ارفع الرخصة', 'Upload licence'),
            replaceLabel: T('تغيير الرخصة', 'Replace licence'),
          ),
          _docCard(
            icon: Icons.directions_car_outlined,
            title: T('صورة العربية', 'Photo of the car'),
            blurb: T('الصورة دي بتظهر للركاب عشان يعرفوا العربية اللي يستنوها.',
                'Riders see this photo so they know which car to look for.'),
            path: me.vehiclePath,
            status: me.vehicleStatus,
            docType: 'vehicle',
            bucket: 'vehicle',
            pickLabel: T('ارفع صورة العربية', 'Upload car photo'),
            replaceLabel: T('تغيير صورة العربية', 'Replace car photo'),
          ),
          SsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.directions_car, color: C.navy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(T('العربية', 'Vehicle'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                    ),
                    TextButton(
                      onPressed: () => _editVehicle(me),
                      child: Text(me.plate.isEmpty
                          ? T('إضافة', 'Add')
                          : T('تغيير العربية', 'Change car')),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${me.plate.isEmpty ? '—' : me.plate}'
                  '${me.vehicleType.isEmpty ? '' : ' · ${vehicleLabel(me.vehicleType)}'}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                if (me.plate.isEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    T('رقم اللوحة مطلوب قبل نشر أي كراسي.',
                        'A plate number is required before you can post seats.'),
                    style: const TextStyle(fontSize: 11.5, color: C.amber),
                  ),
                ],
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
                        if (!mounted || !context.mounted) return;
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
  const _LicenceThumb({required this.repo, required this.path, this.bucket = 'identity'});

  final SeatRepo repo;
  final String path;
  final String bucket;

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
    final String? url =
        await widget.repo.signedLicenceUrl(widget.path, bucket: widget.bucket);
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
