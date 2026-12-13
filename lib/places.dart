import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A place worth showing on the map when the streets are only numbers: a
/// university, a hospital, a mall, a main square, an industrial zone, or just
/// the name of the district.
class MapPlace {
  MapPlace({
    required this.name,
    required this.lat,
    required this.lng,
    required this.kind,
    required this.meters,
    this.lang = 'ar',
  });

  final String name;
  final double lat;
  final double lng;

  /// university | hospital | mall | square | industrial | landmark
  final String kind;
  final int meters;

  /// Which Wikipedia answered: 'ar' names are the ones people here use.
  final String lang;

  String get kindKey {
    switch (kind) {
      case 'university':
        return 'جامعة';
      case 'hospital':
        return 'مستشفى';
      case 'mall':
        return 'مول';
      case 'square':
        return 'ميدان';
      case 'industrial':
        return 'منطقة صناعية';
      default:
        return 'معلم';
    }
  }
}

/// Landmarks around a point, from Wikipedia's own geo search.
///
/// Why this source: it needs no key, it answers one small JSON in well under a
/// second, and it is the only free source we found that names a university, a
/// hospital or a stadium in Arabic for an Egyptian town. Overpass (OpenStreetMap)
/// has richer data but timed out at 40s when tested, which would hang the map.
/// District names come from the Esri reference overlay on the map itself.
class PlaceFinder {
  PlaceFinder();

  static const Duration _timeout = Duration(seconds: 8);
  final Map<String, List<MapPlace>> _cache = <String, List<MapPlace>>{};

  /// Keyed on a ~1km grid so panning a little does not refetch.
  String _key(double lat, double lng) =>
      '${lat.toStringAsFixed(2)},${lng.toStringAsFixed(2)}';

  Future<List<MapPlace>> near(double lat, double lng,
      {int radius = 3000}) async {
    final String key = _key(lat, lng);
    final List<MapPlace>? cached = _cache[key];
    if (cached != null) return cached;

    final List<MapPlace> found = <MapPlace>[];
    try {
      final List<List<MapPlace>> both = await Future.wait(<Future<List<MapPlace>>>[
        _fromWiki('ar', lat, lng, radius),
        _fromWiki('en', lat, lng, radius),
      ]).timeout(_timeout, onTimeout: () => <List<MapPlace>>[]);
      found.addAll(both.expand((List<MapPlace> l) => l));
    } catch (_) {
      // The map works without landmarks; a failed lookup is not an error the
      // rider needs to see.
    }

    // One label per place. Arabic and English describe the same building a few
    // metres apart, and two labels on one pin read as a broken map, so anything
    // within 400 m of a label already kept is dropped. Arabic wins because the
    // rider is reading Arabic street names.
    final List<MapPlace> kept = <MapPlace>[];
    for (final MapPlace p in found) {
      final String name = p.name.trim();
      if (name.isEmpty) continue;
      if (name.contains('قائمة') || name.startsWith('List of')) continue;
      if (name.contains('محافظة') || name.contains('Governorate')) continue;
      bool near = false;
      for (final MapPlace k in kept) {
        final double dLat = (k.lat - p.lat).abs() * 111320;
        final double dLng = (k.lng - p.lng).abs() * 111320 * 0.86;
        if (dLat * dLat + dLng * dLng < 400 * 400) {
          near = true;
          break;
        }
      }
      if (near) continue;
      kept.add(p);
    }
    kept.sort((MapPlace a, MapPlace b) => a.meters.compareTo(b.meters));
    final List<MapPlace> trimmed = kept.take(8).toList();
    _cache[key] = trimmed;
    return trimmed;
  }

  Future<List<MapPlace>> _fromWiki(
      String lang, double lat, double lng, int radius) async {
    final Uri uri = Uri.https('$lang.wikipedia.org', '/w/api.php', <String, String>{
      'action': 'query',
      'list': 'geosearch',
      'gscoord': '$lat|$lng',
      'gsradius': '$radius',
      'gslimit': '20',
      'gsprimary': 'all',
      'format': 'json',
      'formatversion': '2',
      // Wikipedia only sends CORS headers to anonymous browser requests when
      // the caller asks for it. Without this the browser refuses the answer
      // and the map shows no landmarks at all.
      'origin': '*',
    });
    // Only simple headers: a browser cannot set User-Agent, and sending one
    // makes the request preflight, which Wikipedia answers without the CORS
    // headers, so the fetch would come back empty.
    final http.Response res =
        await http.get(uri, headers: <String, String>{'Accept': 'application/json'});
    if (res.statusCode != 200) return <MapPlace>[];
    final Map<String, dynamic> body =
        jsonDecode(res.body) as Map<String, dynamic>;
    final Map<String, dynamic>? query = body['query'] as Map<String, dynamic>?;
    final List<dynamic> rows = (query?['geosearch'] as List<dynamic>?) ?? <dynamic>[];
    final List<MapPlace> out = <MapPlace>[];
    for (final dynamic row in rows) {
      final Map<String, dynamic> m = row as Map<String, dynamic>;
      final String title = (m['title'] ?? '').toString();
      if (title.isEmpty) continue;
      // A list article is not a place.
      if (title.startsWith('قائمة') || title.startsWith('List of')) continue;
      // geosearch answers with flat lat/lon on each row (the nested
      // "coordinates" object belongs to prop=coordinates, not to this list).
      final Map<String, dynamic>? coords = m['coordinates'] as Map<String, dynamic>?;
      final double? plat = ((m['lat'] ?? coords?['lat']) as num?)?.toDouble();
      final double? plng = ((m['lon'] ?? coords?['lon']) as num?)?.toDouble();
      if (plat == null || plng == null) continue;
      out.add(MapPlace(
        name: title,
        lat: plat,
        lng: plng,
        kind: _kindOf(title),
        meters: ((m['dist'] as num?) ?? 0).round(),
        lang: lang,
      ));
    }
    return out;
  }

  String _kindOf(String title) {
    final String t = title.toLowerCase();
    const List<String> uni = <String>[
      'جامعة', 'university', 'college', 'كلية', 'institute', 'معهد'
    ];
    const List<String> hospital = <String>[
      'مستشفى', 'مستشفي', 'hospital', 'clinic', 'عيادة'
    ];
    const List<String> mall = <String>['مول', 'mall', 'city centre', 'city center'];
    const List<String> square = <String>['ميدان', 'square', 'plaza'];
    const List<String> industrial = <String>[
      'منطقة صناعية', 'industrial', 'مصنع', 'factory'
    ];
    bool has(List<String> keys) => keys.any((String k) => t.contains(k));
    if (has(uni)) return 'university';
    if (has(hospital)) return 'hospital';
    if (has(mall)) return 'mall';
    if (has(square)) return 'square';
    if (has(industrial)) return 'industrial';
    return 'landmark';
  }
}
