import 'package:flutter/material.dart';

import '../i18n.dart';
import '../location.dart';
import '../models.dart';
import '../photos.dart';
import '../repo.dart';
import '../skeletons.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_picker.dart';
import '../errors.dart';
import '../placelabel.dart';

class RiderHome extends StatefulWidget {
  const RiderHome({super.key, required this.repo, required this.onOpenRide});

  final SeatRepo repo;
  final void Function(Ride ride) onOpenRide;

  @override
  State<RiderHome> createState() => _RiderHomeState();
}

class _RiderHomeState extends State<RiderHome> {
  List<Ride> _rides = <Ride>[];
  bool _loading = true;
  String _query = '';
  String _kind = 'all';
  double _maxKm = 25;
  double _maxPrice = 200;
  String _sort = 'distance';

  @override
  void initState() {
    super.initState();
    _load();
    // Ask once for the device fix; a refusal is handled in the UI.
    if (!locationService.asked) {
      locationService.asked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => locationService.useDevice());
    }
  }

  Future<void> _openMap() async {
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(builder: (_) => const MapPickerScreen()),
    );
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final List<Ride> rides = await widget.repo.rides();
      if (mounted) {
        setState(() {
          _rides = rides;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, friendly(e, fallback: T('مش قادر أجيب الرحلات', 'Could not load rides')));
      }
    }
  }

  List<Ride> get _filtered {
    final String q = _query.trim().toLowerCase();
    final List<Ride> out = _rides.where((Ride r) {
      // Second line of defence: a finished or cancelled ride never shows here.
      if (!r.isOpen) return false;
      if (_kind != 'all' && r.kind != _kind) return false;
      if (r.price > _maxPrice) return false;
      final double? d = r.distanceFromPoint(locationService.lat, locationService.lng);
      if (d != null && d > _maxKm) return false;
      if (q.isNotEmpty) {
        final String hay =
            '${r.fromLabel} ${r.toLabel} ${r.operatorName} ${r.driverName}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
    if (_sort == 'price') {
      out.sort((Ride a, Ride b) => a.price.compareTo(b.price));
    } else if (_sort == 'seats') {
      out.sort((Ride a, Ride b) => b.seatsLeft.compareTo(a.seatsLeft));
    } else if (_sort == 'distance') {
      out.sort((Ride a, Ride b) {
        final double da = a.distanceFromPoint(locationService.lat, locationService.lng) ?? 9999;
        final double db = b.distanceFromPoint(locationService.lat, locationService.lng) ?? 9999;
        return da.compareTo(db);
      });
    } else {
      out.sort((Ride a, Ride b) => a.departAt.compareTo(b.departAt));
    }
    return out;
  }

  Future<void> _openFilters() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, void Function(void Function()) setSheet) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                  20, 18, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(T('فلترة الرحلات', 'Filter rides'),
                            style: const TextStyle(
                                fontSize: 17, fontWeight: FontWeight.w800)),
                      ),
                      TextButton(
                        onPressed: () {
                          setSheet(() {
                            _kind = 'all';
                            _maxKm = 25;
                            _maxPrice = 200;
                            _sort = 'distance';
                          });
                          setState(() {});
                        },
                        child: Text(T('مسح', 'Reset')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(T('نوع الوسيلة', 'Vehicle'),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      _kindChip('all', T('الكل', 'All'), setSheet),
                      _kindChip('microbus', T('ميكروباص', 'Microbus'), setSheet),
                      _kindChip('bus', T('أتوبيس', 'Bus'), setSheet),
                      _kindChip('campus', T('باص الجامعة', 'Campus'), setSheet),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text('${T('أقصى مسافة', 'Max distance')}: ${_maxKm.toStringAsFixed(1)} ${T('كم', 'km')}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  Slider(
                    value: _maxKm,
                    min: 1,
                    max: 50,
                    divisions: 49,
                    activeColor: C.cyan,
                    label: '${_maxKm.toStringAsFixed(1)}',
                    onChanged: (double v) {
                      setSheet(() => _maxKm = v);
                      setState(() {});
                    },
                  ),
                  Text('${T('أقصى سعر', 'Max price')}: ${_maxPrice.toStringAsFixed(0)} ${T('ج.م', 'EGP')}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  Slider(
                    value: _maxPrice,
                    min: 0,
                    max: 200,
                    divisions: 40,
                    activeColor: C.cyan,
                    label: '${_maxPrice.toStringAsFixed(0)}',
                    onChanged: (double v) {
                      setSheet(() => _maxPrice = v);
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(T('الترتيب', 'Sort by'),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      _sortChip('distance', T('الأقرب ليك', 'Nearest'), setSheet),
                      _sortChip('time', T('الأقرب ميعاد', 'Soonest'), setSheet),
                      _sortChip('price', T('الأرخص', 'Cheapest'), setSheet),
                      _sortChip('seats', T('أكتر كراسي', 'Most seats'), setSheet),
                    ],
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(T('تم', 'Done')),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    setState(() {});
  }

  Widget _kindChip(String value, String label, void Function(void Function()) setSheet) {
    final bool on = _kind == value;
    return ChoiceChip(
      label: Text(label),
      selected: on,
      onSelected: (_) {
        setSheet(() => _kind = value);
        setState(() {});
      },
      selectedColor: C.navy.withValues(alpha: 0.12),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: on ? C.navy : C.muted,
      ),
      backgroundColor: Colors.white,
      side: BorderSide(color: on ? C.navy : C.line),
      showCheckmark: false,
    );
  }

  Widget _sortChip(String value, String label, void Function(void Function()) setSheet) {
    final bool on = _sort == value;
    return ChoiceChip(
      label: Text(label),
      selected: on,
      onSelected: (_) {
        setSheet(() => _sort = value);
        setState(() {});
      },
      selectedColor: C.cyan.withValues(alpha: 0.14),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: on ? C.cyanDeep : C.muted,
      ),
      backgroundColor: Colors.white,
      side: BorderSide(color: on ? C.cyan : C.line),
      showCheckmark: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Profile me = widget.repo.profile;
    final List<Ride> rides = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      color: C.cyan,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      T('أهلاً ${me.fullName.split(' ').first}', 'Hi ${me.fullName.split(' ').first}'),
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w800, color: C.ink),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      T('فين رايحة النهاردة؟', 'Where are you heading today?'),
                      style: const TextStyle(fontSize: 12.5, color: C.muted),
                    ),
                  ],
                ),
              ),
              ScoreBadge(score: me.commitmentScore),
            ],
          ),
          const SizedBox(height: 12),
          SsCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            onTap: _openMap,
            child: Row(
              children: <Widget>[
                Icon(locationService.isReal ? Icons.my_location : Icons.place_outlined,
                    size: 20, color: C.cyan),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        locationService.isReal
                            ? T('موقعك: ${locationService.label}',
                                'Your location: ${locationService.label}')
                            : T('بنعرض المسافات من ${locationService.label}',
                                'Distances are from ${locationService.label}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      if (locationService.permissionDenied)
                        Text(
                          T('مفيش إذن للموقع، تقدري تحدديه على الخريطة',
                              'No location permission. Pick your spot on the map'),
                          style: const TextStyle(fontSize: 11, color: C.amber),
                        ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _openMap,
                  child: Text(T('تغيير', 'Change')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            onChanged: (String v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: T('دوّري على وجهة أو خط', 'Search a destination or route'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                onPressed: _openFilters,
                icon: const Icon(Icons.tune),
                tooltip: T('فلاتر', 'Filters'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Pill(
                text: T('${rides.length} رحلة قريبة', '${rides.length} rides nearby'),
                icon: Icons.near_me_outlined,
                color: C.cyanDeep,
              ),
              const SizedBox(width: 8),
              if (_kind != 'all' || _maxKm < 10 || _maxPrice < 200)
                Pill(text: T('فلاتر مفعّلة', 'Filters on'), color: C.navy, icon: Icons.tune),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const RideListSkeleton()
          else if (rides.isEmpty)
            const EmptyState(
              icon: Icons.directions_bus_outlined,
              title: 'مفيش رحلات مطابقة',
              subtitle: 'جرّبي توسّعي المسافة أو تشيلي الفلاتر',
            )
          else
            ...rides.map((Ride r) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: RideCard(
                    repo: widget.repo,
                    ride: r,
                    distance: r.distanceFromPoint(locationService.lat, locationService.lng),
                    onTap: () => widget.onOpenRide(r),
                  ),
                )),
        ],
      ),
    );
  }
}

class RideCard extends StatelessWidget {
  const RideCard({
    super.key,
    required this.repo,
    required this.ride,
    required this.distance,
    required this.onTap,
  });

  final SeatRepo repo;
  final Ride ride;
  final double? distance;
  final VoidCallback onTap;

  IconData get _icon {
    if (ride.kind == 'microbus') return Icons.airport_shuttle_rounded;
    if (ride.kind == 'campus') return Icons.school_rounded;
    return Icons.directions_bus_filled_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return SsCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: C.navy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(_icon, color: C.navy, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    DirectionText(
                      from: ride.fromLabel,
                      to: ride.toLabel,
                      lat: ride.lat,
                      lng: ride.lng,
                      style: const TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${ride.kindLabel} · ${ride.operatorName}'
                      '${ride.plate.isEmpty ? '' : ' · ${ride.plate}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: C.muted),
                    ),
                    // The line the microbus drives, drawn small: a rider can
                    // see at a glance that this ride has a route, and how long
                    // it is, before opening it.
                    if (ride.hasRoute) ...<Widget>[
                      const SizedBox(height: 5),
                      Row(
                        children: <Widget>[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                                color: C.navy, shape: BoxShape.circle),
                          ),
                          Expanded(
                            child: Container(
                              height: 2,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              color: C.navy.withValues(alpha: 0.45),
                            ),
                          ),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                                color: C.green, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${T('خط الميكروباص', 'Route')} · ${km(ride.routeKm)}',
                            style: const TextStyle(fontSize: 10, color: C.muted),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Text(
                ride.price == 0 ? T('مجاناً', 'Free') : money(ride.price),
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w800, color: C.cyanDeep),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              _mini(Icons.schedule, '${clockTime(ride.departAt)} · ${relativeMinutes(ride.departAt)}'),
              const SizedBox(width: 12),
              _mini(Icons.event_seat_outlined,
                  ride.isFull ? T('ممتلئ', 'Full') : T('${ride.seatsLeft} فاضي', '${ride.seatsLeft} left')),
              if (distance != null) ...<Widget>[
                const SizedBox(width: 12),
                _mini(Icons.near_me_outlined, km(distance!)),
              ],
            ],
          ),
          if (ride.waitlistCount > 0) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Pill(
                  text: T('${ride.waitlistCount} في قائمة الانتظار', '${ride.waitlistCount} on the waitlist'),
                  color: C.amber,
                  icon: Icons.hourglass_bottom,
                  small: true,
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              AvatarPhoto(
                repo: repo,
                path: ride.driverAvatarPath,
                name: ride.driverName,
                size: 28,
              ),
              const SizedBox(width: 8),
              if (ride.driverVehiclePath.isNotEmpty) ...<Widget>[
                RectPhoto(
                  repo: repo,
                  path: ride.driverVehiclePath,
                  bucket: 'vehicle',
                  height: 34,
                  width: 46,
                ),
                const SizedBox(width: 8),
              ],
              if (ride.driverVerified) ...<Widget>[
                Pill(
                  text: T('مستنداته مرفوعة', 'Documents uploaded'),
                  color: C.green,
                  icon: Icons.verified,
                  small: true,
                ),
                const SizedBox(width: 6),
              ],
              Stars(value: ride.driverRating, size: 14),
              const SizedBox(width: 6),
              Text(
                ride.driverRatingCount == 0
                    ? T('سواق جديد', 'New driver')
                    : ride.driverRating.toStringAsFixed(1),
                style: const TextStyle(fontSize: 11.5, color: C.muted, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                T('التفاصيل', 'Details'),
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w800, color: C.navy),
              ),
              const Icon(Icons.chevron_left, size: 18, color: C.navy),
            ],
          ),
        ],
      ),
    );
  }

  Widget _mini(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 14, color: C.muted),
        const SizedBox(width: 4),
        Text(text, style: const TextStyle(fontSize: 11.5, color: C.muted)),
      ],
    );
  }
}
