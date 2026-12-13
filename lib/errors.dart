import 'package:flutter/foundation.dart';

import 'i18n.dart';

/// Turns any failure into a short sentence a rider can read.
///
/// A PostgrestException prints the server's own words, and those words are
/// ours, not hers: "PostgrestException(message: sharing_stopped, code: P0001)".
/// The screen shows the sentence below and the raw error goes to the log, where
/// it is useful.
String friendly(Object error, {String? fallback}) {
  final String raw = error.toString();
  debugPrint('SeatSwap error: $raw');

  if (raw.contains('sharing_stopped')) {
    return T('مشاركة موقعك متوقفة في الرحلة دي',
        'Your location sharing is stopped on this ride');
  }
  if (raw.contains('not_a_party') || raw.contains('not_a_rider')) {
    return T('مشاركة الموقع للسواق والركاب المؤكدين بس',
        'Location sharing is only for the driver and confirmed riders');
  }
  if (raw.contains('not_your_ride')) {
    return T('الرحلة دي مش بتاعتك', 'This ride is not yours');
  }
  if (raw.contains('ride_not_active') || raw.contains('ride_not_boarding')) {
    return T('الرحلة مش شغالة دلوقتي', 'This ride is not running now');
  }
  if (raw.contains('seats_below_booked')) {
    return T('مينفعش تقلل الكراسي عن المحجوز',
        'Seats cannot go below the number already booked');
  }
  if (raw.contains('ride_full') || raw.contains('no_seats')) {
    return T('الرحلة كاملة', 'The ride is full');
  }
  if (raw.contains('already_booked') || raw.contains('duplicate')) {
    return T('انت محجوز في الرحلة دي خلاص', 'You already booked this ride');
  }
  if (raw.contains('wrong_code')) {
    return T('الكود غلط', 'Wrong code');
  }
  if (raw.contains('too_many_attempts')) {
    return T('محاولات كتير غلط، استنى شوية', 'Too many wrong tries, wait a bit');
  }
  if (raw.contains('not_authenticated') || raw.contains('JWT')) {
    return T('لازم تسجل دخول تاني', 'Please sign in again');
  }
  if (raw.contains('SocketException') ||
      raw.contains('Failed host lookup') ||
      raw.contains('TimeoutException') ||
      raw.contains('ClientException') ||
      raw.contains('XMLHttpRequest')) {
    return T('النت مش شغال، جرب تاني', 'No connection, try again');
  }
  if (raw.contains('PGRST202') || raw.contains('does not exist')) {
    return T('الخدمة دي لسه مش متاحة على السيرفر',
        'This is not available on the server yet');
  }
  return fallback ?? T('حصلت مشكلة، جرب تاني', 'Something went wrong, try again');
}
