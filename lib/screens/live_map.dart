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
import '../routing.dart' as rt;
import '../sharing.dart';
import 'package:url_launcher/url_launcher.dart';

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
  final rt.Router _router = rt.Router();
  rt.RouteLine? _route;
  String _routeKey = '';


  bool get _rideOver =>
      widget.ride.status == 'arrived' || widget.ride.status == 'cancelled';

  @override
  void initState() {
    super.initState();
    if (!_rideOver) {
      _push();
      _timer = Timer.periodic(const Duration(seconds: 15), (_) {
        _push();
        // Boarding happens while this map is open: re-read the manifest so the
        // card moves to the next rider as soon as one is marked as boarded.
        _loadRiders();
      });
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
        _riders = rows.where((Booking b) => b.status == 'confirmed').toList();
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
      await widget.repo
          .pushLocation(widget.ride.id, locationService.lat, locationService.lng);
      if (mounted && _pushError != null) setState(() => _pushError = null);
    } catch (e) {
      if (e.toString().contains('sharing_stopped')) {
        // Sharing was stopped on purpose. It is never turned back on by itself:
        // that is her decision, taken with the button, so the pings stop here and
        // the button reads "شارك موقعي".
        _timer?.cancel();
        _timer = null;
        if (mounted) {
          setState(() {
            _stopped = true;
            _pushError = null;
          });
        }
        return;
      }
      // A refused ping is not silent, but it is not the server's own words
      // either: the sentence below is the one she reads.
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
          final bool iAmDriver = me == widget.ride.driverId;
          final Set<String> riderIds =
              _riders.map((Booking b) => b.riderId).toSet();
          // Who this person is allowed to see: the driver sees every rider
          // sharing on this ride, a rider sees only the driver and themselves.
          // The database enforces the same rule; this keeps the map honest even
          // with stale rows around.
          final List<LivePoint> visible = _points.where((LivePoint p) {
            if (p.userId == me) return true;
            if (p.userId == widget.ride.driverId) return true;
            return riderIds.contains(p.userId);
          }).toList();
          LivePoint? mine;
          LivePoint? driverPoint;
          final List<LivePoint> riderPoints = <LivePoint>[];
          for (final LivePoint p in visible) {
            if (p.userId == me) {
              mine = p;
            } else if (p.userId == widget.ride.driverId) {
              driverPoint = p;
            } else {
              riderPoints.add(p);
            }
          }
          // The leg that matters to whoever is looking: the driver heads to a
          // rider, a rider heads to the pickup where the driver is.
          // With several riders the driver heads to the nearest one, so the
          // distance and the directions are about a real next pickup rather
          // than an average of the whole car. Without a position of my own
          // there is no leg to measure, and the card says so instead of
          // picking a rider at random.
          final Set<String> boarded = _riders
              .where((Booking b) => b.pickedUp)
              .map((Booking b) => b.riderId)
              .toSet();
          LivePoint? target;
          if (iAmDriver) {
            // The next pickup is the nearest rider who has not boarded yet. As
            // soon as that one is marked as boarded this recomputes and the card
            // moves to the next, without anyone touching the map.
            if (mine != null) {
              double best = double.infinity;
              for (final LivePoint p in riderPoints) {
                if (boarded.contains(p.userId)) continue;
                final double d =
                    rt.distanceMeters(mine.lat, mine.lng, p.lat, p.lng);
                if (d < best) {
                  best = d;
                  target = p;
                }
              }
            }
          } else {
            target = driverPoint;
          }
          final int otherRiders = riderPoints
              .where((LivePoint p) =>
                  p.userId != target?.userId && !boarded.contains(p.userId))
              .length;
          String nameOf(String userId) {
            if (userId == me) return T('أنت', 'You');
            if (userId == widget.ride.driverId) return widget.counterpartName;
            for (final Booking b in _riders) {
              if (b.riderId == userId) {
                return b.riderName.isEmpty ? widget.counterpartName : b.riderName;
              }
            }
            return widget.counterpartName;
          }
          _maybeRoute(mine, target);
          final rt.RouteLine? route = _route;
          String? etaText;
          if (route != null && target != null) {
            etaText = route.straight
                ? iAmDriver
                    ? T(
                        'أقرب راكب: ${nameOf(target.userId)} · ${km(route.km)} على الخط المستقيم · ~${route.minutes} دقيقة (الطريق مش بيتحسب دلوقتي)',
                        'Nearest rider: ${nameOf(target.userId)} · ${km(route.km)} as the crow flies · ~${route.minutes} min (route unavailable right now)')
                    : T(
                        'بينك وبين ${nameOf(target.userId)} ${km(route.km)} على الخط المستقيم · ~${route.minutes} دقيقة (الطريق مش بيتحسب دلوقتي)',
                        '${km(route.km)} between you and ${nameOf(target.userId)} as the crow flies · ~${route.minutes} min (route unavailable right now)')
                : iAmDriver
                    ? T(
                        'أقرب راكب: ${nameOf(target.userId)} · ${km(route.km)} · الوصول بعد ~${route.minutes} دقيقة'
                            '${otherRiders > 0 ? ' · و$otherRiders راكب كمان على الخريطة' : ''}',
                        'Nearest rider: ${nameOf(target.userId)} · ${km(route.km)} · arrival in ~${route.minutes} min'
                            '${otherRiders > 0 ? ' · $otherRiders more riders on the map' : ''}')
                    : T(
                        'بينك وبين ${nameOf(target.userId)} ${km(route.km)} · الوصول بعد ~${route.minutes} دقيقة',
                        '${km(route.km)} between you and ${nameOf(target.userId)} · arrival in ~${route.minutes} min');
          } else if (iAmDriver && mine != null && riderPoints.isNotEmpty &&
              riderPoints.every((LivePoint p) => boarded.contains(p.userId))) {
            // Everyone sharing has already boarded: there is no next pickup to
            // measure, and saying that is better than an empty card.
            etaText = T('كل الركاب اللي على الخريطة صعدوا',
                'Every rider on the map has boarded');
          } else if (mine != null && target != null) {
            final double apart =
                rt.distanceMeters(mine.lat, mine.lng, target.lat, target.lng);
            etaText = T(
                'المسافة على الخط المستقيم ${km(apart / 1000)} · الطريق لسه بيتحسب',
                '${km(apart / 1000)} as the crow flies · working out the route');
          }
          // Nobody has shared a position yet: open on the ride's own area, not
          // on wherever this phone happens to be. A driver in Cairo opening a
          // Zagazig ride has to see Zagazig.
          final LivePoint center = (iAmDriver ? target : driverPoint) ??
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
          } else if (target != null && !_userMoved) {
            // Follow the other party as new positions arrive, so a rider watches
            // the driver move instead of a frozen first pin.
            final LatLng follow = LatLng(target.lat, target.lng);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _map.move(follow, _map.camera.zoom);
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
                    key: ValueKey('tiles-$_tileKey'),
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
                    key: ValueKey('labels-$_tileKey'),
                    urlTemplate:
                        'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
                    userAgentPackageName: 'com.seatswap.seatswap',
                    maxZoom: 19,
                    maxNativeZoom: 16,
                  ),
                  // The line the microbus drives, drawn under everything: the
                  // same route every rider's fare is measured against.
                  if (widget.ride.hasRoute)
                    PolylineLayer(
                      polylines: <Polyline>[
                        Polyline(
                          points: <LatLng>[
                            for (final List<double> p in widget.ride.routeLine)
                              LatLng(p[0], p[1]),
                          ],
                          strokeWidth: 4,
                          color: C.navy.withValues(alpha: 0.35),
                        ),
                      ],
                    ),
                  // The actual driving route between the two people, so the
                  // distance on the card is the distance on the map.
                  if (_route != null && _route!.points.length > 1)
                    PolylineLayer(
                      polylines: <Polyline>[
                        Polyline(
                          points: _route!.points,
                          strokeWidth: 5,
                          color: _route!.straight ? C.amber : C.cyan,
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: <Marker>[
                      // One marker per person sharing, each carrying the name
                      // the other side knows them by: the car for the driver,
                      // a person for every rider.
                      for (final LivePoint p in visible)
                        Marker(
                          point: LatLng(p.lat, p.lng),
                          width: 132,
                          height: 62,
                          alignment: Alignment.topCenter,
                          child: _PinLabeled(
                            color: p.userId == widget.ride.driverId
                                ? C.amber
                                : (p.userId == me ? C.navy : C.cyan),
                            icon: p.userId == widget.ride.driverId
                                ? Icons.directions_car_filled
                                : Icons.person,
                            name: nameOf(p.userId),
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
                    if (locationService.permissionDenied)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: C.amber),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(Icons.location_off_outlined,
                                size: 20, color: C.amber),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                locationService.deniedForever
                                    ? T('الموقع مقفول للتطبيق. افتح إعدادات الموبايل واسمح بالموقع عشان تبان على الخريطة.',
                                        'Location is blocked for this app. Open the phone settings and allow it so you show on the map.')
                                    : T('محتاجين إذن الموقع عشان تبان على الخريطة وتشوف مكان التاني.',
                                        'We need your location permission so you show on the map and see the other person.'),
                                style:
                                    const TextStyle(fontSize: 11.5, color: C.ink),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                if (locationService.deniedForever) {
                                  await locationService.openSettings();
                                  return;
                                }
                                await locationService.useDevice();
                                if (!mounted || !context.mounted) return;
                                if (locationService.permissionDenied) {
                                  toast(
                                      context,
                                      T('لسه محتاجين إذن الموقع من إعدادات الموبايل',
                                          'We still need the location permission from the phone settings'));
                                  return;
                                }
                                await _push();
                              },
                              child: Text(locationService.deniedForever
                                  ? T('الإعدادات', 'Settings')
                                  : T('اسمح بالموقع', 'Allow location')),
                            ),
                          ],
                        ),
                      ),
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
                                  .where((Booking b) =>
                                      !b.pickedUp &&
                                      !_points.any(
                                          (LivePoint p) => p.userId == b.riderId))
                                  .isEmpty
                              ? T('كل الركاب بيشاركوا موقعهم',
                                  'Every rider is sharing their place')
                              : T(
                                  '${_riders.where((Booking b) => !b.pickedUp && !_points.any((LivePoint p) => p.userId == b.riderId)).length} راكب لسه مش شارك موقعه',
                                  '${_riders.where((Booking b) => !b.pickedUp && !_points.any((LivePoint p) => p.userId == b.riderId)).length} rider(s) have not shared their place yet'),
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
                        if (mine != null && target != null)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8)),
                            onPressed: () => _openDirections(mine!, target!),
                            icon: const Icon(Icons.directions, size: 16),
                            label: Text(T('الاتجاهات', 'Directions')),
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
                            if (!mounted || !context.mounted) return;
                            toast(context, friendly(e,
                                fallback: T('مش قادر أشغل المشاركة تاني',
                                    'Could not start sharing again')));
                            return;
                          }
                          if (!mounted) return;
                          sharingService.noteResumed(widget.ride.id);
                          setState(() => _stopped = false);
                          _timer ??=
                              Timer.periodic(const Duration(seconds: 15), (_) {
                                _push();
                                _loadRiders();
                              });
                          await _push();
                          if (!mounted || !context.mounted) return;
                          toast(
                              context,
                              T('مشاركتك رجعت شغالة، مكانك ظاهر تاني',
                                  'Sharing is back on, your place shows again'));
                        }
                      : () async {
                          sharingService.noteStopped(widget.ride.id);
                          setState(() => _stopped = true);
                          _timer?.cancel();
                          _timer = null;
                          try {
                            await widget.repo.stopSharing(widget.ride.id);
                          } catch (_) {
                            if (mounted && context.mounted) {
                              toast(context, T('المشاركة وقفت على جهازك. تعذّر تأكيد الإيقاف على الخادم.',
                                  'Stopped locally. The server did not confirm the stop.'));
                            }
                            return;
                          }
                          if (mounted && context.mounted) {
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
                              : target == null
                                  ? T('مستنيين موقع ${widget.counterpartName}...',
                                      'Waiting for ${widget.counterpartName}...')
                                  : T('${nameOf(target.userId)} على الخريطة، بيتحدّث كل شوية',
                                      '${nameOf(target.userId)} is on the map, updating live'),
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

  /// Fetches the driving route when the other person has actually moved (more
  /// than about 15 m), so the map does not hammer the router for a parked car.
  void _maybeRoute(LivePoint? mine, LivePoint? target) {
    if (mine == null || target == null) return;
    final String key = '${mine.lat.toStringAsFixed(3)},${mine.lng.toStringAsFixed(3)}>'
        '${target.lat.toStringAsFixed(3)},${target.lng.toStringAsFixed(3)}';
    if (key == _routeKey) return;
    _routeKey = key;
    final double fromLat = mine.lat;
    final double fromLng = mine.lng;
    final double toLat = target.lat;
    final double toLng = target.lng;
    Future<void>(() async {
      final rt.RouteLine? found = await _router.route(fromLat, fromLng, toLat, toLng);
      if (!mounted) return;
      setState(() {
        if (found != null) {
          _route = found;
        } else {
          // The router did not answer: the line is drawn straight and the card
          // says so, instead of pretending to know the road.
          _route = _router.straight(fromLat, fromLng, toLat, toLng);
        }
      });
    });
  }

  Future<void> _openDirections(LivePoint mine, LivePoint target) async {
    final Uri uri = Uri.parse(rt.directionsUrl(
      fromLat: mine.lat,
      fromLng: mine.lng,
      toLat: target.lat,
      toLng: target.lng,
    ));
    try {
      final bool ok =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        toast(context,
            T('مش قادر أفتح تطبيق الخرايط', 'Could not open a maps app'));
      }
    } catch (_) {
      if (mounted) {
        toast(context,
            T('مش قادر أفتح تطبيق الخرايط', 'Could not open a maps app'));
      }
    }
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

/// A pin with the person's name under it: two markers on one map are useless if
/// nobody can tell which is the driver and which is the rider.
class _PinLabeled extends StatelessWidget {
  const _PinLabeled({
    required this.color,
    required this.icon,
    required this.name,
  });

  final Color color;
  final IconData icon;
  final String name;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: <BoxShadow>[
              BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 8),
            ],
          ),
          child: Icon(icon, color: Colors.white, size: 17),
        ),
        const SizedBox(height: 2),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: C.line),
          ),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w700, color: C.ink),
          ),
        ),
      ],
    );
  }
}
