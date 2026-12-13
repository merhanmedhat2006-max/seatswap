import 'dart:async';

import 'package:flutter/material.dart';

import 'i18n.dart';
import 'location.dart';
import 'placesearch.dart';
import 'theme.dart';
import 'placelabel.dart';

/// A text field that suggests places as the user types, like inDrive.
///
/// The first row is always the phone's own place ("موقعي الحالي"), then the
/// matches, each with its town or governorate beside it so two streets with the
/// same name can be told apart. Suggestions start at two characters.
class PlaceField extends StatefulWidget {
  const PlaceField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.onPicked,
  });

  final TextEditingController controller;

  /// The point behind the text, so a ride can store the line it drives rather
  /// than only the words on the card.
  final void Function(double lat, double lng)? onPicked;
  final String label;
  final String? hint;

  @override
  State<PlaceField> createState() => _PlaceFieldState();
}

class _PlaceFieldState extends State<PlaceField> {
  final PlaceSearch _search = PlaceSearch();
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  List<PlaceSuggestion> _matches = <PlaceSuggestion>[];
  PlaceSuggestion? _current;
  bool _open = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) {
        _openIt();
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _openIt() async {
    if (mounted) setState(() => _open = true);
    if (_current == null) {
      final PlaceSuggestion here = await _search.currentPlace();
      if (mounted) setState(() => _current = here);
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (!_open) setState(() => _open = true);
    final String q = value.trim();
    if (q.length < 2) {
      setState(() => _matches = <PlaceSuggestion>[]);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      final int seq = ++_seq;
      final List<PlaceSuggestion> found = await _search.suggest(q);
      // A slow answer for an older keystroke must not overwrite a newer one.
      if (!mounted || seq != _seq) return;
      setState(() => _matches = found);
    });
  }

  void _pick(PlaceSuggestion s) {
    // Picking the phone's own spot fills in the place the lookup found there,
    // because the other person reads this text: "الحي الأول، الشروق", never
    // "موقعي الحالي" and never a coordinate.
    final String real = placeName(s.name).isEmpty ? placeName(s.area) : placeName(s.name);
    final String area = placeName(s.area);
    String text = real;
    if (real.isEmpty) {
      // Nothing came back for the lookup: only a place the phone actually
      // resolved for its fix may stand in, and otherwise nothing does.
      text = locationService.isReal ? placeName(locationService.label) : '';
    } else if (s.isCurrent && area.isNotEmpty && area != real) {
      text = '$real، $area';
    }
    widget.controller.text = text;
    setState(() {
      _open = false;
      _matches = <PlaceSuggestion>[];
    });
    _focus.unfocus();
    widget.onPicked?.call(s.lat, s.lng);
  }

  /// The pinned row's title. It is the name that ends up in the direction, so
  /// it is the place the lookup found here; "my current location" only stands
  /// in when nothing at all came back.
  String _rowTitle(PlaceSuggestion s) {
    if (!s.isCurrent) return s.name;
    final String found = placeName(s.name);
    if (found.isNotEmpty) return found;
    final String known =
        locationService.isReal ? placeName(locationService.label) : '';
    if (known.isNotEmpty) return known;
    return T('موقعي الحالي', 'My current location');
  }

  @override
  Widget build(BuildContext context) {
    final List<PlaceSuggestion> rows = <PlaceSuggestion>[
      if (_open && _current != null) _current!,
      ..._matches,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: widget.controller,
          focusNode: _focus,
          onChanged: _onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            suffixIcon: const Icon(Icons.place_outlined, size: 18),
          ),
        ),
        if (_open && rows.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: C.line),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final PlaceSuggestion s in rows)
                  InkWell(
                    onTap: () => _pick(s),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            s.isCurrent ? Icons.my_location : Icons.place_outlined,
                            size: 16,
                            color: s.isCurrent ? C.green : C.navy,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  _rowTitle(s),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 13, fontWeight: FontWeight.w700),
                                ),
                                if (s.area.isNotEmpty)
                                  Text(
                                    s.area,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11, color: C.muted),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
