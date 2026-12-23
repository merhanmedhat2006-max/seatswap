import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where "near me" means right now: the device fix, a point the user picked on
/// the map, or the city centre as a labelled fallback when we have neither.
class LocationService extends ChangeNotifier {
  static const double defaultLat = 30.1361;
  static const double defaultLng = 31.6125;

  double lat = defaultLat;
  double lng = defaultLng;
  String label = 'الشروق، القاهرة';
  String source = 'default'; // gps | manual | default
  bool permissionDenied = false;
  bool deniedForever = false;
  bool busy = false;
  bool asked = false;

  bool get isReal => source == 'gps' || source == 'manual';

  Future<void> init() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final double? savedLat = prefs.getDouble('loc.lat');
    final double? savedLng = prefs.getDouble('loc.lng');
    if (savedLat != null && savedLng != null) {
      lat = savedLat;
      lng = savedLng;
      label = prefs.getString('loc.label') ?? 'موقعك';
      source = prefs.getString('loc.source') ?? 'manual';
    }
    notifyListeners();
  }

  Future<void> useDevice() async {
    busy = true;
    permissionDenied = false;
    deniedForever = false;
    notifyListeners();
    try {
      // The browser has no separate location-service switch to check, and no
      // app settings sheet to open: it asks the user directly.
      if (!kIsWeb && !await Geolocator.isLocationServiceEnabled()) {
        permissionDenied = true;
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        permissionDenied = true;
        deniedForever = permission == LocationPermission.deniedForever;
        return;
      }
      final Position position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 20),
        ),
      );
      lat = position.latitude;
      lng = position.longitude;
      source = 'gps';
      label = await describe(lat, lng) ?? 'موقعك الحالي';
      await _save();
    } catch (_) {
      permissionDenied = true;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> setManual(double newLat, double newLng) async {
    lat = newLat;
    lng = newLng;
    source = 'manual';
    label = await describe(newLat, newLng) ?? 'موقع مختار';
    await _save();
    notifyListeners();
  }

  Future<void> openSettings() async {
    if (kIsWeb) return;
    try {
      await Geolocator.openAppSettings();
    } catch (_) {
      // no settings sheet on this platform
    }
  }

  Future<String?> describe(double la, double ln) async {
    try {
      final List<Placemark> marks = await placemarkFromCoordinates(la, ln);
      if (marks.isEmpty) return null;
      final Placemark m = marks.first;
      final List<String> parts = <String>[
        m.subLocality ?? '',
        m.locality ?? '',
        m.administrativeArea ?? '',
      ].where((String s) => s.trim().isNotEmpty).toList();
      return parts.isEmpty ? null : parts.take(2).join('، ');
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('loc.lat', lat);
    await prefs.setDouble('loc.lng', lng);
    await prefs.setString('loc.label', label);
    await prefs.setString('loc.source', source);
  }
}

final LocationService locationService = LocationService();
