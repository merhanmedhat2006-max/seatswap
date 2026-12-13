import 'dart:async';

import 'package:flutter/material.dart';

import 'i18n.dart';
import 'models.dart';
import 'repo.dart';
import 'notify_system.dart';
import 'theme.dart';

/// One thing that happened on a ride the user is part of. The list of these is
/// the timeline; the newest one that has not been seen drives the banner.
class RideNotice {
  RideNotice({
    required this.rideId,
    required this.bookingId,
    required this.kind,
    required this.ar,
    required this.en,
    required this.at,
  });

  final String rideId;
  final String? bookingId;
  final String kind; // departed | arrived | completed | cancelled | message
  final String ar;
  final String en;
  final DateTime at;

  IconData get icon {
    switch (kind) {
      case 'departed':
        return Icons.directions_car_filled;
      case 'arrived':
        return Icons.place;
      case 'completed':
        return Icons.check_circle_outline;
      case 'cancelled':
        return Icons.cancel_outlined;
      default:
        return Icons.chat_bubble_outline;
    }
  }

  Color get color {
    switch (kind) {
      case 'cancelled':
        return C.red;
      case 'completed':
        return C.green;
      case 'message':
        return C.cyan;
      default:
        return C.navy;
    }
  }
}

/// Watches the rides the user is booked on and the threads they can read, and
/// turns a status change or a new message into a notice. Everything here comes
/// from the realtime stream or a fresh read of the server; nothing is invented.
class NotifyHub extends ChangeNotifier {
  NotifyHub(this.repo);

  final SeatRepo repo;

  final List<RideNotice> events = <RideNotice>[];
  final Map<String, Ride> rides = <String, Ride>{};
  int unread = 0;
  RideNotice? banner;

  final Map<String, String> _rideStatus = <String, String>{};
  final Map<String, String> _bookingStatus = <String, String>{};
  final Set<String> _emitted = <String>{};
  final Set<String> _seenMessages = <String>{};
  bool _primed = false;
  bool _disposed = false;

  StreamSubscription<List<Ride>>? _rideSub;
  StreamSubscription<List<ChatMessage>>? _msgSub;
  Timer? _poll;
  List<String> _rideIds = <String>[];

  Future<void> start() async {
    await _prime();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _prime());
    _msgSub = repo.allMyMessages().listen(_onMessages, onError: (_) {});
  }

  /// Riders already seen on each of the driver's rides, so a new booking is a
  /// new name rather than a re-read of the same list.
  final Map<String, Set<String>> _driverBookings = <String, Set<String>>{};

  Future<void> _primeDriver() async {
    if (repo.profile.role != 'driver') return;
    List<Ride> mine;
    try {
      mine = await repo.driverRides();
    } catch (_) {
      return;
    }
    for (final Ride ride in mine) {
      if (ride.status != 'scheduled' && ride.status != 'boarding') continue;
      List<Booking> rows;
      try {
        rows = await repo.rideBookings(ride.id);
      } catch (_) {
        continue;
      }
      final Set<String> seen =
          _driverBookings.putIfAbsent(ride.id, () => <String>{});
      final bool first = seen.isEmpty;
      for (final Booking b in rows) {
        if (b.status != 'confirmed') continue;
        if (!seen.add(b.id)) continue;
        if (first) continue; // the first read is the state, not news
        _add(RideNotice(
          rideId: ride.id,
          bookingId: b.id,
          kind: 'booking',
          ar: 'حجز جديد على رحلتك: ${b.riderName.isEmpty ? 'راكب' : b.riderName}',
          en: 'New booking on your ride: ${b.riderName.isEmpty ? 'a rider' : b.riderName}',
          at: DateTime.now(),
        ));
      }
    }
  }

  Future<void> _prime() async {
    if (_disposed) return;
    await _primeDriver();
    List<Booking> bookings;
    try {
      bookings = await repo.myBookings();
    } catch (_) {
      return;
    }
    if (_disposed) return;
    final bool first = !_primed;
    _primed = true;
    for (final Booking b in bookings) {
      final Ride? ride = b.ride;
      if (ride != null) rides[ride.id] = ride;
      // A booking that closes is the ride finishing for that rider.
      final String? previous = _bookingStatus[b.id];
      _bookingStatus[b.id] = b.status;
      if (!first && previous != null && previous != b.status) {
        if (b.status == 'completed' || b.pickedUp) {
          _add(RideNotice(
            rideId: b.rideId,
            bookingId: b.id,
            kind: 'completed',
            ar: 'الرحلة خلصت. شكراً لركوبك مع SeatSwap.',
            en: 'Your ride is complete. Thanks for riding with SeatSwap.',
            at: DateTime.now(),
          ));
        }
      }
    }
    final List<String> ids = bookings
        .where((Booking b) => b.status == 'confirmed')
        .map((Booking b) => b.rideId)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    if (_rideSub == null || !_sameIds(ids, _rideIds)) {
      _rideIds = ids;
      await _rideSub?.cancel();
      _rideSub = repo.rideStatus(ids).listen(_onRides, onError: (_) {});
    }
  }

  bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (final String id in a) {
      if (!b.contains(id)) return false;
    }
    return true;
  }

  void _onRides(List<Ride> rows) {
    for (final Ride ride in rows) {
      rides[ride.id] = ride;
      final String? previous = _rideStatus[ride.id];
      _rideStatus[ride.id] = ride.status;
      // The first read only records where things stand: it is not news.
      if (previous == null || previous == ride.status) continue;
      switch (ride.status) {
        case 'departed':
          _add(RideNotice(
            rideId: ride.id,
            bookingId: null,
            kind: 'departed',
            ar: 'احنا اتحركنا. السواق بدأ الرحلة.',
            en: 'We set off. The driver has started the ride.',
            at: DateTime.now(),
          ));
          break;
        case 'arrived':
          _add(RideNotice(
            rideId: ride.id,
            bookingId: null,
            kind: 'arrived',
            ar: 'العربية وصلت. اقفل مع السواق واطلع.',
            en: 'The car has arrived. Meet the driver and get on.',
            at: DateTime.now(),
          ));
          break;
        case 'cancelled':
          _add(RideNotice(
            rideId: ride.id,
            bookingId: null,
            kind: 'cancelled',
            ar: 'الرحلة اتلغت. لو دافعت، المبلغ بيتظبط مع السواق.',
            en: 'The ride was cancelled. Any payment is settled with the driver.',
            at: DateTime.now(),
          ));
          break;
      }
    }
  }

  void _onMessages(List<ChatMessage> rows) {
    for (final ChatMessage m in rows) {
      final bool isNew = _seenMessages.add(m.id);
      if (!isNew) continue;
      if (!_primed) continue;
      // Only what the other party wrote is news to me.
      if (m.senderId == repo.profile.id) continue;
      final String snippet =
          m.body.length > 60 ? '${m.body.substring(0, 60)}…' : m.body;
      _add(RideNotice(
        rideId: m.rideId,
        bookingId: null,
        kind: 'message',
        ar: 'رسالة جديدة: $snippet',
        en: 'New message: $snippet',
        at: m.createdAt,
      ));
    }
  }

  void _add(RideNotice n) {
    // One notice per ride and kind per status change; a resend of the same
    // stream frame must not double up.
    final String dedupe = '${n.rideId}|${n.kind}|${n.ar}';
    if (!_emitted.add(dedupe)) return;
    events.insert(0, n);
    unread += 1;
    banner = n;
    if (!_disposed) notifyListeners();
    _ring(n);
  }

  /// The same notice as a system notification, so it reaches her when the app
  /// is not the thing she is looking at.
  void _ring(RideNotice n) {
    final String title = notificationTitleFor(n.kind);
    final String body = settings.isArabic ? n.ar : n.en;
    if (n.kind == 'message') {
      final String bookingId = n.bookingId ?? '';
      notifier.chat(
        bookingId: bookingId.isEmpty ? n.rideId : bookingId,
        rideId: n.rideId,
        title: title,
        body: body,
      );
      return;
    }
    notifier.ride(rideId: n.rideId, title: title, body: body);
  }

  void markAllRead() {
    unread = 0;
    if (!_disposed) notifyListeners();
  }

  void dismissBanner() {
    banner = null;
    if (!_disposed) notifyListeners();
  }

  List<RideNotice> forRide(String rideId) =>
      events.where((RideNotice n) => n.rideId == rideId).toList();

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _rideSub?.cancel();
    _msgSub?.cancel();
    super.dispose();
  }
}

/// The bell: an icon with a count, opening the timeline.
class NotifyBell extends StatelessWidget {
  const NotifyBell({super.key, required this.hub, required this.onOpen});

  final NotifyHub hub;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: hub,
      builder: (BuildContext context, Widget? child) {
        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            IconButton(
              tooltip: T('الإشعارات', 'Notifications'),
              onPressed: onOpen,
              icon: const Icon(Icons.notifications_none),
            ),
            if (hub.unread > 0)
              Positioned(
                right: 4,
                top: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: C.red,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    hub.unread > 9 ? '٩+' : '${hub.unread}',
                    style: const TextStyle(
                        fontSize: 10,
                        color: Colors.white,
                        fontWeight: FontWeight.w800),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The banner that slides in over the app when something happens on a ride.
class NotifyBanner extends StatelessWidget {
  const NotifyBanner({
    super.key,
    required this.hub,
    required this.onTap,
  });

  final NotifyHub hub;
  final void Function(RideNotice notice) onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: hub,
      builder: (BuildContext context, Widget? child) {
        final RideNotice? n = hub.banner;
        if (n == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Material(
            color: n.color,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => onTap(n),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: <Widget>[
                    Icon(n.icon, color: Colors.white, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        T(n.ar, n.en),
                        style: const TextStyle(
                            fontSize: 12.5,
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            height: 1.4),
                      ),
                    ),
                    IconButton(
                      onPressed: hub.dismissBanner,
                      icon: const Icon(Icons.close, size: 18, color: Colors.white),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The timeline: every notice, newest first, with the time it happened.
class NoticesScreen extends StatelessWidget {
  const NoticesScreen({
    super.key,
    required this.hub,
    required this.onOpenRide,
  });

  final NotifyHub hub;
  final void Function(RideNotice notice) onOpenRide;

  @override
  Widget build(BuildContext context) {
    hub.markAllRead();
    return Scaffold(
      appBar: AppBar(title: Text(T('الإشعارات', 'Notifications'))),
      body: AnimatedBuilder(
        animation: hub,
        builder: (BuildContext context, Widget? child) {
          if (hub.events.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  T('مفيش إشعارات لسه. أي تغيير في رحلتك هيظهر هنا.',
                      'Nothing yet. Any change on your ride shows up here.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: C.muted, height: 1.6),
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: hub.events.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (BuildContext context, int i) {
              final RideNotice n = hub.events[i];
              return Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpenRide(n),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(n.icon, color: n.color, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(T(n.ar, n.en),
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      height: 1.5)),
                              const SizedBox(height: 4),
                              Text(clockTime(n.at),
                                  style: const TextStyle(
                                      fontSize: 11, color: C.muted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
