import 'dart:async';

import 'location.dart';
import 'models.dart';
import 'repo.dart';

/// Location sharing that nobody has to remember to switch on.
///
/// The driver shares for the whole active ride and the rider from the moment of
/// booking until they tap "نزلت", so the other side always sees them without
/// anyone opening a screen first. The server decides who may read a point; this
/// only keeps the two sides publishing while the app is open.
class SharingService {
  Timer? _timer;
  SeatRepo? _repo;

  /// Rides where this person ended their own sharing. A stop is remembered
  /// until they turn it back on, so a tick never undoes their choice.
  final Set<String> stopped = <String>{};

  /// Ride ids that were pushed on the last tick, for the UI to know what is
  /// live without asking the database.
  final Set<String> sharing = <String>{};

  bool get isRunning => _timer != null;

  void start(SeatRepo repo) {
    _repo = repo;
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) => tick());
    tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    sharing.clear();
  }

  void noteStopped(String rideId) {
    stopped.add(rideId);
    sharing.remove(rideId);
  }

  void noteResumed(String rideId) {
    stopped.remove(rideId);
  }

  /// One pass: work out which rides this person is on, and publish their
  /// position for each. Runs every 20 seconds while the app is open.
  Future<void> tick() async {
    final SeatRepo? repo = _repo;
    if (repo == null) return;
    if (locationService.permissionDenied) return;
    final List<String> rides = <String>[];
    try {
      if (repo.profile.role == 'driver') {
        for (final Ride ride in await repo.driverRides()) {
          if (ride.status == 'scheduled' ||
              ride.status == 'boarding' ||
              ride.status == 'departed') {
            rides.add(ride.id);
          }
        }
      } else {
        for (final Booking b in await repo.myBookings()) {
          if (b.status == 'confirmed') rides.add(b.rideId);
        }
      }
    } catch (_) {
      return;
    }
    for (final String rideId in rides) {
      if (stopped.contains(rideId)) continue;
      try {
        await repo.pushLocation(rideId, locationService.lat, locationService.lng);
        sharing.add(rideId);
      } catch (e) {
        // The ride may have ended, or the person may have stopped sharing on
        // another device. Neither is worth a message; the stop is respected.
        if (e.toString().contains('sharing_stopped')) stopped.add(rideId);
        sharing.remove(rideId);
      }
    }
  }
}

final SharingService sharingService = SharingService();
