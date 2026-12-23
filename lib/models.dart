import 'dart:math' as math;

import 'i18n.dart';

double asDouble(dynamic v, [double fallback = 0]) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? fallback;
}

int asInt(dynamic v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? fallback;
}

String asStr(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return '$v';
}

DateTime asDate(dynamic v, DateTime fallback) {
  if (v == null) return fallback;
  return DateTime.tryParse('$v')?.toLocal() ?? fallback;
}

List<String> asStops(dynamic v) {
  if (v is List) return v.map((dynamic e) => '$e').toList();
  return <String>[];
}

Map<String, dynamic> asMap(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

double haversineKm(double lat1, double lon1, double lat2, double lon2) {
  const double r = 6371;
  final double dLat = (lat2 - lat1) * math.pi / 180;
  final double dLon = (lon2 - lon1) * math.pi / 180;
  final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

class Profile {
  Profile({
    required this.id,
    required this.fullName,
    required this.role,
    this.phone = '',
    this.commitmentScore = 100,
    this.ratingSum = 0,
    this.ratingCount = 0,
    this.lat,
    this.lng,
    this.licencePath = '',
    this.licenceStatus = '',
    this.idPath = '',
    this.idStatus = '',
    this.vehiclePath = '',
    this.vehicleStatus = '',
    this.avatarPath = '',
    this.verified = false,
    this.plate = '',
    this.vehicleType = '',
  });

  final String id;
  final String fullName;
  final String role; // rider | driver | admin
  final String phone;
  final String licencePath;
  final String licenceStatus; // '' | pending | approved | rejected
  final String idPath; // national ID card, private to the driver and an admin
  final String idStatus;
  final String vehiclePath; // car photo, readable by riders
  final String vehicleStatus;
  final String avatarPath; // profile picture, readable by signed-in users

  /// Public badge: the national ID and the licence are both on file. It says
  /// documents uploaded, not identity verified.
  final bool verified;
  final String plate;
  final String vehicleType; // microbus | bus | minibus | van
  final int commitmentScore;
  final int ratingSum;
  final int ratingCount;
  final double? lat;
  final double? lng;

  bool get isDriver => role == 'driver';

  bool get isAdmin => role == 'admin';

  double get rating => ratingCount == 0 ? 0 : ratingSum / ratingCount;

  String get initials {
    final String name = fullName.trim();
    if (name.isEmpty) return 'S';
    final List<String> parts = name.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  Profile copyWith({
    String? fullName,
    String? role,
    String? phone,
    int? commitmentScore,
    int? ratingSum,
    int? ratingCount,
    double? lat,
    double? lng,
    String? licencePath,
    String? licenceStatus,
    String? idPath,
    String? idStatus,
    String? vehiclePath,
    String? vehicleStatus,
    String? avatarPath,
    bool? verified,
    String? plate,
    String? vehicleType,
  }) {
    return Profile(
      id: id,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      phone: phone ?? this.phone,
      commitmentScore: commitmentScore ?? this.commitmentScore,
      ratingSum: ratingSum ?? this.ratingSum,
      ratingCount: ratingCount ?? this.ratingCount,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      licencePath: licencePath ?? this.licencePath,
      licenceStatus: licenceStatus ?? this.licenceStatus,
      idPath: idPath ?? this.idPath,
      idStatus: idStatus ?? this.idStatus,
      vehiclePath: vehiclePath ?? this.vehiclePath,
      vehicleStatus: vehicleStatus ?? this.vehicleStatus,
      avatarPath: avatarPath ?? this.avatarPath,
      verified: verified ?? this.verified,
      plate: plate ?? this.plate,
      vehicleType: vehicleType ?? this.vehicleType,
    );
  }

  factory Profile.fromMap(Map<String, dynamic> m) {
    return Profile(
      id: asStr(m['id']),
      fullName: asStr(m['full_name'], 'SeatSwap'),
      role: asStr(m['role'], 'rider'),
      phone: asStr(m['phone']),
      commitmentScore: asInt(m['commitment_score'], 100),
      ratingSum: asInt(m['rating_sum']),
      ratingCount: asInt(m['rating_count']),
      lat: m['lat'] == null ? null : asDouble(m['lat']),
      lng: m['lng'] == null ? null : asDouble(m['lng']),
      licencePath: asStr(m['licence_path']),
      licenceStatus: asStr(m['licence_status']),
      idPath: asStr(m['id_path']),
      idStatus: asStr(m['id_status']),
      vehiclePath: asStr(m['vehicle_path']),
      vehicleStatus: asStr(m['vehicle_status']),
      avatarPath: asStr(m['avatar_path']),
      verified: m['verified'] == true,
      plate: asStr(m['plate']),
      vehicleType: asStr(m['vehicle_type']),
    );
  }
}

class Ride {
  Ride({
    required this.id,
    required this.kind,
    required this.fromLabel,
    required this.toLabel,
    required this.departAt,
    required this.price,
    required this.seatsTotal,
    required this.seatsTaken,
    required this.driverId,
    required this.driverName,
    required this.status,
    this.stops = const <String>[],
    this.plate = '',
    this.operatorName = '',
    this.driverRating = 0,
    this.driverRatingCount = 0,
    this.driverVerified = false,
    this.driverVehicleType = '',
    this.driverAvatarPath = '',
    this.driverVehiclePath = '',
    this.lat,
    this.lng,
    this.waitlistCount = 0,
    this.routeLine = const <List<double>>[],
    this.routeKm = 0,
  });

  final String id;
  final String kind; // microbus | bus | campus
  final String fromLabel;
  final String toLabel;
  final DateTime departAt;
  final double price;
  final int seatsTotal;
  final int seatsTaken;
  final String driverId;
  final String driverName;
  final String status;
  final List<String> stops;
  final String plate;
  final String operatorName;
  final double driverRating;
  final int driverRatingCount;
  final String driverVehicleType;
  final String driverAvatarPath;
  final String driverVehiclePath;
  final bool driverVerified;
  final double? lat;
  final double? lng;
  final int waitlistCount;

  /// The line the microbus actually drives, origin -> stops -> destination, as
  /// [lat, lng] pairs. Empty when the ride has no route yet.
  final List<List<double>> routeLine;
  final double routeKm;

  bool get hasRoute => routeLine.length > 1;

  int get seatsLeft => math.max(0, seatsTotal - seatsTaken);

  bool get isFull => seatsLeft <= 0;

  bool get isOpen => status == 'scheduled' || status == 'boarding';

  String get kindLabel => kind == 'microbus'
      ? 'ميكروباص'
      : kind == 'bus'
          ? 'أتوبيس'
          : 'باص الجامعة';

  double? distanceFromPoint(double? userLat, double? userLng) {
    if (lat == null || lng == null || userLat == null || userLng == null) {
      return null;
    }
    return haversineKm(userLat, userLng, lat!, lng!);
  }

  double? distanceFrom(Profile? me) {
    if (lat == null || lng == null || me == null || me.lat == null || me.lng == null) {
      return null;
    }
    return haversineKm(me.lat!, me.lng!, lat!, lng!);
  }

  Ride copyWith({DateTime? departAt, double? price, int? seatsTotal, int? seatsTaken, int? waitlistCount, String? status}) {
    return Ride(
      id: id,
      kind: kind,
      fromLabel: fromLabel,
      toLabel: toLabel,
      departAt: departAt ?? this.departAt,
      price: price ?? this.price,
      seatsTotal: seatsTotal ?? this.seatsTotal,
      seatsTaken: seatsTaken ?? this.seatsTaken,
      driverId: driverId,
      driverName: driverName,
      status: status ?? this.status,
      stops: stops,
      plate: plate,
      operatorName: operatorName,
      driverRating: driverRating,
      driverRatingCount: driverRatingCount,
      driverVerified: driverVerified,
      driverVehicleType: driverVehicleType,
      driverVehiclePath: driverVehiclePath,
      driverAvatarPath: driverAvatarPath,
      lat: lat,
      lng: lng,
      waitlistCount: waitlistCount ?? this.waitlistCount,
      routeLine: routeLine,
      routeKm: routeKm,
    );
  }

  factory Ride.fromMap(Map<String, dynamic> m) {
    final Map<String, dynamic> driver = asMap(m['driver']);
    final int ratingCount = asInt(driver['rating_count']);
    return Ride(
      id: asStr(m['id']),
      kind: asStr(m['kind'], 'microbus'),
      fromLabel: asStr(m['from_label']),
      toLabel: asStr(m['to_label']),
      departAt: asDate(m['depart_at'], DateTime.now().add(const Duration(hours: 1))),
      price: asDouble(m['price']),
      seatsTotal: asInt(m['seats_total'], 14),
      seatsTaken: asInt(m['seats_taken']),
      driverId: asStr(m['driver_id']),
      driverName: asStr(driver['full_name'], asStr(m['driver_name'], 'Driver')),
      status: asStr(m['status'], 'scheduled'),
      stops: asStops(m['stops']),
      plate: asStr(m['plate']),
      operatorName: asStr(m['operator_name']),
      driverRating: ratingCount == 0 ? 0 : asInt(driver['rating_sum']) / ratingCount,
      driverRatingCount: ratingCount,
      driverVerified: driver['verified'] == true,
      driverVehicleType: asStr(driver['vehicle_type']),
      driverAvatarPath: asStr(driver['avatar_path']),
      driverVehiclePath: asStr(driver['vehicle_path']),
      lat: m['lat'] == null ? null : asDouble(m['lat']),
      lng: m['lng'] == null ? null : asDouble(m['lng']),
      waitlistCount: asInt(m['waitlist_count']),
      routeLine: asRouteLine(m['route_line']),
      routeKm: asDouble(m['route_km']),
    );
  }
}

List<int> asIntList(dynamic v) {
  if (v is List) {
    return <int>[for (final dynamic e in v) asInt(e)];
  }
  return const <int>[];
}

/// route_line comes back from Postgres as a jsonb array of [lat, lng] pairs.
List<List<double>> asRouteLine(dynamic v) {
  if (v is! List) return const <List<double>>[];
  final List<List<double>> out = <List<double>>[];
  for (final dynamic p in v) {
    if (p is List && p.length >= 2) {
      out.add(<double>[asDouble(p[0]), asDouble(p[1])]);
    } else if (p is Map) {
      final double a = asDouble(p['lat']);
      final double b = asDouble(p['lng'] ?? p['lon']);
      if (a != 0 || b != 0) out.add(<double>[a, b]);
    }
  }
  return out;
}

class Booking {
  Booking({
    required this.id,
    required this.rideId,
    required this.riderId,
    required this.status,
    required this.createdAt,
    this.seatNo,
    this.riderName = '',
    this.rated = false,
    this.pickedUp = false,
    this.ride,
    this.paymentMethod = '',
    this.paymentStatus = 'pending',
    this.cancelReason = '',
    this.amount = 0,
    this.pickupLabel = '',
    this.offrouteKm = 0,
    this.surcharge = 0,
    this.seatCount = 1,
    this.seatNumbers = const <int>[],
  });

  final String id;
  final String rideId;
  final String riderId;
  final String status; // confirmed | waitlisted | cancelled | no_show | completed
  final DateTime createdAt;
  final int? seatNo;
  final String riderName;
  final bool rated;
  final bool pickedUp;
  final Ride? ride;
  final String paymentMethod; // '' | cash | wallet | card
  final String paymentStatus;
  final String cancelReason; // '' or 'seat_removed'
  final String pickupLabel;
  final double offrouteKm;
  final double surcharge;

  /// A group books several seats in one booking, with one boarding code.
  final int seatCount;
  final List<int> seatNumbers;

  String get seatsLabel => seatNumbers.isEmpty
      ? (seatNo == null ? '' : '$seatNo')
      : seatNumbers.join('، '); // pending | paid | not_connected
  final double amount;

  bool get isActive => status == 'confirmed' || status == 'waitlisted';

  String get statusLabel {
    switch (status) {
      case 'confirmed':
        return 'مؤكد';
      case 'waitlisted':
        return 'قائمة الانتظار';
      case 'cancelled':
        return 'ملغي';
      case 'no_show':
        return 'عدم حضور';
      case 'completed':
        return 'خلصت';
      default:
        return status;
    }
  }

  Booking copyWith({List<int>? seatNumbers, String? status, bool? pickedUp, bool? rated, String? paymentMethod, String? paymentStatus}) {
    return Booking(
      id: id,
      rideId: rideId,
      riderId: riderId,
      status: status ?? this.status,
      createdAt: createdAt,
      seatNo: seatNumbers?.first ?? seatNo,
      riderName: riderName,
      rated: rated ?? this.rated,
      pickedUp: pickedUp ?? this.pickedUp,
      ride: ride,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      seatCount: seatCount,
      seatNumbers: seatNumbers ?? this.seatNumbers,
      pickupLabel: pickupLabel,
      offrouteKm: offrouteKm,
      surcharge: surcharge,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      cancelReason: cancelReason,
      amount: amount,
    );
  }

  factory Booking.fromMap(Map<String, dynamic> m) {
    final Map<String, dynamic> rider = asMap(m['rider']);
    final dynamic rideRaw = m['ride'];
    return Booking(
      id: asStr(m['id']),
      rideId: asStr(m['ride_id']),
      riderId: asStr(m['rider_id']),
      status: asStr(m['status'], 'confirmed'),
      createdAt: asDate(m['created_at'], DateTime.now()),
      seatNo: m['seat_no'] == null ? null : asInt(m['seat_no']),
      riderName: asStr(rider['full_name'], asStr(m['rider_name'])),
      rated: m['rated'] == true,
      pickedUp: m['picked_up'] == true,
      paymentMethod: asStr(m['payment_method']),
      paymentStatus: asStr(m['payment_status'], 'pending'),
      cancelReason: asStr(m['cancel_reason']),
      amount: asDouble(m['amount']),
      pickupLabel: asStr(m['pickup_label']),
      offrouteKm: asDouble(m['offroute_km']),
      surcharge: asDouble(m['surcharge']),
      seatCount: asInt(m['seat_count'], 1) == 0 ? 1 : asInt(m['seat_count'], 1),
      seatNumbers: asIntList(m['seat_numbers']),
      ride: rideRaw is Map ? Ride.fromMap(asMap(rideRaw)) : null,
    );
  }
}

class CampusTrip {
  CampusTrip({
    required this.id,
    required this.routeName,
    required this.departAt,
    required this.capacity,
    this.goingCount = 0,
    this.waitlistCount = 0,
    this.myState = 'none',
  });

  final String id;
  final String routeName;
  final DateTime departAt;
  final int capacity;
  final int goingCount;
  final int waitlistCount;
  final String myState; // none | going | not_going | waitlisted

  int get seatsLeft => math.max(0, capacity - goingCount);

  factory CampusTrip.fromMap(Map<String, dynamic> m) {
    return CampusTrip(
      id: asStr(m['id']),
      routeName: asStr(m['route_name']),
      departAt: asDate(m['depart_at'], DateTime.now()),
      capacity: asInt(m['capacity'], 40),
      goingCount: asInt(m['going_count']),
      waitlistCount: asInt(m['waitlisted_count']),
      myState: asStr(m['my_state'], 'none'),
    );
  }
}

class WaitlistInfo {
  WaitlistInfo({required this.count, this.myPosition});
  final int count;
  final int? myPosition;
}

class BookResult {
  BookResult({
    required this.status,
    this.seatNo,
    this.waitlistedCount = 0,
    this.myPosition,
    this.amount = 0,
    this.surcharge = 0,
    this.offrouteKm = 0,
    this.reason = '',
    this.seatCount = 1,
    this.seatNumbers = const <int>[],
    this.available = 0,
  });
  final String status;
  final int? seatNo;
  final int waitlistedCount;
  final int? myPosition;
  final double amount;
  final double surcharge;
  final double offrouteKm;
  final int seatCount;
  final List<int> seatNumbers;

  /// When the group cannot get all its seats: how many are left.
  final int available;

  /// 'fare_changed', 'quote_required' or 'not_enough_seats' when the server
  /// refused the booking as asked.
  final String reason;

  bool get needsFreshQuote => reason == 'fare_changed' || reason == 'quote_required';
}

class CancelOutcome {
  CancelOutcome({
    this.seatFreed = false,
    this.promoted = false,
    this.late = false,
    this.waitlistedCount = 0,
  });
  final bool seatFreed;
  final bool promoted;
  final bool late;
  final int waitlistedCount;
}

class AttendanceOutcome {
  AttendanceOutcome({
    required this.state,
    this.promoted = false,
    this.going = 0,
    this.waitlisted = 0,
    this.myPosition,
  });
  final String state;
  final bool promoted;
  final int going;
  final int waitlisted;
  final int? myPosition;
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.rideId,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.readAt,
  });

  final String id;
  final String rideId;
  final String senderId;
  final String body;
  final DateTime createdAt;

  /// When the other party opened the thread. Null means only one tick.
  final DateTime? readAt;

  bool get read => readAt != null;

  factory ChatMessage.fromMap(Map<String, dynamic> m) {
    return ChatMessage(
      id: asStr(m['id']),
      rideId: asStr(m['ride_id']),
      senderId: asStr(m['sender_id']),
      body: asStr(m['body']),
      readAt: m['read_at'] == null ? null : asDate(m['read_at'], DateTime.now()),
      createdAt: asDate(m['created_at'], DateTime.now()),
    );
  }
}

class LivePoint {
  LivePoint({
    required this.userId,
    required this.lat,
    required this.lng,
    required this.updatedAt,
  });

  final String userId;
  final double lat;
  final double lng;
  final DateTime updatedAt;

  bool get isFresh => DateTime.now().difference(updatedAt) < const Duration(minutes: 2);

  factory LivePoint.fromMap(Map<String, dynamic> m) {
    return LivePoint(
      userId: asStr(m['user_id']),
      lat: asDouble(m['lat']),
      lng: asDouble(m['lng']),
      updatedAt: asDate(m['updated_at'], DateTime.now()),
    );
  }
}

String paymentLabel(Booking b) {
  switch (b.paymentMethod) {
    case 'cash':
      return T('كاش عند الصعود', 'Cash on boarding');
    case 'wallet':
      return T('محفظة التطبيق', 'Wallet');
    case 'card':
      return T('بطاقة بنكية', 'Bank card');
    default:
      return T('مفيش', 'None');
  }
}

String paymentStatusLabel(Booking b) {
  switch (b.paymentStatus) {
    case 'paid':
      return T('مدفوع', 'Paid');
    case 'not_connected':
      return T('البوابة مش متوصلة', 'Gateway not connected');
    default:
      return T('مستني تأكيد', 'Waiting for confirmation');
  }
}
