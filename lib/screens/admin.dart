import 'package:flutter/material.dart';

import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../skeletons.dart';
import '../theme.dart';
import '../widgets.dart';
import '../errors.dart';
import '../placelabel.dart';

/// Admin view: driver licence verification and a quick read on the network.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.repo});

  final SeatRepo repo;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  List<Profile> _drivers = <Profile>[];
  List<Ride> _rides = <Ride>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final List<Profile> drivers = await widget.repo.allDrivers();
      final List<Ride> rides = await widget.repo.rides();
      if (mounted) {
        setState(() {
          _drivers = drivers;
          _rides = rides;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, friendly(e, fallback: T('مش قادر أجيب البيانات', 'Could not load data')));
      }
    }
  }

  String _docTitle(String docType) {
    switch (docType) {
      case 'national_id':
        return T('بطاقة الرقم القومي', 'National ID');
      case 'vehicle':
        return T('صورة العربية', 'Car photo');
      default:
        return T('رخصة القيادة', 'Licence');
    }
  }

  String _docPath(Profile d, String docType) {
    switch (docType) {
      case 'national_id':
        return d.idPath;
      case 'vehicle':
        return d.vehiclePath;
      default:
        return d.licencePath;
    }
  }

  String _docStatus(Profile d, String docType) {
    switch (docType) {
      case 'national_id':
        return d.idStatus;
      case 'vehicle':
        return d.vehicleStatus;
      default:
        return d.licenceStatus;
    }
  }

  Future<void> _viewDocument(Profile driver, String docType) async {
    final String path = _docPath(driver, docType);
    final String bucket = docType == 'vehicle' ? 'vehicle' : 'identity';
    // The identity bucket is readable by the driver alone: an admin sees the
    // status of the ID and the licence, and can only open the car photo.
    final String? url = docType == 'vehicle'
        ? await widget.repo.signedLicenceUrl(path, bucket: bucket)
        : null;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('${driver.fullName} - ${_docTitle(docType)}'),
        content: SizedBox(
          width: 300,
          child: path.isEmpty
              ? Text(T('المستند مش مرفوع', 'This document is not uploaded'))
              : docType != 'vehicle'
                  ? Text(T(
                          'الملف نفسه متاح للسواق بس. الحالة: ${_docStatus(driver, docType)}',
                          'The file itself is visible to the driver only. Status: ${_docStatus(driver, docType)}'))
              : url == null
                  ? Text(T('مش قادر أفتح الملف', 'Could not open the file'))
                  : Image.network(
                      url,
                      fit: BoxFit.contain,
                      errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
                          Text(T('مش قادر أعرض الصورة', 'Could not load the image')),
                    ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(T('إغلاق', 'Close')),
          ),
          TextButton(
            onPressed: () async {
              await widget.repo.setDocumentStatus(driver.id, docType, 'rejected');
              if (!mounted || !context.mounted) return;
              Navigator.of(context).pop();
              _load();
            },
            child: Text(T('رفض', 'Reject'), style: const TextStyle(color: C.red)),
          ),
          FilledButton(
            onPressed: () async {
              await widget.repo.setDocumentStatus(driver.id, docType, 'approved');
              if (!mounted || !context.mounted) return;
              Navigator.of(context).pop();
              _load();
            },
            child: Text(T('اعتماد', 'Approve')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int pending = _drivers
        .where((Profile p) => p.licenceStatus == 'pending')
        .length;
    return RefreshIndicator(
      onRefresh: _load,
      color: C.cyan,
      child: _loading
          ? const ListSkeleton(count: 4)
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: <Widget>[
                Text(T('لوحة الإدارة', 'Admin'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: StatTile(
                        label: T('سائقين', 'Drivers'),
                        value: '${_drivers.length}',
                        icon: Icons.badge_outlined,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: StatTile(
                        label: T('رخص للمراجعة', 'Licences to review'),
                        value: '$pending',
                        icon: Icons.pending_actions,
                        color: C.amber,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: StatTile(
                        label: T('رحلات قريبة', 'Upcoming rides'),
                        value: '${_rides.length}',
                        icon: Icons.route,
                        color: C.cyanDeep,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SectionTitle(T('السائقين والرخص', 'Drivers and licences')),
                if (_drivers.isEmpty)
                  Text(T('مفيش سائقين مسجلين', 'No drivers registered'),
                      style: const TextStyle(fontSize: 12.5, color: C.muted))
                else
                  ..._drivers.map((Profile d) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SsCard(
                          child: Row(
                            children: <Widget>[
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: C.navy.withValues(alpha: 0.08),
                                child: Text(d.initials,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: C.navy)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(d.fullName,
                                        style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 2),
                                    Text(
                                      d.licencePath.isEmpty
                                          ? T('مفيش رخصة', 'No licence')
                                          : d.licencePath.split('/').last,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11, color: C.muted),
                                    ),
                                  ],
                                ),
                              ),
                              Pill(
                                text: d.verified
                                    ? T('مستنداته مرفوعة', 'Documents uploaded')
                                    : T('ناقص', 'Incomplete'),
                                color: d.verified ? C.green : C.muted,
                                small: true,
                              ),
                              PopupMenuButton<String>(
                                tooltip: T('المستندات', 'Documents'),
                                icon: const Icon(Icons.folder_open_outlined),
                                onSelected: (String docType) =>
                                    _viewDocument(d, docType),
                                itemBuilder: (BuildContext context) =>
                                    <PopupMenuEntry<String>>[
                                  for (final String docType in <String>[
                                    'national_id',
                                    'licence',
                                    'vehicle'
                                  ])
                                    PopupMenuItem<String>(
                                      value: docType,
                                      child: Text(
                                          '${_docTitle(docType)} · '
                                          '${_docStatus(d, docType).isEmpty ? T('مش مرفوع', 'not uploaded') : _docStatus(d, docType)}'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      )),
                const SizedBox(height: 18),
                SectionTitle(T('الرحلات', 'Rides')),
                ..._rides.take(8).map((Ride r) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SsCard(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  DirectionText(
                                      from: r.fromLabel,
                                      to: r.toLabel,
                                      lat: r.lat,
                                      lng: r.lng,
                                      maxLines: 1,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700)),
                                  Text(
                                    '${dateTimeLabel(r.departAt)} · ${r.driverName}',
                                    style: const TextStyle(
                                        fontSize: 11, color: C.muted),
                                  ),
                                ],
                              ),
                            ),
                            Pill(
                              text: T('${r.seatsTaken}/${r.seatsTotal}',
                                  '${r.seatsTaken}/${r.seatsTotal}'),
                              color: C.navy,
                              small: true,
                            ),
                          ],
                        ),
                      ),
                    )),
              ],
            ),
    );
  }
}
