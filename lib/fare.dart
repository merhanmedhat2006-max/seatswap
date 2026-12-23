import 'dart:math' as math;

import 'i18n.dart';

/// The microbus follows one line. A pickup on that line costs the seat price;
/// a pickup off it costs the detour. The two numbers below are the same ones the
/// database holds (pickup_tolerance_km / pickup_surcharge_per_km in
/// 0012_pickup_surcharge.sql) so the preview on the phone and the fare the
/// server stores cannot disagree.
const double kPickupToleranceKm = 0.5;
const double kSurchargePerKm = 5.0;

/// What the rider is agreeing to before booking.
class Quote {
  Quote({
    required this.price,
    required this.offrouteKm,
    required this.surcharge,
    required this.total,
    required this.onRoute,
    this.fromServer = false,
  });

  final double price;
  final double offrouteKm;
  final double surcharge;
  final double total;
  final bool onRoute;

  /// True when the database answered. The local copy is the same arithmetic,
  /// used before the migration is applied or when the call fails.
  final bool fromServer;

  factory Quote.fromJson(Map<String, dynamic> m) {
    return Quote(
      price: _num(m['price']),
      offrouteKm: _num(m['offroute_km']),
      surcharge: _num(m['surcharge']),
      total: _num(m['total']),
      onRoute: m['on_route'] != false,
      fromServer: true,
    );
  }

  /// The plain fare, for a ride with no route yet.
  factory Quote.plain(double price) => Quote(
        price: price,
        offrouteKm: 0,
        surcharge: 0,
        total: price,
        onRoute: true,
      );

  static double _num(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? 0;
  }
}

/// Distance in km from a point to the ride's line, measured to the nearest
/// segment. The same measurement the server does in point_to_route_km().
double pointToRouteKm(List<List<double>> route, double lat, double lng) {
  if (route.isEmpty) return 0;
  if (route.length == 1) return _haversineKm(route.first[0], route.first[1], lat, lng);
  double best = double.infinity;
  final double metresPerDegLat = 111320.0;
  final double metresPerDegLng = 111320.0 * math.cos(lat * math.pi / 180);
  for (int i = 0; i < route.length - 1; i++) {
    final double alat = route[i][0], alng = route[i][1];
    final double blat = route[i + 1][0], blng = route[i + 1][1];
    double px = (lng - alng) * metresPerDegLng;
    double py = (lat - alat) * metresPerDegLat;
    double dx = (blng - alng) * metresPerDegLng;
    double dy = (blat - alat) * metresPerDegLat;
    double d;
    if (dx * dx + dy * dy == 0) {
      d = math.sqrt(px * px + py * py);
    } else {
      double t = (px * dx + py * dy) / (dx * dx + dy * dy);
      t = t.clamp(0.0, 1.0);
      final double ex = px - t * dx;
      final double ey = py - t * dy;
      d = math.sqrt(ex * ex + ey * ey);
    }
    if (d < best) best = d;
  }
  return best / 1000.0;
}

double _haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const double r = 6371;
  final double dLat = (lat2 - lat1) * math.pi / 180;
  final double dLon = (lng2 - lng1) * math.pi / 180;
  final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// The same quote the server would give, computed here.
Quote quoteFor({
  required double price,
  int seats = 1,
  required List<List<double>> route,
  double? pickupLat,
  double? pickupLng,
}) {
  if (route.isEmpty || pickupLat == null || pickupLng == null) {
    return Quote(price: price, offrouteKm: 0, surcharge: 0, total: price * seats, onRoute: true);
  }
  final double off = double.parse(pointToRouteKm(route, pickupLat, pickupLng).toStringAsFixed(2));
  final bool onRoute = off <= kPickupToleranceKm;
  final double chargeable = math.max(0, off - kPickupToleranceKm);
  final double surcharge = double.parse(chargeable.toStringAsFixed(2)) * kSurchargePerKm;
  final double rounded = double.parse((surcharge * seats).toStringAsFixed(2));
  return Quote(
    price: price,
    offrouteKm: double.parse(chargeable.toStringAsFixed(2)),
    surcharge: rounded,
    total: double.parse((price * seats + rounded).toStringAsFixed(2)),
    onRoute: onRoute,
  );
}

/// One line the rider reads before paying: on the line, or the detour and what
/// it adds.
String quoteLine(Quote q) {
  if (q.onRoute) {
    return T('على خط الميكروباص · ${money(q.total)}', 'On the microbus route · ${money(q.total)}');
  }
  return T(
      '+${q.offrouteKm.toStringAsFixed(1)} كم برّه الخط · +${money(q.surcharge)} · الإجمالي ${money(q.total)}',
      '+${q.offrouteKm.toStringAsFixed(1)} km off the route · +${money(q.surcharge)} · total ${money(q.total)}');
}
