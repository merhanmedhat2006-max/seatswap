import 'package:http/http.dart' as http;
import 'dart:convert';

import 'config.dart';

/// A share link: the secret token the server mints for one ride and one person,
/// and what a follower sees when they open it.
class RideShare {
  RideShare({required this.shareId, required this.token, this.expiresAt});

  final String shareId;
  final String token;
  final DateTime? expiresAt;

  /// The link goes in the fragment, never the query string: a fragment is not
  /// sent to any server, so the token cannot leak into a log or a referrer.
  String get url => 'https://merhanmedhat2006-max.github.io/seatswap/#t=$token';
}

class ShareState {
  ShareState({required this.shareId, this.expiresAt});
  final String shareId;
  final DateTime? expiresAt;
}

class PublicRide {
  PublicRide({
    required this.routeLine,
    required this.status,
    required this.vehicleType,
    this.lat,
    this.lng,
    this.updatedAt,
  });

  final List<List<double>> routeLine;
  final String status;
  final String vehicleType;
  final double? lat;
  final double? lng;
  final DateTime? updatedAt;

  bool get hasPosition => lat != null && lng != null;

  factory PublicRide.fromJson(Map<String, dynamic> m) {
    final dynamic line = m['route_line'];
    final List<List<double>> route = <List<double>>[];
    if (line is List) {
      for (final dynamic p in line) {
        if (p is List && p.length >= 2) {
          route.add(<double>[
            double.tryParse('${p[0]}') ?? 0,
            double.tryParse('${p[1]}') ?? 0,
          ]);
        }
      }
    }
    final Map<String, dynamic>? pos =
        m['position'] is Map ? Map<String, dynamic>.from(m['position'] as Map) : null;
    return PublicRide(
      routeLine: route,
      status: '${m['status'] ?? ''}',
      vehicleType: '${m['vehicle_type'] ?? ''}',
      lat: pos == null ? null : double.tryParse('${pos['lat']}'),
      lng: pos == null ? null : double.tryParse('${pos['lng']}'),
      updatedAt: pos == null ? null : DateTime.tryParse('${pos['updated_at']}'),
    );
  }
}

/// Reads a share link's ride. Runs with the public key only: a follower has no
/// account, so this must never need a session.
class NoBackendException implements Exception {}

Future<PublicRide?> fetchPublicRide(String token) async {
  // The build's own settings, so a page opened by a stranger who has never
  // configured anything still knows which project to ask.
  final String base =
      AppConfig.urlFromEnv.isNotEmpty ? AppConfig.urlFromEnv : AppConfig.url;
  final String key =
      AppConfig.keyFromEnv.isNotEmpty ? AppConfig.keyFromEnv : AppConfig.anonKey;
  if (base.isEmpty || key.isEmpty) throw NoBackendException();
  final Uri uri = Uri.parse('$base/rest/v1/rpc/public_shared_ride');
  final http.Response res = await http
      .post(uri,
          headers: <String, String>{
            'apikey': key,
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{'p_token': token}))
      .timeout(const Duration(seconds: 12));
  if (res.statusCode != 200) return null;
  final dynamic body = jsonDecode(res.body);
  if (body is! Map) return null;
  final Map<String, dynamic> m = Map<String, dynamic>.from(body);
  if (m.isEmpty || m['route_line'] == null && m['status'] == null) return null;
  return PublicRide.fromJson(m);
}
