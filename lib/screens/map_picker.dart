import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import '../location.dart';
import '../theme.dart';
import '../widgets.dart';

/// Pick where "near me" is. Tiles come from OpenStreetMap, so there is no API
/// key and the build stays reproducible in CI.
class MapPickerScreen extends StatefulWidget {
  const MapPickerScreen({super.key});

  @override
  State<MapPickerScreen> createState() => _MapPickerScreenState();
}

class _MapPickerScreenState extends State<MapPickerScreen> {
  late LatLng _picked;
  bool _saving = false;
  String? _address;

  @override
  void initState() {
    super.initState();
    _picked = LatLng(locationService.lat, locationService.lng);
    _address = locationService.isReal ? locationService.label : null;
  }

  Future<void> _describe(LatLng point) async {
    final String? text = await locationService.describe(point.latitude, point.longitude);
    if (mounted) setState(() => _address = text);
  }

  Future<void> _confirm() async {
    setState(() => _saving = true);
    await locationService.setManual(_picked.latitude, _picked.longitude);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(T('حددي موقعك', 'Set your location'))),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Stack(
              children: <Widget>[
                FlutterMap(
                  options: MapOptions(
                    initialCenter: _picked,
                    initialZoom: 14,
                    onTap: (TapPosition position, LatLng point) {
                      setState(() {
                        _picked = point;
                        _address = null;
                      });
                      _describe(point);
                    },
                  ),
                  children: <Widget>[
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.seatswap.seatswap',
                      maxZoom: 19,
                    ),
                    MarkerLayer(
                      markers: <Marker>[
                        Marker(
                          point: _picked,
                          width: 44,
                          height: 44,
                          child: const Icon(Icons.place, color: C.red, size: 42),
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
                    child: const Text(
                      '© OpenStreetMap',
                      style: TextStyle(fontSize: 10, color: C.muted),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: FloatingActionButton.small(
                    heroTag: 'my-location',
                    backgroundColor: Colors.white,
                    foregroundColor: C.navy,
                    onPressed: () async {
                      await locationService.useDevice();
                      if (!mounted || !context.mounted) return;
                      if (locationService.permissionDenied) {
                        toast(context,
                            T('مفيش إذن للموقع، دوسي على النقطة اللي انتي فيها',
                                'No location permission. Tap your spot on the map instead'));
                        return;
                      }
                      setState(() {
                        _picked = LatLng(locationService.lat, locationService.lng);
                        _address = locationService.label;
                      });
                    },
                    child: const Icon(Icons.my_location),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            color: Colors.white,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.place_outlined, color: C.cyan),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _address ??
                            T('دوسي على الخريطة عند المكان اللي انتي فيه',
                                'Tap the map where you are'),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${_picked.latitude.toStringAsFixed(4)}, ${_picked.longitude.toStringAsFixed(4)}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 11.5, color: C.muted),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _saving ? null : _confirm,
                  icon: const Icon(Icons.check),
                  label: Text(T('اعتماد الموقع ده', 'Use this location')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
