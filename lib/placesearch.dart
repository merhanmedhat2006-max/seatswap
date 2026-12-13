import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'location.dart';

/// One line in the suggestion list under a place field.
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.name,
    required this.area,
    required this.lat,
    required this.lng,
    this.isCurrent = false,
  });

  final String name;

  /// Town, district or governorate, so two places called the same thing can be
  /// told apart: "شارع الجيش · الزقازيق · الشرقية".
  final String area;
  final double lat;
  final double lng;

  /// The pinned first row: where the phone is right now.
  final bool isCurrent;

  String get line => area.isEmpty ? name : '$name · $area';
}

/// Place suggestions as the user types.
///
/// Source: Photon (photon.komoot.io), which is OpenStreetMap data with a search
/// API built for type-ahead. Keyless, Arabic-friendly (it returns the local
/// name and, when asked in Arabic, the Arabic one), and it sends
/// `Access-Control-Allow-Origin: *`, so the web build can call it.
///
/// Its own terms say: "You can use the API for your project, but please be fair
/// - extensive usage will be throttled. We do not guarantee for the
/// availability." That is acceptable at our volume (a handful of keystrokes per
/// rider), and the app degrades to plain typing when it does not answer. If the
/// app grows past a fair-use level, Photon is open source and can be self-hosted
/// without changing this file.
class PlaceSearch {
  static const Duration _timeout = Duration(seconds: 6);
  final Map<String, List<PlaceSuggestion>> _cache = <String, List<PlaceSuggestion>>{};

  /// Suggestions for [query]; two characters is enough to start.
  Future<List<PlaceSuggestion>> suggest(String query,
      {double? nearLat, double? nearLng}) async {
    final String q = query.trim();
    if (q.length < 2) return const <PlaceSuggestion>[];
    final String key = '${q.toLowerCase()}|${nearLat?.toStringAsFixed(1)}|${nearLng?.toStringAsFixed(1)}';
    final List<PlaceSuggestion>? cached = _cache[key];
    if (cached != null) return cached;

    final Map<String, String> params = <String, String>{
      'q': q,
      'limit': '8',
      'lang': 'en',
    };
    // Bias the search to where the rider is, without excluding the rest of the
    // country: the same street name exists in twenty towns.
    final double lat = nearLat ?? locationService.lat;
    final double lng = nearLng ?? locationService.lng;
    if (lat.abs() > 0.01 || lng.abs() > 0.01) {
      params['lat'] = lat.toStringAsFixed(4);
      params['lon'] = lng.toStringAsFixed(4);
      params['location_bias_scale'] = '0.2';
    }

    final List<PlaceSuggestion> out = <PlaceSuggestion>[];
    try {
      final Uri uri = Uri.https('photon.komoot.io', '/api/', params);
      final http.Response res = await http
          .get(uri, headers: <String, String>{'Accept': 'application/json'})
          .timeout(_timeout);
      if (res.statusCode == 200) {
        final Map<String, dynamic> body = jsonDecode(res.body) as Map<String, dynamic>;
        final List<dynamic> features =
            (body['features'] as List<dynamic>?) ?? <dynamic>[];
        final Set<String> seen = <String>{};
        for (final dynamic f in features) {
          final Map<String, dynamic> props =
              (f as Map<String, dynamic>)['properties'] as Map<String, dynamic>? ??
                  <String, dynamic>{};
          final Map<String, dynamic>? geom =
              f['geometry'] as Map<String, dynamic>?;
          final List<dynamic>? coords = geom?['coordinates'] as List<dynamic>?;
          if (coords == null || coords.length < 2) continue;
          final String name = (props['name'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          final String area = _area(props);
          final String dedupe = '$name|$area';
          if (seen.contains(dedupe)) continue;
          seen.add(dedupe);
          out.add(PlaceSuggestion(
            name: name,
            area: area,
            lng: (coords[0] as num).toDouble(),
            lat: (coords[1] as num).toDouble(),
          ));
        }
      }
    } catch (_) {
      // Typing still works without suggestions; that is not an error to show.
    }
    _cache[key] = out;
    return out;
  }

  String _area(Map<String, dynamic> p) {
    final List<String> parts = <String>[];
    for (final String key in <String>['district', 'city', 'county', 'state', 'country']) {
      final String v = (p[key] ?? '').toString().trim();
      if (v.isEmpty) continue;
      if (parts.contains(v)) continue;
      parts.add(v);
    }
    // Three parts is enough to tell two same-named streets apart and still fit
    // on one line under the name.
    return parts.take(3).join(' · ');
  }

  /// A real, human place name for a point: the street when the lookup knows it,
  /// otherwise the neighbourhood or the town. Empty only when nothing came
  /// back, so a caller can fall back instead of showing "موقعي الحالي" to
  /// somebody else.
  Future<String> placeNameFor(double lat, double lng) async {
    try {
      final Uri uri = Uri.https('photon.komoot.io', '/reverse/', <String, String>{
        'lat': '$lat',
        'lon': '$lng',
        'limit': '1',
        'lang': 'en',
      });
      final http.Response res = await http
          .get(uri, headers: <String, String>{'Accept': 'application/json'})
          .timeout(_timeout);
      if (res.statusCode != 200) return '';
      final Map<String, dynamic> body =
          jsonDecode(res.body) as Map<String, dynamic>;
      final List<dynamic> features =
          (body['features'] as List<dynamic>?) ?? <dynamic>[];
      if (features.isEmpty) return '';
      final Map<String, dynamic> props =
          (features.first as Map<String, dynamic>)['properties']
                  as Map<String, dynamic>? ??
              <String, dynamic>{};
      final String street = <String>[
        (props['street'] ?? '').toString().trim(),
        (props['housenumber'] ?? '').toString().trim(),
      ].where((String v) => v.isNotEmpty).join(' ');
      final String local = (props['district'] ??
              props['suburb'] ??
              props['locality'] ??
              props['neighbourhood'] ??
              '')
          .toString()
          .trim();
      final String town = (props['city'] ??
              props['town'] ??
              props['county'] ??
              '')
          .toString()
          .trim();
      final String name = street.isNotEmpty
          ? street
          : (local.isNotEmpty ? local : town);
      if (name.isEmpty) return '';
      final String area = town.isNotEmpty && town != name ? town : '';
      return area.isEmpty ? name : '$name، $area';
    } catch (_) {
      return '';
    }
  }

  /// The pinned first row: the phone's own place, named by reverse lookup.
  Future<PlaceSuggestion> currentPlace() async {
    final double lat = locationService.lat;
    final double lng = locationService.lng;
    String name = 'موقعي الحالي';
    String area = '';
    try {
      final Uri uri = Uri.https('photon.komoot.io', '/reverse/',
          <String, String>{'lat': '$lat', 'lon': '$lng', 'limit': '1', 'lang': 'en'});
      final http.Response res = await http
          .get(uri, headers: <String, String>{'Accept': 'application/json'})
          .timeout(_timeout);
      if (res.statusCode == 200) {
        final Map<String, dynamic> body = jsonDecode(res.body) as Map<String, dynamic>;
        final List<dynamic> features =
            (body['features'] as List<dynamic>?) ?? <dynamic>[];
        if (features.isNotEmpty) {
          final Map<String, dynamic> props =
              (features.first as Map<String, dynamic>)['properties']
                  as Map<String, dynamic>? ?? <String, dynamic>{};
          // The other party reads this label, so it has to be a place: the
          // street when the lookup knows it, otherwise the neighbourhood, and
          // the town underneath. Never "my current location", never coordinates.
          final String street = <String>[
            (props['street'] ?? '').toString().trim(),
            (props['housenumber'] ?? '').toString().trim(),
          ].where((String v) => v.isNotEmpty).join(' ');
          final String local = (props['district'] ??
                  props['suburb'] ??
                  props['locality'] ??
                  props['neighbourhood'] ??
                  '')
              .toString()
              .trim();
          final String place =
              (props['city'] ?? props['town'] ?? props['county'] ?? props['district'] ?? '')
                  .toString()
                  .trim();
          final String state = (props['state'] ?? '').toString().trim();
          if (street.isNotEmpty) {
            name = street;
            area = <String>[local, place, state]
                .where((String v) => v.isNotEmpty && v != street)
                .take(2)
                .join(' · ');
          } else if (local.isNotEmpty) {
            name = local;
            area = <String>[place, state]
                .where((String v) => v.isNotEmpty)
                .take(2)
                .join(' · ');
          } else if (place.isNotEmpty) {
            name = place;
            area = state;
          }
        }
      }
    } catch (_) {
      // Keep the plain label.
    }
    return PlaceSuggestion(
        name: name, area: area, lat: lat, lng: lng, isCurrent: true);
  }
}
