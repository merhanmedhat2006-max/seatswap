import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import '../routing.dart' as rt;
import '../sharing_link.dart';
import '../theme.dart';
import '../widgets.dart';

/// What anyone holding the link sees, with no account: the ride's route, the
/// one position the sharer consented to publish, and how far the ride still
/// has to go. Nothing else, and it stops by itself.
class PublicTrackScreen extends StatefulWidget {
  const PublicTrackScreen({super.key, required this.token});

  final String token;

  @override
  State<PublicTrackScreen> createState() => _PublicTrackScreenState();
}

class _PublicTrackScreenState extends State<PublicTrackScreen> {
  final MapController _map = MapController();
  Timer? _timer;
  PublicRide? _ride;
  bool _loading = true;
  bool _ended = false;
  bool _noBackend = false;
  String _eta = '';
  DateTime? _lastSeen;
  bool _moved = false;

  @override
  void initState() {
    super.initState();
    _poll();
    // The server decides freshness; the page only asks again every 20 seconds.
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    PublicRide? found;
    try {
      found = await fetchPublicRide(widget.token);
    } on NoBackendException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _noBackend = true;
      });
      return;
    }
    if (!mounted) return;
    if (found == null) {
      // The link died: the ride ended, the share was revoked, or the person
      // stopped sharing. Polling stops here.
      _timer?.cancel();
      _timer = null;
      setState(() {
        _loading = false;
        _ended = true;
        _ride = null;
      });
      return;
    }
    setState(() {
      _loading = false;
      _ended = false;
      _ride = found;
      _lastSeen = DateTime.now();
    });
    final PublicRide ride = found;
    if (!_moved && ride.hasPosition) {
      _moved = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _map.move(LatLng(ride.lat!, ride.lng!), 14);
      });
    }
    await _estimate(ride);
  }

  /// The database returns no ETA, so the page computes one from the routing
  /// result and labels it as an estimate.
  Future<void> _estimate(PublicRide ride) async {
    if (!ride.hasPosition || ride.routeLine.isEmpty) {
      if (mounted) setState(() => _eta = '');
      return;
    }
    final List<double> end = ride.routeLine.last;
    final rt.RouteLine? line = await rt.Router()
        .route(ride.lat!, ride.lng!, end[0], end[1]);
    if (!mounted) return;
    setState(() {
      _eta = line == null
          ? ''
          : T('فاضل ~${line.minutes} دقيقة للوصول (تقدير)',
              '~${line.minutes} min to the destination (estimate)');
    });
  }

  String get _vehicleLabel {
    switch (_ride?.vehicleType) {
      case 'bus':
        return T('أتوبيس', 'Bus');
      case 'van':
        return T('فان', 'Van');
      case 'minibus':
        return T('ميني باص', 'Minibus');
      default:
        return T('ميكروباص', 'Microbus');
    }
  }

  @override
  Widget build(BuildContext context) {
    final PublicRide? ride = _ride;
    return Scaffold(
      appBar: AppBar(title: const BrandLockup(emblem: 26, fontSize: 18)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _noBackend
              ? _NoBackendCard()
              : _ended || ride == null
                  ? _EndedCard()
              : Column(
                  children: <Widget>[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      color: Colors.white,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              const Icon(Icons.directions_car_filled,
                                  size: 18, color: C.amber),
                              const SizedBox(width: 8),
                              Text(_vehicleLabel,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800)),
                              const Spacer(),
                              if (_lastSeen != null)
                                Text(
                                  T('آخر تحديث ${clockTime(_lastSeen!)}',
                                      'updated ${clockTime(_lastSeen!)}'),
                                  style: const TextStyle(
                                      fontSize: 10.5, color: C.muted),
                                ),
                            ],
                          ),
                          if (_eta.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(_eta,
                                style: const TextStyle(
                                    fontSize: 12.5, color: C.ink)),
                          ],
                        ],
                      ),
                    ),
                    Expanded(
                      child: FlutterMap(
                        mapController: _map,
                        options: MapOptions(
                          initialCenter: ride.hasPosition
                              ? LatLng(ride.lat!, ride.lng!)
                              : (ride.routeLine.isNotEmpty
                                  ? LatLng(ride.routeLine.first[0],
                                      ride.routeLine.first[1])
                                  : const LatLng(30.1361, 31.6125)),
                          initialZoom: 14,
                        ),
                        children: <Widget>[
                          TileLayer(
                            urlTemplate:
                                'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
                            userAgentPackageName: 'com.seatswap.seatswap',
                            maxZoom: 19,
                          ),
                          if (ride.routeLine.length > 1)
                            PolylineLayer(
                              polylines: <Polyline>[
                                Polyline(
                                  points: <LatLng>[
                                    for (final List<double> p in ride.routeLine)
                                      LatLng(p[0], p[1]),
                                  ],
                                  strokeWidth: 5,
                                  color: C.navy.withValues(alpha: 0.55),
                                ),
                              ],
                            ),
                          if (ride.hasPosition)
                            MarkerLayer(
                              markers: <Marker>[
                                Marker(
                                  point: LatLng(ride.lat!, ride.lng!),
                                  width: 44,
                                  height: 44,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: C.cyan,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: Colors.white, width: 3),
                                    ),
                                    child: const Icon(Icons.person,
                                        color: Colors.white, size: 20),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      color: Colors.white,
                      child: Text(
                        T('اللينك ده بيقف لوحده لما الرحلة تخلص، أو لو صاحب الرحلة وقف المشاركة أو لغى اللينك.',
                            'This link stops working when the ride ends, or if the person sharing stops or revokes it.'),
                        style: const TextStyle(fontSize: 11.5, color: C.muted),
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _EndedCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.link_off, size: 40, color: C.muted),
            const SizedBox(height: 10),
            Text(T('المتابعة خلصت', 'Tracking has ended'),
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              T('الرحلة خلصت أو اللينك اتلغى. لو محتاج تتابع تاني، اطلب لينك جديد.',
                  'The ride ended or the link was revoked. Ask for a new link if you need to follow again.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: C.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoBackendCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.cloud_off, size: 40, color: C.muted),
            const SizedBox(height: 10),
            Text(T('الخدمة مش متاحة', 'Service unavailable'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              T('النسخة اللي فتحتها مش متظبطة على السيرفر. جرّب تفتح اللينك تاني بعد شوية.',
                  'This build is not pointed at the server. Try the link again in a moment.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: C.muted),
            ),
          ],
        ),
      ),
    );
  }
}
