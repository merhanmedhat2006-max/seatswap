import 'dart:js_interop';

@JS('__seatswapShareToken')
external JSString? get _token;

/// The token captured from the fragment before Flutter's loader rewrote the
/// address bar.
String? pageShareToken() {
  final JSString? raw = _token;
  final String? value = raw?.toDart;
  if (value == null || value.isEmpty) return null;
  return value;
}
