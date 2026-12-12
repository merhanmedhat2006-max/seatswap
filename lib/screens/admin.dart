import 'package:flutter/material.dart';

import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';
import '../widgets.dart';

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
        toast(context, T('مش قادر أجيب البيانات: $e', 'Could not load data: $e'));
      }
    }
  }

  Future<void> _viewLicence(Profile driver) async {
    final String? url = await widget.repo.signedLicenceUrl(driver.licencePath);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(driver.fullName),
        content: SizedBox(
          width: 300,
          child: driver.licencePath.isEmpty
              ? Text(T('مفيش رخصة مرفوعة', 'No licence uploaded'))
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
              await widget.repo.setLicenceStatus(driver.id, 'rejected');
              if (!mounted) return;
              Navigator.of(context).pop();
              _load();
            },
            child: Text(T('رفض', 'Reject'), style: const TextStyle(color: C.red)),
          ),
          FilledButton(
            onPressed: () async {
              await widget.repo.setLicenceStatus(driver.id, 'approved');
              if (!mounted) return;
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
          ? const Center(child: CircularProgressIndicator(color: C.cyan))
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
                                text: d.licenceStatus == 'approved'
                                    ? T('موثق', 'Verified')
                                    : d.licenceStatus == 'pending'
                                        ? T('مراجعة', 'Pending')
                                        : d.licenceStatus == 'rejected'
                                            ? T('مرفوض', 'Rejected')
                                            : T('لا يوجد', 'None'),
                                color: d.licenceStatus == 'approved'
                                    ? C.green
                                    : d.licenceStatus == 'pending'
                                        ? C.amber
                                        : C.muted,
                                small: true,
                              ),
                              if (d.licencePath.isNotEmpty)
                                IconButton(
                                  onPressed: () => _viewLicence(d),
                                  icon: const Icon(Icons.visibility_outlined),
                                  tooltip: T('عرض الرخصة', 'View licence'),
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
                                  Text('${r.fromLabel} ← ${r.toLabel}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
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
