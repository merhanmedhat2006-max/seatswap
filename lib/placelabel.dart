import 'package:flutter/material.dart';

import 'placesearch.dart';

/// Names that are not places.
///
/// A direction is read by the other side of the ride: a driver cannot drive to
/// "my current location", and a rider cannot be picked up from a coordinate.
/// Anything that is not a place resolves to a real one from the map at those
/// coordinates, and when the map knows nothing there the line is dropped
/// rather than filled with a placeholder.
const Set<String> _notPlaces = <String>{
  'موقعي الحالي',
  'موقعك الحالي',
  'موقعي',
  'موقعك',
  'موقع مختار',
  'مكاني',
  'my current location',
  'my location',
  'current location',
  'here',
};

/// The place name inside [raw], or '' when there is no place in it.
String placeName(String raw) {
  String s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  // "(افتراضي)" / "(default)" is a note about where the fix came from, not
  // part of the name.
  s = s.replaceAll(RegExp(r'\s*\((افتراضي|default)\)\s*$'), '').trim();
  if (s.isEmpty) return '';
  final String low = s.toLowerCase();
  if (_notPlaces.contains(low)) return '';
  // A pair of coordinates is not a name.
  if (RegExp(r'^[-−]?\d+(\.\d+)?\s*[,،]\s*[-−]?\d+(\.\d+)?$').hasMatch(s)) return '';
  if (low.startsWith('مكان قريب من') || low.startsWith('a spot near')) return '';
  return s;
}

final Map<String, Future<String>> _byPoint = <String, Future<String>>{};

/// The place at a point, from the map: the street when it is known, otherwise
/// the neighbourhood or the town. '' when the lookup knows nothing there.
Future<String> placeFor(double? lat, double? lng) {
  if (lat == null || lng == null) return Future<String>.value('');
  final String key = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
  return _byPoint.putIfAbsent(key, () async {
    final String found = await PlaceSearch().placeNameFor(lat, lng);
    return placeName(found);
  });
}

/// The origin a direction may show: the stored name when it is a place,
/// otherwise the place at the point, otherwise ''.
Future<String> originName({String stored = '', double? lat, double? lng}) async {
  final String kept = placeName(stored);
  if (kept.isNotEmpty) return kept;
  return placeFor(lat, lng);
}

/// A direction line: "origin ← destination" when the origin has a real name,
/// otherwise the destination alone. It never shows a placeholder and never
/// waits with one on screen.
class DirectionText extends StatefulWidget {
  const DirectionText({
    super.key,
    required this.from,
    required this.to,
    this.lat,
    this.lng,
    this.style,
    this.maxLines = 1,
  });

  final String from;
  final String to;
  final double? lat;
  final double? lng;
  final TextStyle? style;
  final int? maxLines;

  @override
  State<DirectionText> createState() => _DirectionTextState();
}

class _DirectionTextState extends State<DirectionText> {
  String _origin = '';

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant DirectionText old) {
    super.didUpdateWidget(old);
    if (old.from != widget.from || old.lat != widget.lat || old.lng != widget.lng) {
      _start();
    }
  }

  void _start() {
    _origin = placeName(widget.from);
    if (_origin.isEmpty) _look();
  }

  Future<void> _look() async {
    final String found = await originName(
        stored: widget.from, lat: widget.lat, lng: widget.lng);
    if (!mounted || found.isEmpty) return;
    setState(() => _origin = found);
  }

  @override
  Widget build(BuildContext context) {
    final String dest = placeName(widget.to);
    final String line = _origin.isEmpty
        ? (dest.isEmpty ? '' : '→ $dest')
        : (dest.isEmpty ? _origin : '$_origin ← $dest');
    return Text(
      line,
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
  }
}
