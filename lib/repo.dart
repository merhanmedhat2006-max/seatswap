import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fare.dart';
import 'sharing_link.dart';
import 'routing.dart';

import 'models.dart';

/// Everything the UI needs, with two implementations: the live Supabase
/// backend and a local demo backend.
abstract class SeatRepo extends ChangeNotifier {
  bool get isDemo;

  Profile get profile;

  Future<List<Ride>> rides();

  Future<List<Booking>> myBookings();

  Future<int> waitlistCount(String rideId);

  Future<WaitlistInfo> waitlistInfo(String rideId);

  /// Stores one of the driver's documents: 'licence', 'national_id' or
  /// 'vehicle'. The row lands approved, so there is no waiting step.
  Future<void> uploadDocument(String docType, Uint8List bytes, String extension);

  /// Signed URL for a stored document. The bucket follows the document type:
  /// identity for the ID and the licence, vehicle for the car photo.
  Future<String?> signedLicenceUrl(String path, {String bucket});

  Future<List<Profile>> allDrivers();

  Future<void> setDocumentStatus(String driverId, String docType, String status);

  /// Changes seats, fare and departure time on the caller's own ride, while it
  /// is scheduled or boarding. Returns null on success, or the reason the
  /// server gave ('seats_below_booked', 'ride_not_editable', ...).
  Future<String?> updateRide({
    required String rideId,
    required int seatsTotal,
    required double price,
    required DateTime departAt,
  });

  /// Stores the caller's profile picture and points the profile at it.
  Future<void> uploadAvatar(Uint8List bytes, String extension);

  /// Completed rides per driver, counted by the database in one query.
  Future<Map<String, int>> driverRideCounts();

  /// Signed URL for a driver's car photo, or null when he has not uploaded one.
  Future<String?> signedVehicleUrl(String driverId);

  Future<void> refreshProfile();

  Future<void> updateVehicle(String plate, String vehicleType);

  Stream<List<ChatMessage>> messages(String bookingId);

  Future<void> sendMessage(String bookingId, String body);

  Stream<List<LivePoint>> locations(String rideId);

  Future<void> pushLocation(String rideId, double lat, double lng);

  /// Turns this user's own location sharing back on for the ride. A stop is
  /// remembered per ride, so a rider or driver who stopped can start again.
  Future<void> resumeSharing(String rideId);

  /// Mints the live tracking link for this ride. The consent line has already
  /// been shown when this is called; the token comes back once, here.
  Future<RideShare?> createRideShare(String rideId);

  /// The live link this person already has for the ride, if any.
  Future<ShareState?> myRideShare(String rideId);

  Future<bool> revokeRideShare(String shareId);

  Future<void> setPayment(String bookingId, String method);

  /// Books a seat with the pickup the rider chose and the total they agreed to.
  /// The server recomputes the fare; a different total comes back as
  /// reason 'fare_changed' instead of a booking at a new price.
  Future<BookResult> book(
    String rideId, {
    int seats = 1,
    double? pickupLat,
    double? pickupLng,
    String? pickupLabel,
    double? expectedAmount,
  });

  /// What this rider would pay for this ride, from the server's own arithmetic.
  /// The surcharge is per seat, so the total scales with the seat count.
  Future<Quote> quoteBooking(String rideId, double? lat, double? lng,
      {int seats = 1});

  Future<CancelOutcome> cancel(String bookingId);

  Future<void> rate(String rideId, int stars, String? comment);

  Future<List<Ride>> driverRides();

  Future<Ride> createRide({
    required String kind,
    required String from,
    required String to,
    required List<String> stops,
    required DateTime departAt,
    required double price,
    required int seatsTotal,
    required String plate,
    required String operatorName,
    double? lat,
    double? lng,
    List<List<double>>? routePoints,
  });

  Future<void> setRideStatus(String rideId, String status);

  Future<List<Booking>> rideBookings(String rideId);

  /// Confirms boarding with the rider's six-digit code. Returns null on
  /// success, or the reason the server gave ('wrong_code', 'too_many_attempts',
  /// 'ride_not_boarding', 'booking_not_boardable').
  Future<String?> markPickup(String bookingId, String code);

  /// The boarding code of my own booking, or null when it is not mine.
  Future<String?> boardingCode(String bookingId);

  /// Ends my own location sharing on this ride: my marker disappears.
  Future<void> stopSharing(String rideId);

  /// Live ride rows for rides I care about, so a status change made by the
  /// driver reaches me without a manual refresh.
  Stream<List<Ride>> rideStatus(List<String> rideIds);

  /// Every message the caller is allowed to read, as a live stream. Row level
  /// security limits this to the threads the caller is part of.
  Stream<List<ChatMessage>> allMyMessages();

  /// Unread messages per booking for the caller, for the badge on a thread.
  Future<Map<String, int>> unreadCounts();

  /// Marks the other party's messages in this thread as read.
  Future<void> markThreadRead(String bookingId);

  Future<void> markNoShow(String bookingId);

  Future<List<CampusTrip>> campusTrips();

  Future<AttendanceOutcome> setAttendance(String tripId, bool going);

  Future<void> signOut();
}

List<Map<String, dynamic>> rowsOf(dynamic data) {
  if (data is List) {
    return data
        .whereType<Object>()
        .map((Object e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }
  return <Map<String, dynamic>>[];
}

Map<String, dynamic> mapOf(dynamic data) {
  if (data is Map) return Map<String, dynamic>.from(data);
  if (data is List && data.isNotEmpty && data.first is Map) {
    return Map<String, dynamic>.from(data.first as Map);
  }
  return <String, dynamic>{};
}

// ---------------------------------------------------------------------------
// Live backend
// ---------------------------------------------------------------------------

class SupabaseRepo extends SeatRepo {
  SupabaseRepo(this.client, Profile me) : _me = me;

  final SupabaseClient client;
  Profile _me;

  @override
  bool get isDemo => false;

  @override
  Profile get profile => _me;

  // PostgREST finds two paths between rides and profiles (the driver_id foreign
  // key and the ride_locations join table added in 0003), so the embed has to
  // name the foreign key it means.
  static const String rideSelect =
      '*, driver:profiles!rides_driver_id_fkey(full_name, rating_sum, rating_count, verified, vehicle_type, avatar_path)';

  /// Reads the profile columns a ride or a booking card needs, keyed by id.
  /// Used instead of an embedded join where two relationships exist between the
  /// tables, which PostgREST refuses to resolve on its own.
  Future<Map<String, Map<String, dynamic>>> _profilesByIds(
      Iterable<String> ids) async {
    final List<String> unique =
        ids.where((String id) => id.isNotEmpty).toSet().toList();
    if (unique.isEmpty) return <String, Map<String, dynamic>>{};
    final List<Map<String, dynamic>> rows = rowsOf(await client
        .from('profiles')
        .select('id, full_name, rating_sum, rating_count, verified, vehicle_type')
        .inFilter('id', unique));
    return <String, Map<String, dynamic>>{
      for (final Map<String, dynamic> row in rows) asStr(row['id']): row,
    };
  }

  Future<void> reloadProfile() async {
    final Map<String, dynamic> row =
        mapOf(await client.from('my_profile').select().single());
    if (row.isNotEmpty) {
      _me = Profile.fromMap(row);
      notifyListeners();
    }
  }

  Future<Map<String, int>> _waitlistCounts() async {
    final List<Map<String, dynamic>> stats = rowsOf(await client.from('ride_stats').select());
    final Map<String, int> out = <String, int>{};
    for (final Map<String, dynamic> row in stats) {
      out[asStr(row['ride_id'])] = asInt(row['waitlisted_count']);
    }
    return out;
  }

  /// The car photo path per driver, in one read, for the ride cards.
  Future<Map<String, String>> _vehiclePaths(Iterable<String> driverIds) async {
    final List<String> ids = driverIds.where((String id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return <String, String>{};
    try {
      final List<Map<String, dynamic>> rows = rowsOf(await client
          .from('driver_licences')
          .select('driver_id, licence_path')
          .eq('doc_type', 'vehicle')
          .inFilter('driver_id', ids));
      return <String, String>{
        for (final Map<String, dynamic> r in rows)
          asStr(r['driver_id']): asStr(r['licence_path']),
      };
    } catch (_) {
      return <String, String>{};
    }
  }

  @override
  Future<List<Ride>> rides() async {
    final DateTime from = DateTime.now().subtract(const Duration(minutes: 45));
    final List<Map<String, dynamic>> data = rowsOf(await client
        .from('rides')
        .select(rideSelect)
        // Only rides a rider can still take. This is the query, not a filter on
        // the page, so every caller of rides() gets the same answer.
        .inFilter('status', <String>['scheduled', 'boarding'])
        .gte('depart_at', from.toUtc().toIso8601String())
        .order('depart_at', ascending: true));
    final Map<String, int> counts = await _waitlistCounts();
    final Map<String, String> vehicles = await _vehiclePaths(
        data.map((Map<String, dynamic> m) => asStr(m['driver_id'])));
    return data
        .map((Map<String, dynamic> m) => Ride.fromMap(<String, dynamic>{
              ...m,
              'waitlist_count': counts[asStr(m['id'])] ?? 0,
              'driver': <String, dynamic>{
                ...asMap(m['driver']),
                'vehicle_path': vehicles[asStr(m['driver_id'])] ?? '',
              },
            }))
        .toList();
  }

  @override
  Future<List<Booking>> myBookings() async {
    final List<Map<String, dynamic>> data = rowsOf(await client
        .from('bookings')
        .select('*, ride:rides(*)')
        .order('created_at', ascending: false));
    final Map<String, Map<String, dynamic>> drivers = await _profilesByIds(
        data.map((Map<String, dynamic> m) => asStr(asMap(m['ride'])['driver_id'])));
    for (final Map<String, dynamic> m in data) {
      if (m['ride'] is! Map) continue;
      final Map<String, dynamic> ride = asMap(m['ride']);
      final Map<String, dynamic>? driver = drivers[asStr(ride['driver_id'])];
      if (driver != null) ride['driver'] = driver;
    }
    return data.map(Booking.fromMap).toList();
  }

  @override
  Future<int> waitlistCount(String rideId) async {
    final Map<String, int> counts = await _waitlistCounts();
    return counts[rideId] ?? 0;
  }

  @override
  Future<WaitlistInfo> waitlistInfo(String rideId) async {
    final Map<String, dynamic> res = mapOf(await client.rpc('waitlist_info',
        params: <String, dynamic>{'p_ride_id': rideId}));
    return WaitlistInfo(
      count: asInt(res['count']),
      myPosition: res['my_position'] == null ? null : asInt(res['my_position']),
    );
  }

  @override
  Future<void> uploadDocument(String docType, Uint8List bytes, String extension) async {
    final String path =
        '${_me.id}/$docType-${DateTime.now().millisecondsSinceEpoch}.$extension';
    // The car photo lives in the vehicle bucket, which riders may read; the ID
    // and the licence live in identity, which only the driver and an admin can.
    final String bucket = docType == 'vehicle' ? 'vehicle' : 'identity';
    await client.storage.from(bucket).uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: extension == 'png' ? 'image/png' : 'image/jpeg',
            upsert: true,
          ),
        );
    // The licence lives in its own private table: only this driver and an
    // admin can read it. profiles carries just the public verified badge.
    // 0004 auto-approves on upload: the row is written approved and the
    // verified badge follows from the files being there.
    await client.from('driver_licences').upsert(<String, dynamic>{
      'driver_id': _me.id,
      'doc_type': docType,
      'licence_path': path,
      'status': 'approved',
      'uploaded_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'driver_id,doc_type');
    await reloadProfile();
  }

  @override
  Future<String?> signedLicenceUrl(String path, {String bucket = 'identity'}) async {
    if (path.isEmpty) return null;
    try {
      return await client.storage.from(bucket).createSignedUrl(path, 3600);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> updateRide({
    required String rideId,
    required int seatsTotal,
    required double price,
    required DateTime departAt,
  }) async {
    try {
      final Map<String, dynamic> res = mapOf(await client.rpc('driver_update_ride',
          params: <String, dynamic>{
            'p_ride_id': rideId,
            'p_seats_total': seatsTotal,
            'p_price': price,
            'p_depart_at': departAt.toUtc().toIso8601String(),
          }));
      return res['ok'] == true ? null : asStr(res['reason'], 'update_failed');
    } catch (e) {
      final String raw = e.toString();
      for (final String reason in <String>[
        'seats_below_booked',
        'seats_invalid',
        'price_invalid',
        'depart_in_past',
        'ride_not_editable',
        'not_your_ride',
      ]) {
        if (raw.contains(reason)) return reason;
      }
      return 'update_failed';
    }
  }

  @override
  Future<void> uploadAvatar(Uint8List bytes, String extension) async {
    final String path =
        '${_me.id}/avatar-${DateTime.now().millisecondsSinceEpoch}.$extension';
    await client.storage.from('avatars').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: extension == 'png' ? 'image/png' : 'image/jpeg',
            upsert: true,
          ),
        );
    await client.from('profiles').update(<String, dynamic>{
      'avatar_path': path,
    }).eq('id', _me.id);
    await reloadProfile();
  }

  @override
  Future<Map<String, int>> driverRideCounts() async {
    final List<Map<String, dynamic>> rows =
        rowsOf(await client.from('driver_stats').select());
    return <String, int>{
      for (final Map<String, dynamic> r in rows)
        asStr(r['driver_id']): asInt(r['rides_done']),
    };
  }

  @override
  Future<String?> signedVehicleUrl(String driverId) async {
    final List<Map<String, dynamic>> rows = rowsOf(await client
        .from('driver_licences')
        .select('licence_path')
        .eq('driver_id', driverId)
        .eq('doc_type', 'vehicle')
        .limit(1));
    if (rows.isEmpty) return null;
    return signedLicenceUrl(asStr(rows.first['licence_path']), bucket: 'vehicle');
  }

  @override
  Future<List<Profile>> allDrivers() async {
    final List<Map<String, dynamic>> data = rowsOf(await client
        .from('profiles')
        .select('id, full_name, role, rating_sum, rating_count, verified, created_at')
        .eq('role', 'driver')
        .order('created_at'));
    final List<Map<String, dynamic>> licences =
        rowsOf(await client.from('driver_licences').select());
    // One row per document now: fold the three into the driver's profile.
    final Map<String, Map<String, Map<String, dynamic>>> byDriver =
        <String, Map<String, Map<String, dynamic>>>{};
    for (final Map<String, dynamic> l in licences) {
      final String driverId = asStr(l['driver_id']);
      byDriver.putIfAbsent(driverId, () => <String, Map<String, dynamic>>{})[
          asStr(l['doc_type'], 'licence')] = l;
    }
    return data.map((Map<String, dynamic> row) {
      final Map<String, Map<String, dynamic>> docs =
          byDriver[asStr(row['id'])] ?? <String, Map<String, dynamic>>{};
      String pathOf(String type) {
        final Map<String, dynamic>? doc = docs[type];
        return doc == null ? '' : asStr(doc['licence_path']);
      }

      String statusOf(String type) {
        final Map<String, dynamic>? doc = docs[type];
        return doc == null ? '' : asStr(doc['status']);
      }

      return Profile.fromMap(<String, dynamic>{
        ...row,
        'licence_path': pathOf('licence'),
        'licence_status': statusOf('licence'),
        'id_path': pathOf('national_id'),
        'id_status': statusOf('national_id'),
        'vehicle_path': pathOf('vehicle'),
        'vehicle_status': statusOf('vehicle'),
      });
    }).toList();
  }

  @override
  Future<void> setDocumentStatus(String driverId, String docType, String status) async {
    await client.rpc('admin_set_document_status', params: <String, dynamic>{
      'p_driver_id': driverId,
      'p_doc_type': docType,
      'p_status': status,
    });
  }

  @override
  Future<void> refreshProfile() => reloadProfile();

  @override
  Future<void> updateVehicle(String plate, String vehicleType) async {
    await client.from('profiles').update(<String, dynamic>{
      'plate': plate,
      'vehicle_type': vehicleType,
    }).eq('id', _me.id);
    await reloadProfile();
  }

  @override
  Future<BookResult> book(
    String rideId, {
    int seats = 1,
    double? pickupLat,
    double? pickupLng,
    String? pickupLabel,
    double? expectedAmount,
  }) async {
    try {
      final Map<String, dynamic> res = mapOf(await client.rpc('book_seats',
          params: <String, dynamic>{
            'p_ride_id': rideId,
            'p_seat_count': seats,
            'p_pickup_lat': pickupLat,
            'p_pickup_lng': pickupLng,
            'p_pickup_label': pickupLabel,
            'p_expected_amount': expectedAmount,
          }));
      notifyListeners();
      return BookResult(
        status: asStr(res['status'], 'confirmed'),
        seatNo: res['seat_no'] == null ? null : asInt(res['seat_no']),
        waitlistedCount: asInt(res['waitlisted_count']),
        myPosition: res['my_position'] == null ? null : asInt(res['my_position']),
        amount: asDouble(res['amount']),
        surcharge: asDouble(res['surcharge']),
        offrouteKm: asDouble(res['offroute_km']),
        seatCount: asInt(res['seat_count'], seats),
        seatNumbers: asIntList(res['seat_numbers']),
      );
    } catch (e) {
      final String msg = e.toString();
      // The server refused the booking as asked. That is not a failure to hide:
      // the caller shows the reason and, for seats, how many are left.
      if (msg.contains('fare_changed') || msg.contains('quote_required')) {
        return BookResult(
          status: 'refused',
          reason: msg.contains('fare_changed') ? 'fare_changed' : 'quote_required',
        );
      }
      if (msg.contains('not_enough_seats')) {
        return BookResult(
          status: 'refused',
          reason: 'not_enough_seats',
          available: (e is PostgrestException ? int.tryParse('${e.details}') : null) ??
              _intFrom(msg, 'available'),
        );
      }
      rethrow;
    }
  }

  /// The remaining count arrives in the error detail; PostgrestException carries
  /// it inside the message, so it is read out of there.
  int _intFrom(String message, String key) {
    final RegExpMatch? m = RegExp('"?$key"?\\s*[:=]\\s*(\\d+)').firstMatch(message);
    return m == null ? 0 : (int.tryParse(m.group(1) ?? '') ?? 0);
  }

  @override
  Future<Quote> quoteBooking(String rideId, double? lat, double? lng,
      {int seats = 1}) async {
    try {
      final Map<String, dynamic> res = mapOf(await client.rpc('quote_seats',
          params: <String, dynamic>{
            'p_ride_id': rideId,
            'p_pickup_lat': lat,
            'p_pickup_lng': lng,
            'p_seat_count': seats,
          }));
      return Quote.fromJson(res);
    } catch (_) {
      // Before the migration is applied, or if the call fails, the map screen
      // falls back to the same arithmetic computed here.
      return Quote.plain(0);
    }
  }

  @override
  Future<CancelOutcome> cancel(String bookingId) async {
    final Map<String, dynamic> res = mapOf(await client
        .rpc('cancel_booking', params: <String, dynamic>{'p_booking_id': bookingId}));
    await reloadProfile();
    return CancelOutcome(
      seatFreed: res['seat_freed'] == true,
      promoted: res['promoted'] == true,
      late: res['late'] == true,
      waitlistedCount: asInt(res['waitlisted_count']),
    );
  }

  @override
  Future<void> rate(String rideId, int stars, String? comment) async {
    await client.rpc('rate_driver', params: <String, dynamic>{
      'p_ride_id': rideId,
      'p_stars': stars,
      'p_comment': comment,
    });
  }

  @override
  Future<List<Ride>> driverRides() async {
    final List<Map<String, dynamic>> data = rowsOf(await client
        .from('rides')
        .select(rideSelect)
        .eq('driver_id', _me.id)
        .order('depart_at', ascending: true));
    final Map<String, int> counts = await _waitlistCounts();
    return data
        .map((Map<String, dynamic> m) => Ride.fromMap(<String, dynamic>{
              ...m,
              'waitlist_count': counts[asStr(m['id'])] ?? 0,
            }))
        .toList();
  }

  @override
  Future<Ride> createRide({
    required String kind,
    required String from,
    required String to,
    required List<String> stops,
    required DateTime departAt,
    required double price,
    required int seatsTotal,
    required String plate,
    required String operatorName,
    double? lat,
    double? lng,
    List<List<double>>? routePoints,
  }) async {
    // The line the microbus drives, computed once when the ride is posted and
    // stored on the ride so every rider is measured against the same road.
    List<List<double>> line = const <List<double>>[];
    double routeKm = 0;
    if (routePoints != null && routePoints.length >= 2) {
      final RouteLine? found = await Router().routeThrough(<LatLng>[
        for (final List<double> p in routePoints) LatLng(p[0], p[1]),
      ]);
      if (found != null) {
        line = <List<double>>[
          for (final LatLng p in found.points) <double>[p.latitude, p.longitude],
        ];
        routeKm = double.parse(found.km.toStringAsFixed(2));
      } else {
        // No router answer: the straight line through the points is still a
        // usable route, and the app says it is an estimate.
        line = routePoints;
        double total = 0;
        for (int i = 0; i < routePoints.length - 1; i++) {
          total += haversineKm(routePoints[i][0], routePoints[i][1],
              routePoints[i + 1][0], routePoints[i + 1][1]);
        }
        routeKm = double.parse(total.toStringAsFixed(2));
      }
    }
    final Map<String, dynamic> row = mapOf(await client
        .from('rides')
        .insert(<String, dynamic>{
          'driver_id': _me.id,
          'kind': kind,
          'operator_name': operatorName,
          'from_label': from,
          'to_label': to,
          'stops': stops,
          'depart_at': departAt.toUtc().toIso8601String(),
          'price': price,
          'seats_total': seatsTotal,
          'seats_taken': 0,
          'plate': plate,
          'lat': lat,
          'lng': lng,
          'route_line': line.isEmpty ? null : line,
          'route_km': routeKm,
        })
        .select(rideSelect)
        .single());
    return Ride.fromMap(row);
  }

  @override
  Future<void> setRideStatus(String rideId, String status) async {
    await client.rpc('driver_set_ride_status',
        params: <String, dynamic>{'p_ride_id': rideId, 'p_status': status});
  }

  @override
  Future<List<Booking>> rideBookings(String rideId) async {
    final List<Map<String, dynamic>> data = rowsOf(await client
        .from('bookings')
        .select('*')
        .eq('ride_id', rideId)
        .order('created_at', ascending: true));
    final Map<String, Map<String, dynamic>> riders = await _profilesByIds(
        data.map((Map<String, dynamic> m) => asStr(m['rider_id'])));
    for (final Map<String, dynamic> m in data) {
      final Map<String, dynamic>? rider = riders[asStr(m['rider_id'])];
      if (rider != null) {
        m['rider'] = <String, dynamic>{'full_name': rider['full_name']};
      }
    }
    return data.map(Booking.fromMap).toList();
  }

  @override
  Future<String?> markPickup(String bookingId, String code) async {
    final Map<String, dynamic> res = mapOf(await client.rpc('driver_mark_pickup',
        params: <String, dynamic>{'p_booking_id': bookingId, 'p_code': code}));
    if (res['ok'] == true) return null;
    return asStr(res['reason'], 'wrong_code');
  }

  @override
  Future<String?> boardingCode(String bookingId) async {
    final Map<String, dynamic>? row = await client
        .from('booking_codes')
        .select('code')
        .eq('booking_id', bookingId)
        .maybeSingle();
    if (row == null) return null;
    return asStr(row['code']);
  }

  @override
  Future<void> stopSharing(String rideId) async {
    await client.rpc('rider_got_off', params: <String, dynamic>{'p_ride_id': rideId});
  }

  @override
  Future<void> resumeSharing(String rideId) async {
    await client.rpc('resume_sharing', params: <String, dynamic>{'p_ride_id': rideId});
  }

  @override
  Stream<List<ChatMessage>> allMyMessages() {
    return client
        .from('ride_messages')
        .stream(primaryKey: <String>['id'])
        .order('created_at')
        .map((List<Map<String, dynamic>> rows) =>
            rows.map(ChatMessage.fromMap).toList());
  }

  @override
  Stream<List<Ride>> rideStatus(List<String> rideIds) {
    if (rideIds.isEmpty) return Stream<List<Ride>>.value(const <Ride>[]);
    return client
        .from('rides')
        .stream(primaryKey: <String>['id'])
        .inFilter('id', rideIds)
        .map((List<Map<String, dynamic>> rows) =>
            rows.map(Ride.fromMap).toList());
  }

  @override
  Future<Map<String, int>> unreadCounts() async {
    try {
      final List<Map<String, dynamic>> rows =
          rowsOf(await client.rpc('my_unread_counts'));
      return <String, int>{
        for (final Map<String, dynamic> r in rows)
          asStr(r['booking_id']): asInt(r['unread']),
      };
    } catch (_) {
      return <String, int>{};
    }
  }

  @override
  Future<void> markThreadRead(String bookingId) async {
    await client.rpc('mark_thread_read',
        params: <String, dynamic>{'p_booking_id': bookingId});
  }

  @override
  Future<void> markNoShow(String bookingId) async {
    await client.rpc('driver_mark_no_show',
        params: <String, dynamic>{'p_booking_id': bookingId});
  }

  @override
  Future<List<CampusTrip>> campusTrips() async {
    final DateTime start = DateTime.now().subtract(const Duration(hours: 2));
    final List<Map<String, dynamic>> trips = rowsOf(await client
        .from('campus_trips')
        .select()
        .gte('depart_at', start.toUtc().toIso8601String())
        .order('depart_at', ascending: true));
    final List<Map<String, dynamic>> stats =
        rowsOf(await client.from('campus_trip_stats').select());
    final List<Map<String, dynamic>> mine =
        rowsOf(await client.from('attendance').select());
    final Map<String, Map<String, dynamic>> statByTrip = <String, Map<String, dynamic>>{};
    for (final Map<String, dynamic> s in stats) {
      statByTrip[asStr(s['trip_id'])] = s;
    }
    final Map<String, String> mineByTrip = <String, String>{};
    for (final Map<String, dynamic> m in mine) {
      mineByTrip[asStr(m['trip_id'])] = asStr(m['state']);
    }
    return trips.map((Map<String, dynamic> t) {
      final String id = asStr(t['id']);
      final Map<String, dynamic> s = statByTrip[id] ?? <String, dynamic>{};
      return CampusTrip.fromMap(<String, dynamic>{
        ...t,
        'going_count': asInt(s['going_count']),
        'waitlisted_count': asInt(s['waitlisted_count']),
        'my_state': mineByTrip[id] ?? 'none',
      });
    }).toList();
  }

  @override
  Future<AttendanceOutcome> setAttendance(String tripId, bool going) async {
    final Map<String, dynamic> res = mapOf(await client.rpc('set_attendance',
        params: <String, dynamic>{'p_trip_id': tripId, 'p_going': going}));
    await reloadProfile();
    return AttendanceOutcome(
      state: asStr(res['state'], going ? 'going' : 'not_going'),
      promoted: res['promoted'] == true,
      going: asInt(res['going']),
      waitlisted: asInt(res['waitlisted']),
      myPosition: res['my_position'] == null ? null : asInt(res['my_position']),
    );
  }

  @override
  Stream<List<ChatMessage>> messages(String bookingId) {
    return client
        .from('ride_messages')
        .stream(primaryKey: <String>['id'])
        .eq('booking_id', bookingId)
        .order('created_at')
        .map((List<Map<String, dynamic>> rows) =>
            rows.map(ChatMessage.fromMap).toList());
  }

  @override
  Future<void> sendMessage(String bookingId, String body) async {
    await client.from('ride_messages').insert(<String, dynamic>{
      'booking_id': bookingId,
      'sender_id': _me.id,
      'body': body.trim(),
    });
  }

  @override
  Stream<List<LivePoint>> locations(String rideId) {
    return client
        .from('ride_locations')
        .stream(primaryKey: <String>['ride_id', 'user_id'])
        .eq('ride_id', rideId)
        .map((List<Map<String, dynamic>> rows) =>
            rows.map(LivePoint.fromMap).toList());
  }

  @override
  Future<void> pushLocation(String rideId, double lat, double lng) async {
    // The RPC keeps this working after a row has gone stale, and the server
    // stamps updated_at.
    await client.rpc('push_location',
        params: <String, dynamic>{'p_ride_id': rideId, 'p_lat': lat, 'p_lng': lng});
  }

  @override
  Future<RideShare?> createRideShare(String rideId) async {
    try {
      final Map<String, dynamic> res = mapOf(await client.rpc('create_ride_share',
          params: <String, dynamic>{
            'p_ride_id': rideId,
            'p_consent_to_share_my_location': true,
          }));
      final String token = asStr(res['token']);
      if (token.isEmpty) return null;
      return RideShare(
        shareId: asStr(res['share_id']),
        token: token,
        expiresAt: res['expires_at'] == null
            ? null
            : asDate(res['expires_at'], DateTime.now()),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ShareState?> myRideShare(String rideId) async {
    try {
      final Map<String, dynamic> res = mapOf(await client.rpc('my_ride_share',
          params: <String, dynamic>{'p_ride_id': rideId}));
      final String id = asStr(res['share_id']);
      if (id.isEmpty) return null;
      return ShareState(
        shareId: id,
        expiresAt: res['expires_at'] == null
            ? null
            : asDate(res['expires_at'], DateTime.now()),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> revokeRideShare(String shareId) async {
    try {
      return await client.rpc('revoke_ride_share',
              params: <String, dynamic>{'p_share_id': shareId}) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setPayment(String bookingId, String method) async {
    await client.rpc('set_payment',
        params: <String, dynamic>{'p_booking_id': bookingId, 'p_method': method});
    notifyListeners();
  }

  @override
  Future<void> signOut() async {
    await client.auth.signOut();
  }
}

// ---------------------------------------------------------------------------
// Demo backend (local, no server, no login)
// ---------------------------------------------------------------------------

class DemoRepo extends SeatRepo {
  DemoRepo() {
    _seed();
  }

  String _role = 'rider';

  Profile _rider = Profile(
    id: 'demo-rider',
    fullName: 'ميرهان مدحت',
    role: 'rider',
    phone: '',
    commitmentScore: 96,
    lat: 30.1361,
    lng: 31.6125,
  );

  Profile _driver = Profile(
    id: 'demo-driver',
    fullName: 'أحمد سيد',
    role: 'driver',
    phone: '+201000000000',
    commitmentScore: 99,
    ratingSum: 47,
    ratingCount: 10,
    lat: 30.1361,
    lng: 31.6125,
    licencePath: 'demo/licence.jpg',
    licenceStatus: 'approved',
    idPath: 'demo/national_id.jpg',
    idStatus: 'approved',
    vehiclePath: 'demo/vehicle.jpg',
    vehicleStatus: 'approved',
    plate: 'س ط ب ٣٤٧٢',
    vehicleType: 'microbus',
  );

  final List<Ride> _rides = <Ride>[];

  @override
  Stream<List<ChatMessage>> allMyMessages() =>
      Stream<List<ChatMessage>>.value(const <ChatMessage>[]);

  @override
  Stream<List<Ride>> rideStatus(List<String> rideIds) {
    // The demo has no server to push from, so it starts with what it has and
    // then moves the arrived ride on, the way a driver's taps would. That makes
    // the notification path visible instead of only described.
    List<Ride> snapshot() =>
        _rides.where((Ride r) => rideIds.contains(r.id)).toList();
    Timer? setOff;
    Timer? arrive;
    late StreamController<List<Ride>> ctrl;
    ctrl = StreamController<List<Ride>>(
      onListen: () {
        ctrl.add(snapshot());
        setOff = Timer(const Duration(seconds: 7), () {
          if (_rides.any((Ride r) => r.id == 'ride-5')) {
            _replaceRide(_rideById('ride-5').copyWith(status: 'departed'));
          }
          ctrl.add(snapshot());
        });
        arrive = Timer(const Duration(seconds: 16), () {
          if (_rides.any((Ride r) => r.id == 'ride-5')) {
            _replaceRide(_rideById('ride-5').copyWith(status: 'arrived'));
          }
          ctrl.add(snapshot());
        });
      },
      onCancel: () {
        setOff?.cancel();
        arrive?.cancel();
      },
    );
    return ctrl.stream;
  }
  final List<Booking> _bookings = <Booking>[];
  final List<CampusTrip> _trips = <CampusTrip>[];

  @override
  bool get isDemo => true;

  @override
  Profile get profile => _role == 'driver' ? _driver : _rider;

  String get role => _role;

  void setRole(String value) {
    _role = value;
    notifyListeners();
  }

  void _seed() {
    final DateTime now = DateTime.now();
    DateTime at(int h, int m) {
      final DateTime t = DateTime(now.year, now.month, now.day, h, m);
      return t.isBefore(now) ? t.add(const Duration(days: 1)) : t;
    }

    _rides.addAll(<Ride>[
      Ride(
        id: 'ride-1',
        kind: 'microbus',
        operatorName: 'مشروع الشروق ٧',
        fromLabel: 'موقعي الحالي',
        toLabel: 'الرحاب - البوابة ٤',
        stops: <String>['ميدان الشروق', 'الحي الأول', 'الرحاب البوابة ٤'],
        departAt: at(now.hour, now.minute + 12),
        price: 15,
        seatsTotal: 14,
        seatsTaken: 9,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'scheduled',
        plate: 'س ط ب ٣٤٧٢',
        driverRating: 4.8,
        driverRatingCount: 46,
        lat: 30.1402,
        lng: 31.6170,
        waitlistCount: 0,
      ),
      Ride(
        id: 'ride-2',
        kind: 'bus',
        operatorName: 'أتوبيس الشروق',
        fromLabel: 'الشروق - الحي الثاني',
        toLabel: 'مدينة نصر',
        stops: <String>['الحي الثاني', 'الحي السابع', 'مدينة نصر - عباس العقاد'],
        departAt: at(now.hour + 1, 5),
        price: 20,
        seatsTotal: 28,
        seatsTaken: 14,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'scheduled',
        plate: 'س ط ب ٩٩١٥',
        driverRating: 4.6,
        driverRatingCount: 61,
        lat: 30.1288,
        lng: 31.6301,
        waitlistCount: 2,
      ),
      Ride(
        id: 'ride-3',
        kind: 'campus',
        operatorName: 'جامعة الابتكار',
        fromLabel: 'الشروق - الحي الثالث',
        toLabel: 'جامعة الابتكار',
        stops: <String>['الحي الثالث', 'بوابة الجامعة'],
        departAt: at(now.hour + 2, 0),
        price: 0,
        seatsTotal: 30,
        seatsTaken: 27,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'scheduled',
        plate: 'أ ب ج ٤٥٦',
        driverRating: 4.9,
        driverRatingCount: 30,
        lat: 30.1320,
        lng: 31.6050,
        waitlistCount: 1,
      ),
      Ride(
        id: 'ride-4',
        kind: 'microbus',
        operatorName: 'مشروع العاشر',
        fromLabel: 'العبور - الموقف',
        toLabel: 'الشروق - الحي الأول',
        stops: <String>['العبور', 'الحي الأول'],
        departAt: at(now.hour + 3, 15),
        price: 12,
        seatsTotal: 14,
        seatsTaken: 14,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'scheduled',
        plate: 'س ط ب ١٢٣٤',
        driverRating: 4.2,
        driverRatingCount: 18,
        lat: 30.1876,
        lng: 31.6280,
        waitlistCount: 3,
      ),
      // A ride that has already arrived, so the boarding step (the rider reads
      // their code out to the driver) can be seen in the demo.
      Ride(
        id: 'ride-5',
        kind: 'microbus',
        operatorName: 'مشروع الشروق ٧',
        fromLabel: 'الشروق - الحي الأول',
        toLabel: 'الرحاب - البوابة ٤',
        stops: <String>['ميدان الشروق', 'الحي الأول'],
        departAt: now.subtract(const Duration(minutes: 8)),
        price: 15,
        seatsTotal: 14,
        seatsTaken: 11,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'arrived',
        plate: 'س ط ب ٣٤٧٢',
        driverRating: 4.8,
        driverRatingCount: 46,
        lat: 30.1398,
        lng: 31.6162,
        waitlistCount: 0,
      ),
      // Two rides outside Cairo, where the streets have numbers instead of
      // names: Zagazig and 10th of Ramadan. They exist so the map labels can be
      // seen working in those towns in the demo.
      Ride(
        id: 'ride-6',
        kind: 'microbus',
        operatorName: 'مشروع الزقازيق',
        fromLabel: 'الزقازيق - الميدان',
        toLabel: 'الزقازيق - جامعة الزقازيق',
        stops: <String>['ميدان الزقازيق', 'شارع الجيش', 'جامعة الزقازيق'],
        departAt: at(now.hour + 2, 0),
        price: 10,
        seatsTotal: 14,
        seatsTaken: 6,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'scheduled',
        plate: 'س ط ب ٥٥١٢',
        driverRating: 4.6,
        driverRatingCount: 31,
        lat: 30.5852,
        lng: 31.5042,
        waitlistCount: 0,
      ),
      Ride(
        id: 'ride-7',
        kind: 'microbus',
        operatorName: 'مشروع العاشر',
        fromLabel: 'العاشر من رمضان - الحي الأول',
        toLabel: 'العاشر من رمضان - المنطقة الصناعية',
        stops: <String>['الحي الأول', 'الحي الثالث', 'المنطقة الصناعية'],
        departAt: at(now.hour + 2, 30),
        price: 12,
        seatsTotal: 14,
        seatsTaken: 9,
        driverId: 'demo-driver',
        driverName: 'أحمد سيد',
        status: 'scheduled',
        plate: 'س ط ب ٥٥١٢',
        driverRating: 4.6,
        driverRatingCount: 31,
        lat: 30.2990,
        lng: 31.7480,
        waitlistCount: 0,
      ),
    ]);

    // The booking sits on the ride whose stored origin is the old placeholder,
    // so the card and the share text have to resolve a real place for it.
    _bookings.add(Booking(
      id: 'bk-2',
      rideId: 'ride-1',
      riderId: 'demo-rider',
      riderName: 'ميرهان مدحت',
      status: 'confirmed',
      createdAt: now.subtract(const Duration(hours: 2)),
      seatNo: 6,
    ));

    _bookings.add(Booking(
      id: 'bk-1',
      rideId: 'ride-2',
      riderId: 'demo-rider',
      riderName: 'ميرهان مدحت',
      status: 'confirmed',
      createdAt: now.subtract(const Duration(hours: 3)),
      seatNo: 15,
      // A group booking, so the driver's view and the share text can show what
      // several seats look like: two seats, one boarding code.
      seatCount: 2,
      seatNumbers: const <int>[15, 16],
      pickupLabel: 'كمبوند انوراما، الشروق',
      offrouteKm: 1.3,
      surcharge: 6.5,
      amount: 36.5,
    ));

    _trips.add(CampusTrip(
      id: 'trip-1',
      routeName: 'خط الشروق - جامعة الابتكار',
      departAt: at(now.hour + 2, 30),
      capacity: 30,
      goingCount: 24,
      waitlistCount: 3,
      myState: 'none',
    ));
  }

  Ride _rideById(String id) => _rides.firstWhere((Ride r) => r.id == id);

  void _replaceRide(Ride ride) {
    final int i = _rides.indexWhere((Ride r) => r.id == ride.id);
    if (i >= 0) _rides[i] = ride;
  }

  @override
  Future<List<Ride>> rides() async =>
      _rides.where((Ride r) => r.isOpen).toList()
        ..sort((Ride a, Ride b) => a.departAt.compareTo(b.departAt));

  @override
  Future<List<Booking>> myBookings() async {
    return _bookings
        .where((Booking b) => b.riderId == profile.id)
        .map((Booking b) => Booking(
              id: b.id,
              rideId: b.rideId,
              riderId: b.riderId,
              status: b.status,
              createdAt: b.createdAt,
              seatNo: b.seatNo,
              seatCount: b.seatCount,
              seatNumbers: b.seatNumbers,
              riderName: b.riderName,
              rated: b.rated,
              pickedUp: b.pickedUp,
              pickupLabel: b.pickupLabel,
              offrouteKm: b.offrouteKm,
              surcharge: b.surcharge,
              amount: b.amount,
              paymentMethod: b.paymentMethod,
              paymentStatus: b.paymentStatus,
              cancelReason: b.cancelReason,
              ride: _rides.firstWhere((Ride r) => r.id == b.rideId),
            ))
        .toList()
      ..sort((Booking a, Booking b) => b.createdAt.compareTo(a.createdAt));
  }

  @override
  Future<int> waitlistCount(String rideId) async {
    return _bookings
        .where((Booking b) => b.rideId == rideId && b.status == 'waitlisted')
        .length;
  }

  @override
  Future<WaitlistInfo> waitlistInfo(String rideId) async {
    final List<Booking> queue = _bookings
        .where((Booking b) => b.rideId == rideId && b.status == 'waitlisted')
        .toList()
      ..sort((Booking a, Booking b) => a.createdAt.compareTo(b.createdAt));
    final int index =
        queue.indexWhere((Booking b) => b.riderId == profile.id);
    return WaitlistInfo(count: queue.length, myPosition: index < 0 ? null : index + 1);
  }

  @override
  Future<void> uploadDocument(String docType, Uint8List bytes, String extension) async {
    final String path = 'demo/$docType.$extension';
    _driver = _driver.copyWith(
      licencePath: docType == 'licence' ? path : null,
      licenceStatus: docType == 'licence' ? 'approved' : null,
      idPath: docType == 'national_id' ? path : null,
      idStatus: docType == 'national_id' ? 'approved' : null,
      vehiclePath: docType == 'vehicle' ? path : null,
      vehicleStatus: docType == 'vehicle' ? 'approved' : null,
    );
    notifyListeners();
  }

  @override
  Future<String?> signedLicenceUrl(String path, {String bucket = 'identity'}) async => null;

  @override
  Future<List<Profile>> allDrivers() async => <Profile>[_driver];

  @override
  Future<void> setDocumentStatus(String driverId, String docType, String status) async {
    _driver = _driver.copyWith(
      licenceStatus: docType == 'licence' ? status : null,
      idStatus: docType == 'national_id' ? status : null,
      vehicleStatus: docType == 'vehicle' ? status : null,
    );
    notifyListeners();
  }

  @override
  Future<String?> updateRide({
    required String rideId,
    required int seatsTotal,
    required double price,
    required DateTime departAt,
  }) async {
    final Ride r = _rideById(rideId);
    if (seatsTotal < r.seatsTaken) return 'seats_below_booked';
    _replaceRide(Ride(
      id: r.id,
      kind: r.kind,
      fromLabel: r.fromLabel,
      toLabel: r.toLabel,
      departAt: departAt,
      price: price,
      seatsTotal: seatsTotal,
      seatsTaken: r.seatsTaken,
      driverId: r.driverId,
      driverName: r.driverName,
      status: r.status,
      stops: r.stops,
      plate: r.plate,
      operatorName: r.operatorName,
    ));
    notifyListeners();
    return null;
  }

  @override
  Future<void> uploadAvatar(Uint8List bytes, String extension) async {
    _driver = _driver.copyWith(avatarPath: 'demo/avatar.$extension');
    notifyListeners();
  }

  @override
  Future<Map<String, int>> driverRideCounts() async => <String, int>{
        _driver.id: _rides.where((Ride r) => r.status == 'arrived').length,
      };

  @override
  Future<String?> signedVehicleUrl(String driverId) async => null;

  @override
  Future<void> refreshProfile() async {}

  @override
  Future<void> updateVehicle(String plate, String vehicleType) async {
    _driver = Profile(
      id: _driver.id,
      fullName: _driver.fullName,
      role: _driver.role,
      phone: _driver.phone,
      commitmentScore: _driver.commitmentScore,
      ratingSum: _driver.ratingSum,
      ratingCount: _driver.ratingCount,
      lat: _driver.lat,
      lng: _driver.lng,
      licencePath: _driver.licencePath,
      licenceStatus: _driver.licenceStatus,
      plate: plate,
      vehicleType: vehicleType,
    );
    notifyListeners();
  }

  @override
  Future<BookResult> book(
    String rideId, {
    int seats = 1,
    double? pickupLat,
    double? pickupLng,
    String? pickupLabel,
    double? expectedAmount,
  }) async {
    final Ride ride = _rideById(rideId);
    if (seats < 1 || seats > 60) throw ArgumentError.value(seats, 'seats');
    if (!ride.isOpen || ride.departAt.isBefore(DateTime.now())) {
      throw StateError('ride_closed');
    }
    final Booking? existing = _bookings.cast<Booking?>().firstWhere(
          (Booking? b) => b != null && b.rideId == rideId && b.riderId == profile.id && b.isActive,
          orElse: () => null,
        );
    if (existing != null) {
      return BookResult(status: existing.status, seatNo: existing.seatNo,
          seatCount: existing.seatCount, seatNumbers: existing.seatNumbers,
          amount: existing.amount, surcharge: existing.surcharge, offrouteKm: existing.offrouteKm);
    }
    final Quote quote = quoteFor(
      price: ride.price,
      seats: seats,
      route: ride.routeLine,
      pickupLat: pickupLat,
      pickupLng: pickupLng,
    );
    // The same rule as the server: a surcharge cannot be booked without the
    // total the rider agreed to, and a different total is refused.
    if ((seats > 1 || quote.surcharge > 0) && expectedAmount == null) {
      return BookResult(status: 'refused', reason: 'quote_required');
    }
    if (expectedAmount != null &&
        (expectedAmount - quote.total).abs() > 0.009) {
      return BookResult(status: 'refused', reason: 'fare_changed');
    }
    // A group that does not fit is refused with the number left, never booked
    // in part; one seat on a full ride waits, the same as the server.
    if (seats > ride.seatsLeft && seats > 1) {
      return BookResult(
          status: 'refused',
          reason: 'not_enough_seats',
          available: ride.seatsLeft);
    }
    if (ride.isFull) {
      _bookings.add(Booking(
        id: 'bk-${DateTime.now().microsecondsSinceEpoch}',
        rideId: rideId,
        riderId: profile.id,
        riderName: profile.fullName,
        status: 'waitlisted',
        createdAt: DateTime.now(),
        pickupLabel: pickupLabel ?? '',
        offrouteKm: quote.offrouteKm,
        surcharge: quote.surcharge,
        amount: quote.total,
      ));
      _replaceRide(ride.copyWith(waitlistCount: ride.waitlistCount + 1));
      notifyListeners();
      final List<Booking> queue = _bookings
          .where((Booking b) => b.rideId == rideId && b.status == 'waitlisted')
          .toList()
        ..sort((Booking a, Booking b) => a.createdAt.compareTo(b.createdAt));
      final int index = queue.indexWhere((Booking b) => b.riderId == profile.id);
      return BookResult(
        status: 'waitlisted',
        waitlistedCount: queue.length,
        myPosition: index < 0 ? null : index + 1,
      );
    }
    final List<int> numbers = <int>[
      for (int i = 0; i < seats; i++) ride.seatsTaken + 1 + i,
    ];
    _bookings.add(Booking(
      id: 'bk-${DateTime.now().microsecondsSinceEpoch}',
      rideId: rideId,
      riderId: profile.id,
      riderName: profile.fullName,
      status: 'confirmed',
      createdAt: DateTime.now(),
      seatNo: numbers.first,
      seatCount: seats,
      seatNumbers: numbers,
      pickupLabel: pickupLabel ?? '',
      offrouteKm: quote.offrouteKm,
      surcharge: quote.surcharge,
      amount: quote.total,
    ));
    _replaceRide(ride.copyWith(seatsTaken: ride.seatsTaken + seats));
    notifyListeners();
    return BookResult(
        status: 'confirmed',
        seatNo: numbers.first,
        seatCount: seats,
        seatNumbers: numbers,
        amount: quote.total,
        surcharge: quote.surcharge,
        offrouteKm: quote.offrouteKm);
  }

  @override
  Future<Quote> quoteBooking(String rideId, double? lat, double? lng,
      {int seats = 1}) async {
    final Ride ride = _rideById(rideId);
    return quoteFor(
      price: ride.price,
      seats: seats,
      route: ride.routeLine,
      pickupLat: lat,
      pickupLng: lng,
    );
  }

  @override
  Future<CancelOutcome> cancel(String bookingId) async {
    final int i = _bookings.indexWhere((Booking b) => b.id == bookingId);
    if (i < 0 || !_bookings[i].isActive) return CancelOutcome();
    final Booking booking = _bookings[i];
    final Ride ride = _rideById(booking.rideId);
    final bool late = ride.departAt.difference(DateTime.now()) < const Duration(minutes: 60);
    _bookings[i] = Booking(
      id: booking.id,
      rideId: booking.rideId,
      riderId: booking.riderId,
      status: 'cancelled',
      createdAt: booking.createdAt,
      seatNo: booking.seatNo,
      seatCount: booking.seatCount,
      seatNumbers: booking.seatNumbers,
      riderName: booking.riderName,
      rated: booking.rated,
      pickupLabel: booking.pickupLabel,
      offrouteKm: booking.offrouteKm,
      surcharge: booking.surcharge,
      amount: booking.amount,
      paymentMethod: booking.paymentMethod,
      paymentStatus: booking.paymentStatus,
    );
    String? promoted;
    int taken = ride.seatsTaken;
    if (booking.status == 'confirmed') {
      taken = taken - booking.seatCount;
      if (taken < 0) taken = 0;
      final int waitIndex = _bookings.indexWhere(
          (Booking b) => b.rideId == ride.id && b.status == 'waitlisted');
      if (waitIndex >= 0) {
        final Booking w = _bookings[waitIndex];
        // One free number, one seat: the queue is promoted a seat at a time.
        final int seatNo = taken + 1;
        taken = taken + 1;
        _bookings[waitIndex] = Booking(
          id: w.id,
          rideId: w.rideId,
          riderId: w.riderId,
          status: 'confirmed',
          createdAt: w.createdAt,
          seatNo: seatNo,
          seatCount: 1,
          seatNumbers: <int>[seatNo],
          riderName: w.riderName,
          pickupLabel: w.pickupLabel,
          offrouteKm: w.offrouteKm,
          surcharge: w.surcharge,
          amount: w.amount,
        );
        promoted = w.riderName;
      }
    }
    final int waiting = _bookings.where((b) => b.rideId == ride.id && b.status == 'waitlisted').length;
    _replaceRide(ride.copyWith(seatsTaken: taken, waitlistCount: waiting));
    if (late) {
      _rider = Profile(
        id: _rider.id,
        fullName: _rider.fullName,
        role: _rider.role,
        phone: _rider.phone,
        commitmentScore: (_rider.commitmentScore - 8).clamp(0, 100),
        ratingSum: _rider.ratingSum,
        ratingCount: _rider.ratingCount,
        lat: _rider.lat,
        lng: _rider.lng,
      );
    }
    notifyListeners();
    return CancelOutcome(
      seatFreed: booking.status == 'confirmed',
      promoted: promoted != null,
      late: late,
      waitlistedCount: _bookings
          .where((Booking b) => b.rideId == ride.id && b.status == 'waitlisted')
          .length,
    );
  }

  @override
  Future<void> rate(String rideId, int stars, String? comment) async {
    final int i = _bookings.indexWhere((Booking b) => b.rideId == rideId && b.riderId == profile.id);
    if (i >= 0) {
      final Booking b = _bookings[i];
      _bookings[i] = Booking(
        id: b.id,
        rideId: b.rideId,
        riderId: b.riderId,
        status: b.status,
        createdAt: b.createdAt,
        seatNo: b.seatNo,
        seatCount: b.seatCount,
        seatNumbers: b.seatNumbers,
        riderName: b.riderName,
        rated: true,
        pickupLabel: b.pickupLabel,
        offrouteKm: b.offrouteKm,
        surcharge: b.surcharge,
        amount: b.amount,
        paymentMethod: b.paymentMethod,
        paymentStatus: b.paymentStatus,
      );
    }
    _driver = Profile(
      id: _driver.id,
      fullName: _driver.fullName,
      role: _driver.role,
      phone: _driver.phone,
      commitmentScore: _driver.commitmentScore,
      ratingSum: _driver.ratingSum + stars,
      ratingCount: _driver.ratingCount + 1,
      lat: _driver.lat,
      lng: _driver.lng,
    );
    notifyListeners();
  }

  @override
  Future<List<Ride>> driverRides() async => _rides
      .where((Ride r) => r.driverId == profile.id)
      .toList()
    ..sort((Ride a, Ride b) => a.departAt.compareTo(b.departAt));

  @override
  Future<Ride> createRide({
    required String kind,
    required String from,
    required String to,
    required List<String> stops,
    required DateTime departAt,
    required double price,
    required int seatsTotal,
    required String plate,
    required String operatorName,
    double? lat,
    double? lng,
    List<List<double>>? routePoints,
  }) async {
    // The demo has no router, so the line is the points themselves: the demo
    // ride card and the surcharge preview still have something to draw and
    // measure against.
    final List<List<double>> line = routePoints ?? const <List<double>>[];
    double routeKm = 0;
    for (int i = 0; i < line.length - 1; i++) {
      routeKm += haversineKm(line[i][0], line[i][1], line[i + 1][0], line[i + 1][1]);
    }
    final Ride ride = Ride(
      id: 'ride-${DateTime.now().microsecondsSinceEpoch}',
      kind: kind,
      operatorName: operatorName,
      fromLabel: from,
      toLabel: to,
      stops: stops,
      departAt: departAt,
      price: price,
      seatsTotal: seatsTotal,
      seatsTaken: 0,
      driverId: profile.id,
      driverName: profile.fullName,
      status: 'scheduled',
      plate: plate,
      driverRating: profile.rating,
      driverRatingCount: profile.ratingCount,
      lat: lat,
      lng: lng,
      routeLine: line,
      routeKm: double.parse(routeKm.toStringAsFixed(2)),
    );
    _rides.add(ride);
    notifyListeners();
    return ride;
  }

  @override
  Future<void> setRideStatus(String rideId, String status) async {
    _replaceRide(_rideById(rideId).copyWith(status: status));
    if (status == 'cancelled') {
      for (int k = 0; k < _bookings.length; k++) {
        if (_bookings[k].rideId == rideId &&
            (_bookings[k].status == 'confirmed' ||
                _bookings[k].status == 'waitlisted')) {
          _bookings[k] = _bookings[k].copyWith(status: 'cancelled');
        }
      }
    }
    notifyListeners();
  }


  @override
  Future<List<Booking>> rideBookings(String rideId) async {
    return _bookings.where((Booking b) => b.rideId == rideId).toList();
  }

  static const String demoBoardingCode = '428913';

  @override
  Future<String?> markPickup(String bookingId, String code) async {
    if (code.trim() != demoBoardingCode) {
      return 'wrong_code';
    }
    final int i = _bookings.indexWhere((Booking b) => b.id == bookingId);
    if (i < 0) return null;
    final Booking b = _bookings[i];
    _bookings[i] = Booking(
      id: b.id,
      rideId: b.rideId,
      riderId: b.riderId,
      status: b.status,
      createdAt: b.createdAt,
      seatNo: b.seatNo,
      riderName: b.riderName,
      rated: b.rated,
      pickedUp: true,
    );
    notifyListeners();
    return null;
  }

  @override
  Future<String?> boardingCode(String bookingId) async => demoBoardingCode;

  /// The demo keeps the same rule as the server: a stop blocks the next ping
  /// until sharing is turned back on, so the stop and resume buttons can be
  /// seen working without a backend.
  final Set<String> _sharingStopped = <String>{};

  @override
  Future<void> stopSharing(String rideId) async {
    _sharingStopped.add(rideId);
    final List<LivePoint> list = _locations[rideId] ?? <LivePoint>[];
    list.removeWhere((LivePoint p) => p.userId == profile.id);
    _locFor(rideId).add(List<LivePoint>.from(list));
  }

  @override
  Future<Map<String, int>> unreadCounts() async {
    final Map<String, int> out = <String, int>{};
    _messages.forEach((String bookingId, List<ChatMessage> list) {
      final int n = list
          .where((ChatMessage m) => m.senderId != profile.id && !m.read)
          .length;
      if (n > 0) out[bookingId] = n;
    });
    return out;
  }

  @override
  Future<void> markThreadRead(String bookingId) async {
    final List<ChatMessage> list = _messages[bookingId] ?? <ChatMessage>[];
    for (int i = 0; i < list.length; i++) {
      if (list[i].senderId != profile.id && list[i].readAt == null) {
        list[i] = ChatMessage(
          id: list[i].id,
          rideId: list[i].rideId,
          senderId: list[i].senderId,
          body: list[i].body,
          createdAt: list[i].createdAt,
          readAt: DateTime.now(),
        );
      }
    }
    _chatFor(bookingId).add(List<ChatMessage>.from(list));
  }

  @override
  Future<void> markNoShow(String bookingId) async {
    final int i = _bookings.indexWhere((Booking b) => b.id == bookingId);
    if (i < 0) return;
    final Booking b = _bookings[i];
    _bookings[i] = Booking(
      id: b.id,
      rideId: b.rideId,
      riderId: b.riderId,
      status: 'no_show',
      createdAt: b.createdAt,
      seatNo: b.seatNo,
      riderName: b.riderName,
      rated: b.rated,
    );
    notifyListeners();
  }

  @override
  Future<List<CampusTrip>> campusTrips() async => List<CampusTrip>.from(_trips);

  @override
  Future<AttendanceOutcome> setAttendance(String tripId, bool going) async {
    final int i = _trips.indexWhere((CampusTrip t) => t.id == tripId);
    if (i < 0) return AttendanceOutcome(state: 'none');
    final CampusTrip trip = _trips[i];
    String state;
    int going_ = trip.goingCount;
    int waiting = trip.waitlistCount;
    String? promoted;
    if (going) {
      if (trip.goingCount < trip.capacity) {
        state = 'going';
        if (trip.myState != 'going') going_ = going_ + 1;
      } else {
        state = 'waitlisted';
        if (trip.myState != 'waitlisted') waiting = waiting + 1;
      }
    } else {
      state = 'not_going';
      if (trip.myState == 'going') {
        going_ = going_ - 1;
        if (waiting > 0) {
          going_ = going_ + 1;
          waiting = waiting - 1;
          promoted = 'سلمى عبد الله';
        }
      } else if (trip.myState == 'waitlisted') {
        waiting = waiting - 1;
      }
    }
    _trips[i] = CampusTrip(
      id: trip.id,
      routeName: trip.routeName,
      departAt: trip.departAt,
      capacity: trip.capacity,
      goingCount: going_,
      waitlistCount: waiting,
      myState: state,
    );
    notifyListeners();
    final int myIndex = _trips
        .firstWhere((CampusTrip t) => t.id == tripId)
        .myState ==
        'waitlisted'
        ? 1
        : 0;
    return AttendanceOutcome(
      state: state,
      promoted: promoted != null,
      going: going_,
      waitlisted: waiting,
      myPosition: myIndex == 0 ? null : myIndex,
    );
  }

  final Map<String, List<ChatMessage>> _messages = <String, List<ChatMessage>>{};
  final Map<String, List<LivePoint>> _locations = <String, List<LivePoint>>{};
  final Map<String, StreamController<List<ChatMessage>>> _chatControllers =
      <String, StreamController<List<ChatMessage>>>{};
  final Map<String, StreamController<List<LivePoint>>> _locControllers =
      <String, StreamController<List<LivePoint>>>{};

  StreamController<List<ChatMessage>> _chatFor(String rideId) {
    return _chatControllers.putIfAbsent(rideId, () {
      final StreamController<List<ChatMessage>> c =
          StreamController<List<ChatMessage>>.broadcast();
      final List<ChatMessage> seed = _messages.putIfAbsent(rideId, () {
        return <ChatMessage>[
          ChatMessage(
            id: 'msg-seed',
            rideId: rideId,
            senderId: 'demo-driver',
            body: 'أنا على أول الشارع، هعدي عليك في الميعاد.',
            createdAt: DateTime.now().subtract(const Duration(minutes: 4)),
          ),
        ];
      });
      c.add(seed);
      return c;
    });
  }

  StreamController<List<LivePoint>> _locFor(String rideId) {
    return _locControllers.putIfAbsent(rideId, () {
      final StreamController<List<LivePoint>> c =
          StreamController<List<LivePoint>>.broadcast();
      // The demo stands in for two phones that are both sharing: the ride's
      // driver, a booked rider, and this device itself, so whichever role is
      // open the map shows two named markers and the route between them.
      final List<LivePoint> seed = _locations.putIfAbsent(rideId, () {
        final List<LivePoint> points = <LivePoint>[
          LivePoint(
            userId: 'demo-driver',
            lat: 30.1402,
            lng: 31.6170,
            updatedAt: DateTime.now(),
          ),
          LivePoint(
            userId: 'demo-rider',
            lat: 30.1476,
            lng: 31.6272,
            updatedAt: DateTime.now(),
          ),
        ];
        if (!points.any((LivePoint p) => p.userId == profile.id)) {
          points.add(LivePoint(
            userId: profile.id,
            lat: 30.1438,
            lng: 31.6208,
            updatedAt: DateTime.now(),
          ));
        }
        return points;
      });
      c.add(seed);
      return c;
    });
  }

  @override
  Stream<List<ChatMessage>> messages(String bookingId) => _chatFor(bookingId).stream;

  @override
  Future<void> sendMessage(String bookingId, String body) async {
    final List<ChatMessage> list = _messages.putIfAbsent(bookingId, () => <ChatMessage>[]);
    list.add(ChatMessage(
      id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
      rideId: bookingId,
      senderId: profile.id,
      body: body.trim(),
      createdAt: DateTime.now(),
    ));
    _chatFor(bookingId).add(List<ChatMessage>.from(list));
    notifyListeners();
  }

  /// The current list is replayed to every new listener: a map opened after the
  /// seed was emitted still shows both markers, and someone who denied the
  /// location permission still sees the other person.
  @override
  Stream<List<LivePoint>> locations(String rideId) async* {
    final StreamController<List<LivePoint>> c = _locFor(rideId);
    yield List<LivePoint>.from(_locations[rideId] ?? const <LivePoint>[]);
    yield* c.stream;
  }

  @override
  Future<void> resumeSharing(String rideId) async {
    _sharingStopped.remove(rideId);
  }

  @override
  Future<void> pushLocation(String rideId, double lat, double lng) async {
    if (_sharingStopped.contains(rideId)) {
      throw Exception('PostgrestException(message: sharing_stopped, code: P0001)');
    }
    final List<LivePoint> list = _locations.putIfAbsent(rideId, () => <LivePoint>[]);
    list.removeWhere((LivePoint p) => p.userId == profile.id);
    list.add(LivePoint(
        userId: profile.id, lat: lat, lng: lng, updatedAt: DateTime.now()));
    _locFor(rideId).add(List<LivePoint>.from(list));
  }

  @override
  Future<RideShare?> createRideShare(String rideId) async => null;

  @override
  Future<ShareState?> myRideShare(String rideId) async => null;

  @override
  Future<bool> revokeRideShare(String shareId) async => false;

  @override
  Future<void> setPayment(String bookingId, String method) async {
    final int i = _bookings.indexWhere((Booking b) => b.id == bookingId);
    if (i < 0) return;
    final Booking b = _bookings[i];
    _bookings[i] = Booking(
      id: b.id,
      rideId: b.rideId,
      riderId: b.riderId,
      status: b.status,
      createdAt: b.createdAt,
      seatNo: b.seatNo,
      riderName: b.riderName,
      rated: b.rated,
      pickedUp: b.pickedUp,
      paymentMethod: method,
      paymentStatus: method == 'card' ? 'not_connected' : 'pending',
      amount: b.amount == 0 ? _rideById(b.rideId).price : b.amount,
    );
    notifyListeners();
  }

  @override
  Future<void> signOut() async {}
}
