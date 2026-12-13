import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../errors.dart';
import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';
import '../widgets.dart';

/// The page a rider's shared link opens.
///
/// It is public on purpose: whoever the rider sent the link to can see the
/// route, the car, the time and, while it is fresh, where the ride is. It reads
/// through one server function that returns only those fields, so the link never
/// exposes bookings, phone numbers or other riders.
class SharedRideScreen extends StatefulWidget {
  const SharedRideScreen({super.key, required this.rideId});

  final String rideId;

  @override
  State<SharedRideScreen> createState() => _SharedRideScreenState();
}

class _SharedRideScreenState extends State<SharedRideScreen> {
  Map<String, dynamic>? _ride;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // The demo has no server, so the shared page reads the demo ride instead of
    // failing: the page has to be checkable in the browser like everything else.
    if (!AppConfig.hasCredentials) {
      try {
        final List<Ride> all = await DemoRepo().rides();
        final Ride? ride = all.cast<Ride?>().firstWhere(
            (Ride? r) => r?.id == widget.rideId,
            orElse: () => null);
        if (!mounted) return;
        setState(() {
          _loading = false;
          _ride = ride == null
              ? null
              : <String, dynamic>{
                  'id': ride.id,
                  'operator': ride.operatorName,
                  'from': ride.fromLabel,
                  'to': ride.toLabel,
                  'stops': ride.stops,
                  'price': ride.price,
                  'seats_total': ride.seatsTotal,
                  'seats_taken': ride.seatsTaken,
                  'status': ride.status,
                  'driver': ride.driverName,
                  'plate': ride.plate,
                  'lat': ride.lat,
                  'lng': ride.lng,
                  'positions': <dynamic>[],
                };
          _error = _ride == null
              ? T('الرحلة دي مش موجودة', 'This ride was not found')
              : null;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = friendly(e);
        });
      }
      return;
    }
    try {
      final dynamic res = await Supabase.instance.client
          .rpc('public_ride', params: <String, dynamic>{'p_ride_id': widget.rideId});
      if (!mounted) return;
      setState(() {
        _ride = res is Map<String, dynamic>
            ? res
            : res is String
                ? jsonDecode(res) as Map<String, dynamic>
                : null;
        _loading = false;
        _error = _ride == null ? T('الرحلة دي مش موجودة', 'This ride was not found') : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendly(e,
            fallback: T('الرابط مش شغال دلوقتي', 'This link is not working right now'));
      });
    }
  }

  String _str(String key) => (_ride?[key] ?? '').toString();

  double? _num(String key) {
    final dynamic v = _ride?[key];
    if (v is num) return v.toDouble();
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(T('رحلة مشتركة', 'Shared ride'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13.5, color: C.muted)),
                  ),
                )
              : _body(),
    );
  }

  Widget _body() {
    final Map<String, dynamic> r = _ride!;
    final List<dynamic> positions = (r['positions'] as List<dynamic>?) ?? <dynamic>[];
    final List<String> stops =
        ((r['stops'] as List<dynamic>?) ?? <dynamic>[]).map((dynamic e) => '$e').toList();
    final double? lat = _num('lat');
    final double? lng = _num('lng');
    final String status = _str('status');
    final String statusLabel = status == 'arrived'
        ? T('وصلت', 'Arrived')
        : status == 'departed'
            ? T('ماشية', 'Running')
            : status == 'cancelled'
                ? T('ملغية', 'Cancelled')
                : T('مجدولة', 'Scheduled');

    return ListView(
      padding: const EdgeInsets.all(14),
      children: <Widget>[
        SsCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('${_str('from')} ← ${_str('to')}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text('${_str('operator')} · $statusLabel',
                  style: const TextStyle(fontSize: 12, color: C.muted)),
              if (stops.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text('${T('المواقف', 'Stops')}: ${stops.join(' · ')}',
                    style: const TextStyle(fontSize: 12, color: C.muted)),
              ],
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  const Icon(Icons.payments_outlined, size: 16, color: C.cyan),
                  const SizedBox(width: 6),
                  Text(money(_num('price') ?? 0),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 14),
                  const Icon(Icons.event_seat_outlined, size: 16, color: C.navy),
                  const SizedBox(width: 6),
                  Text(
                      '${(_num('seats_total') ?? 0).toInt() - (_num('seats_taken') ?? 0).toInt()} ${T('فاضي', 'free')}',
                      style: const TextStyle(fontSize: 12.5)),
                ],
              ),
              if ((_str('driver')).isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    const Icon(Icons.person_outline, size: 16, color: C.navy),
                    const SizedBox(width: 6),
                    Text(_str('driver'), style: const TextStyle(fontSize: 13)),
                    if ((_str('plate')).isNotEmpty) ...<Widget>[
                      const SizedBox(width: 10),
                      Text(_str('plate'),
                          style: const TextStyle(fontSize: 12, color: C.muted)),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (lat != null && lng != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 240,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter: LatLng(lat, lng),
                  initialZoom: 15,
                  interactionOptions:
                      const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                ),
                children: <Widget>[
                  TileLayer(
                    urlTemplate:
                        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
                    userAgentPackageName: 'com.seatswap.seatswap',
                  ),
                  MarkerLayer(
                    markers: <Marker>[
                      Marker(
                        point: LatLng(lat, lng),
                        width: 34,
                        height: 34,
                        child: const Icon(Icons.location_on, color: C.navy, size: 30),
                      ),
                      for (final dynamic p in positions)
                        if (p is Map<String, dynamic> && p['lat'] is num && p['lng'] is num)
                          Marker(
                            point: LatLng((p['lat'] as num).toDouble(),
                                (p['lng'] as num).toDouble()),
                            width: 26,
                            height: 26,
                            child: const Icon(Icons.directions_bus,
                                color: C.cyan, size: 22),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          T('اللينك ده بيوري الرحلة بس، ومش بيوري بيانات حد غير اسمها.',
              'This link shows the ride only, and no one’s details beyond the route.'),
          style: const TextStyle(fontSize: 11.5, color: C.muted),
        ),
      ],
    );
  }
}
