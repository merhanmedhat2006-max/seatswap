import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import '../location.dart';
import '../places.dart';
import '../models.dart';
import '../repo.dart';
import '../theme.dart';
import '../widgets.dart';
import '../errors.dart';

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
  String? _pushError;
  List<Booking> _riders = <Booking>[];
  late final Stream<List<LivePoint>> _stream =
      widget.repo.locations(widget.ride.id);
  List<LivePoint> _points = <LivePoint>[];
  bool _firstFix = true;
  /// True once the user has panned or zoomed: from then on the camera is left
  /// alone, so the map never yanks itself away from what they are looking at.
  bool _userMoved = false;
  bool _tileError = false;
  int _tileFailures = 0;
  final PlaceFinder _places = PlaceFinder();
  List<MapPlace> _labels = <MapPlace>[];
  String _labelsKey = '';
  bool _stopped = false;
  int _tileKey = 0;

  bool get _rideOver =>
      widget.ride.status == 'arrived' || widget.ride.status == 'cancelled';

  @override
  void initState() {
    super.initState();
    if (!_rideOver) {
      _push();
      _timer = Timer.periodic(const Duration(seconds: 15), (_) => _push());
    }
    _loadRiders();
    // Landmarks are fetched straight away from the ride's own area: waiting for
    // the first live position would leave the map bare for a ride where nobody
    // is sharing yet.
    _loadLabels(
      widget.ride.lat ?? locationService.lat,
      widget.ride.lng ?? locationService.lng,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// The driver needs to know who is not on the map, not just see an empty one:
  /// a rider who never opened the app has no row to show.
  Future<void> _loadRiders() async {
    if (widget.repo.profile.role != 'driver') return;
    try {
      final List<Booking> rows = await widget.repo.rideBookings(widget.ride.id);
      if (!mounted) return;
      setState(() {
        _riders = rows
            .where((Booking b) => b.status == 'confirmed' && !b.pickedUp)
            .toList();
      });
    } catch (_) {
      // the map still works without the manifest
    }
  }

  Future<void> _push() async {
    if (_rideOver || _stopped) return;
    if (locationService.permissionDenied) {
      if (mounted && _pushError == null) {
        setState(() => _pushError =
            T('محتاج إذن الموقع عشان تشارك مكانك على الخريطة',
                'Location permission is needed to share your place on the map'));
      }
      return;
    }
    try {
      try {
        await widget.repo
            .pushLocation(widget.ride.id, locationService.lat, locationService.lng);
      } catch (e) {
        // A stop from an earlier visit to this screen is not a wall: sharing is
        // turned back on and the ping goes through once more. Only a second
        // refusal is reported.
        if (!e.toString().contains('sharing_stopped')) rethrow;
        await widget.repo.resumeSharing(widget.ride.id);
        await widget.repo
            .pushLocation(widget.ride.id, locationService.lat, locationService.lng);
        if (mounted) setState(() => _stopped = false);
      }
      if (mounted && _pushError != null) setState(() => _pushError = null);
    } catch (e) {
      // A refused ping is not silent, but it is also not the server's own words:
      // the sentence below is the one she reads.
      if (e.toString().contains('sharing_stopped') && mounted) {
        setState(() => _stopped = true);
      }
      if (mounted) setState(() => _pushError = friendly(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final String me = widget.repo.profile.id;
    return Scaffold(
      appBar: AppBar(title: Text(T('الخريطة الحية', 'Live map'))),
      body: StreamBuilder<List<LivePoint>>(
        stream: _stream,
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
          String? etaText;
          if (mine != null && theirs != null) {
            final double apart =
                haversineKm(mine.lat, mine.lng, theirs.lat, theirs.lng);
            final int mins = ((apart / 20.0) * 60).round().clamp(1, 999);
            etaText = T(
                'المسافة بينكم ${km(apart)} · تقدير الوصول ~$mins دقيقة (تقدير تقريبي: خط مستقيم على سرعة متوسطة 20 كم/س)',
                '${km(apart)} apart · arrival in ~$mins min (rough estimate: straight line at 20 km/h average)');
          }
          // Nobody has shared a position yet: open on the ride's own area, not
          // on wherever this phone happens to be. A driver in Cairo opening a
          // Zagazig ride has to see Zagazig.
          final LivePoint center = theirs ??
              mine ??
              LivePoint(
                userId: 'me',
                lat: widget.ride.lat ?? locationService.lat,
                lng: widget.ride.lng ?? locationService.lng,
                updatedAt: DateTime.now(),
              );
          if (_firstFix && snapshot.hasData) {
            _firstFix = false;
            _loadLabels(center.lat, center.lng);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _map.move(LatLng(center.lat, center.lng), 15);
            });
          } else if (theirs != null && !_userMoved) {
            // Follow the other party as new positions arrive, so a rider watches
            // the driver move instead of a frozen first pin.
            final LatLng target = LatLng(theirs.lat, theirs.lng);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _map.move(target, _map.camera.zoom);
            });
          }
          return Stack(
            children: <Widget>[
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: LatLng(center.lat, center.lng),
                  initialZoom: 15,
                  onPositionChanged: (MapCamera pos, bool gesture) {
                    if (gesture) _userMoved = true;
                  },
                ),
                children: <Widget>[
                  // Esri's World Street Map: keyless raster tiles that answer
                  // app requests directly. Verified from here: a Cairo tile at
                  // zoom 12 comes back HTTP 200, image/jpeg, ~8.6 KB. Carto
                  // needed an API key (its tiles came back stamped) and OSM's
                  // own server answered with an empty placeholder here.
                  TileLayer(
                    urlTemplate:
                        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
                    userAgentPackageName: 'com.seatswap.seatswap',
                    maxZoom: 19,
                    errorTileCallback: (TileImage tile, Object error, StackTrace? st) {
                      // A tile at the edge of coverage can fail on its own. Only
                      // a run of failures means the map is not loading.
                      _tileFailures += 1;
                      if (mounted && !_tileError && _tileFailures >= 4) {
                        setState(() => _tileError = true);
                      }
                    },
                  ),
                  // District and neighbourhood names from Esri's reference
                  // service: transparent label tiles drawn over the streets, so
                  // a rider can tell El Manshia from El Saladen in a town where
                  // every street is just a number. Keyless, and drawn by the
                  // same map engine as the streets.
                  TileLayer(
                    urlTemplate:
                        'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
                    userAgentPackageName: 'com.seatswap.seatswap',
                    maxZoom: 19,
                    maxNativeZoom: 16,
                  ),
                  MarkerLayer(
                    markers: <Marker>[
                      // One marker per person sharing, not a single pin: on the
                      // driver's map every rider with a confirmed booking is
                      // its own marker.
                      for (final LivePoint p in _points)
                        Marker(
                          point: LatLng(p.lat, p.lng),
                          width: 42,
                          height: 42,
                          child: _Pin(
                            // The icon says who is who without reading a name:
                            // the driver is the car, every rider is a person.
                            color: p.userId == widget.ride.driverId
                                ? C.amber
                                : (p.userId == me ? C.navy : C.cyan),
                            icon: p.userId == widget.ride.driverId
                                ? Icons.directions_car_filled
                                : Icons.person,
                          ),
                        ),
                    ],
                  ),
                  // Recognisable places around the ride: a university, a
                  // hospital, a mall, a square, an industrial zone. Names come
                  // from Wikipedia's geo search, so they are the local names
                  // people use, not anything typed into the app.
                  if (_labels.isNotEmpty)
                    MarkerLayer(
                      markers: <Marker>[
                        for (final MapPlace p in _labels)
                          Marker(
                            point: LatLng(p.lat, p.lng),
                            width: 150,
                            height: 34,
                            // The app is Arabic and right-to-left, so the icon is
                            // drawn at the right of the label: anchor the right
                            // edge on the place itself and let the name run left.
                            alignment: Alignment.centerRight,
                            child: _PlaceLabel(place: p),
                          ),
                      ],
                    ),
                ],
              ),
              // One column for every banner the map can raise: stacked, they
              // cannot cover each other the way fixed offsets did. It starts
              // below the app bar so the first banner is not hidden behind it.
              Positioned(
                top: 64,
                left: 12,
                right: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_pushError != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: C.amber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: C.amber),
                        ),
                        child: Text(_pushError!,
                            style:
                                const TextStyle(fontSize: 11.5, color: C.ink)),
                      ),
                    if (widget.repo.profile.role == 'driver' && _riders.isNotEmpty)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: C.line),
                        ),
                        child: Text(
                          _riders
                                  .where((Booking b) => !_points.any(
                                      (LivePoint p) => p.userId == b.riderId))
                                  .isEmpty
                              ? T('كل الركاب بيشاركوا موقعهم',
                                  'Every rider is sharing their place')
                              : T(
                                  '${_riders.where((Booking b) => !_points.any((LivePoint p) => p.userId == b.riderId)).length} راكب لسه مش شارك موقعه',
                                  '${_riders.where((Booking b) => !_points.any((LivePoint p) => p.userId == b.riderId)).length} rider(s) have not shared their place yet'),
                          style: const TextStyle(fontSize: 11.5, color: C.ink),
                        ),
                      ),
                    if (_tileError)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: C.amber),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(Icons.map_outlined,
                                size: 18, color: C.amber),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                T('الخريطة مش بتحمّل. جرب تاني أو افتح الرابط في تطبيق الخرايط.',
                                    'The map is not loading. Retry, or open the location in a maps app.'),
                                style: const TextStyle(
                                    fontSize: 11.5, color: C.ink),
                              ),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                                _tileError = false;
                                _tileFailures = 0;
                                _tileKey++;
                              }),
                              child: Text(T('جرب تاني', 'Retry')),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (etaText != null)
                Positioned(
                  bottom: 30,
                  left: 12,
                  right: 96,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: C.line),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.route_outlined, size: 16, color: C.navy),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(etaText,
                              style: const TextStyle(fontSize: 11.5, color: C.ink)),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned(
                bottom: 30,
                right: 12,
                child: FloatingActionButton.extended(
                  heroTag: 'stop-sharing',
                  backgroundColor: _stopped ? C.line : C.navy,
                  foregroundColor: _stopped ? C.muted : Colors.white,
                  onPressed: _stopped
                      ? () async {
                          try {
                            await widget.repo.resumeSharing(widget.ride.id);
                          } catch (e) {
                            if (!mounted) return;
                            toast(context, friendly(e,
                                fallback: T('مش قادر أشغل المشاركة تاني',
                                    'Could not start sharing again')));
                            return;
                          }
                          if (!mounted) return;
                          setState(() => _stopped = false);
                          _timer ??=
                              Timer.periodic(const Duration(seconds: 15), (_) => _push());
                          await _push();
                          if (!mounted) return;
                          toast(
                              context,
                              T('مشاركتك رجعت شغالة، مكانك ظاهر تاني',
                                  'Sharing is back on, your place shows again'));
                        }
                      : () async {
                          setState(() => _stopped = true);
                          _timer?.cancel();
                          try {
                            await widget.repo.stopSharing(widget.ride.id);
                          } catch (_) {
                            // stopping locally still ends my sharing
                          }
                          if (mounted) {
                            toast(
                                context,
                                T('وقفت مشاركة موقعك، ومش هتظهر لحد تاني',
                                    'You stopped sharing, your place is no longer shown'));
                          }
                        },
                  icon: const Icon(Icons.directions_walk, size: 18),
                  label: Text(_stopped
                      ? T('شارك موقعي', 'Share my location')
                      : T('نزلت', 'I got off')),
                ),
              ),
              Positioned(
                bottom: 6,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  color: Colors.white70,
                  child: const Text('© Esri, HERE, Garmin, © OpenStreetMap',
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

  Future<void> _loadLabels(double lat, double lng) async {
    final String key = '${lat.toStringAsFixed(2)},${lng.toStringAsFixed(2)}';
    if (key == _labelsKey) return;
    _labelsKey = key;
    final List<MapPlace> found = await _places.near(lat, lng);
    if (!mounted) return;
    setState(() => _labels = found);
  }
}

class _PlaceLabel extends StatelessWidget {
  const _PlaceLabel({required this.place});

  final MapPlace place;

  IconData get _icon {
    switch (place.kind) {
      case 'university':
        return Icons.school_outlined;
      case 'hospital':
        return Icons.local_hospital_outlined;
      case 'mall':
        return Icons.local_mall_outlined;
      case 'square':
        return Icons.account_balance_outlined;
      case 'industrial':
        return Icons.factory_outlined;
      default:
        return Icons.place_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: C.navy,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(_icon, size: 12, color: Colors.white),
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: C.line),
            ),
            child: Text(
              place.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 9.5, fontWeight: FontWeight.w700, color: C.ink),
            ),
          ),
        ),
      ],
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
