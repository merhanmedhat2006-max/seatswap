import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import '../location.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';

/// Both parties on one map for the ride they share. Positions come from
/// Supabase Realtime; this screen only writes my own position, every 15s.
class LiveRideMapScreen extends StatefulWidget {
  const LiveRideMapScreen({
    super.key,
    required this.repo,
    required this.ride,
    required this.counterpartName,
  });

  final SeatRepo repo;
  final Ride ride;
  final String counterpartName;

  @override
  State<LiveRideMapScreen> createState() => _LiveRideMapScreenState();
}

class _LiveRideMapScreenState extends State<LiveRideMapScreen> {
  final MapController _map = MapController();
  Timer? _timer;
  List<LivePoint> _points = <LivePoint>[];
  bool _firstFix = true;

  bool get _rideOver =>
      widget.ride.status == 'arrived' || widget.ride.status == 'cancelled';

  @override
  void initState() {
    super.initState();
    if (!_rideOver) {
      _push();
      _timer = Timer.periodic(const Duration(seconds: 15), (_) => _push());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _push() async {
    if (_rideOver) return;
    if (!locationService.isReal && locationService.permissionDenied) return;
    try {
      await widget.repo
          .pushLocation(widget.ride.id, locationService.lat, locationService.lng);
    } catch (_) {
      // A failed ping is not worth interrupting the screen for.
    }
  }

  @override
  Widget build(BuildContext context) {
    final String me = widget.repo.profile.id;
    return Scaffold(
      appBar: AppBar(title: Text(T('الخريطة الحية', 'Live map'))),
      body: StreamBuilder<List<LivePoint>>(
        stream: widget.repo.locations(widget.ride.id),
        builder: (BuildContext context, AsyncSnapshot<List<LivePoint>> snapshot) {
          final List<LivePoint> all = snapshot.data ?? <LivePoint>[];
          _points = all.where((LivePoint p) => p.isFresh).toList();
          LivePoint? mine;
          LivePoint? theirs;
          for (final LivePoint p in _points) {
            if (p.userId == me) {
              mine = p;
            } else {
              theirs = p;
            }
          }
          final LivePoint center = theirs ??
              mine ??
              LivePoint(
                userId: 'me',
                lat: locationService.lat,
                lng: locationService.lng,
                updatedAt: DateTime.now(),
              );
          if (_firstFix && snapshot.hasData) {
            _firstFix = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _map.move(LatLng(center.lat, center.lng), 14);
            });
          }
          return Stack(
            children: <Widget>[
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: LatLng(center.lat, center.lng),
                  initialZoom: 14,
                ),
                children: <Widget>[
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.seatswap.seatswap',
                    maxZoom: 19,
                  ),
                  MarkerLayer(
                    markers: <Marker>[
                      if (mine != null)
                        Marker(
                          point: LatLng(mine.lat, mine.lng),
                          width: 42,
                          height: 42,
                          child: const _Pin(color: C.navy, icon: Icons.person),
                        ),
                      if (theirs != null)
                        Marker(
                          point: LatLng(theirs.lat, theirs.lng),
                          width: 42,
                          height: 42,
                          child: const _Pin(
                              color: C.cyan, icon: Icons.directions_bus_filled),
                        ),
                    ],
                  ),
                ],
              ),
              Positioned(
                bottom: 6,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  color: Colors.white70,
                  child: const Text('© OpenStreetMap',
                      style: TextStyle(fontSize: 10, color: C.muted)),
                ),
              ),
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: C.line),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.sensors, size: 18, color: C.cyan),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _rideOver
                              ? T('الرحلة خلصت، الخريطة بتتوقف هنا',
                                  'The ride has ended, the map stops here')
                              : theirs == null
                                  ? T('مستنيين موقع ${widget.counterpartName}...',
                                      'Waiting for ${widget.counterpartName}...')
                                  : T('${widget.counterpartName} بيتحرك، بيتحدّث كل شوية',
                                      '${widget.counterpartName} is moving, updating live'),
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({required this.color, required this.icon});

  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: <BoxShadow>[
          BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 8),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: 18),
    );
  }
}
