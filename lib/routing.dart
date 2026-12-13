import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// A driving route between two points: the line to draw on the map, plus the
/// distance and time the router itself reported.
class RouteLine {
  RouteLine({
    required this.points,
    required this.meters,
    required this.seconds,
    required this.straight,
  });

  final List<LatLng> points;
  final double meters;
  final int seconds;

  /// True when the router could not answer and this is the straight line
  /// between the two points, with the time estimated from an average speed.
  final bool straight;

  double get km => meters / 1000;
  int get minutes => math.max(1, (seconds / 60).round());
}

/// Keyless routing from OSRM's public server (FOSSGIS-sponsored). Its usage
/// policy asks for reasonable, non-commercial use, at most one request per
/// second, and gives no uptime guarantee; the map asks it only when the other
/// party's position has actually moved, so a ride stays far below that.
class Router {
  static const String _base = 'https://router.project-osrm.org/route/v1/driving';
  static const Duration _timeout = Duration(seconds: 10);

  Future<RouteLine?> route(double fromLat, double fromLng, double toLat,
      double toLng) async {
    try {
      final Uri uri = Uri.parse(
          '$_base/$fromLng,$fromLat;$toLng,$toLat?overview=full&geometries=geojson');
      final http.Response res = await http
          .get(uri, headers: <String, String>{'Accept': 'application/json'})
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      final Map<String, dynamic> body =
          jsonDecode(res.body) as Map<String, dynamic>;
      if (body['code'] != 'Ok') return null;
      final List<dynamic> routes = (body['routes'] as List<dynamic>?) ?? <dynamic>[];
      if (routes.isEmpty) return null;
      final Map<String, dynamic> first = routes.first as Map<String, dynamic>;
      final Map<String, dynamic> geometry =
          (first['geometry'] as Map<String, dynamic>?) ?? <String, dynamic>{};
      final List<dynamic> coords =
          (geometry['coordinates'] as List<dynamic>?) ?? <dynamic>[];
      final List<LatLng> points = <LatLng>[
        for (final dynamic c in coords)
          LatLng(((c as List<dynamic>)[1] as num).toDouble(),
              (c[0] as num).toDouble()),
      ];
      if (points.length < 2) return null;
      return RouteLine(
        points: points,
        meters: (first['distance'] as num).toDouble(),
        seconds: (first['duration'] as num).round(),
        straight: false,
      );
    } catch (_) {
      // No route is a normal answer: the map falls back to the straight line
      // and says so instead of showing nothing.
      return null;
    }
  }

  /// The same route through several points: origin, the stops in order, and the
  /// destination. This is the microbus's own line.
  Future<RouteLine?> routeThrough(List<LatLng> points) async {
    if (points.length < 2) return null;
    try {
      final String path = points
          .map((LatLng p) => '${p.longitude},${p.latitude}')
          .join(';');
      final Uri uri = Uri.parse(
          '$_base/$path?overview=full&geometries=geojson&continue_straight=false');
      final http.Response res = await http
          .get(uri, headers: <String, String>{'Accept': 'application/json'})
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      final Map<String, dynamic> body =
          jsonDecode(res.body) as Map<String, dynamic>;
      if (body['code'] != 'Ok') return null;
      final List<dynamic> routes = (body['routes'] as List<dynamic>?) ?? <dynamic>[];
      if (routes.isEmpty) return null;
      final Map<String, dynamic> first = routes.first as Map<String, dynamic>;
      final Map<String, dynamic> geometry =
          (first['geometry'] as Map<String, dynamic>?) ?? <String, dynamic>{};
      final List<dynamic> coords =
          (geometry['coordinates'] as List<dynamic>?) ?? <dynamic>[];
      final List<LatLng> line = <LatLng>[
        for (final dynamic c in coords)
          LatLng(((c as List<dynamic>)[1] as num).toDouble(),
              (c[0] as num).toDouble()),
      ];
      if (line.length < 2) return null;
      return RouteLine(
        points: line,
        meters: (first['distance'] as num).toDouble(),
        seconds: (first['duration'] as num).round(),
        straight: false,
      );
    } catch (_) {
      return null;
    }
  }

  /// The fallback: the straight line between the two points, at 20 km/h, which
  /// is what a microbus does on these roads. Labelled as an estimate in the UI.
  RouteLine straight(double fromLat, double fromLng, double toLat, double toLng) {
    final double meters = distanceMeters(fromLat, fromLng, toLat, toLng);
    return RouteLine(
      points: <LatLng>[LatLng(fromLat, fromLng), LatLng(toLat, toLng)],
      meters: meters,
      seconds: (meters / 20000 * 3600).round(),
      straight: true,
    );
  }
}

double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  const double r = 6371000;
  final double dLat = (lat2 - lat1) * math.pi / 180;
  final double dLng = (lng2 - lng1) * math.pi / 180;
  final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// Turn-by-turn in whichever maps app the phone has. The leg that matters is
/// the one the person is travelling: a driver is heading to the rider, a rider
/// is heading to the pickup point.
String directionsUrl({
  required double fromLat,
  required double fromLng,
  required double toLat,
  required double toLng,
}) =>
    'https://www.google.com/maps/dir/?api=1'
    '&origin=$fromLat,$fromLng&destination=$toLat,$toLng&travelmode=driving';
