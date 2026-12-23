import 'package:flutter_test/flutter_test.dart';
import 'package:seatswap/fare.dart';
import 'package:seatswap/repo.dart';

void main() {
  test('full ride queues one rider and cancels exactly once', () async {
    final repo = DemoRepo();
    addTearDown(repo.dispose);
    final result = await repo.book('ride-4');
    expect(result.status, 'waitlisted');
    expect(result.myPosition, 4);
    final booking = (await repo.myBookings()).singleWhere((b) => b.rideId == 'ride-4');
    expect((await repo.cancel(booking.id)).seatFreed, isFalse);
    expect((await repo.cancel(booking.id)).late, isFalse);
    expect((await repo.rides()).singleWhere((r) => r.id == 'ride-4').isFull, isTrue);
  });

  test('opening capacity promotes the queue in order without duplicate seats', () async {
    final repo = DemoRepo();
    addTearDown(repo.dispose);
    repo.setRole('driver');
    expect(await repo.updateRide(rideId: 'ride-4', seatsTotal: 16, price: 12,
        departAt: DateTime.now().add(const Duration(hours: 1))), isNull);
    final riders = await repo.rideBookings('ride-4');
    expect(riders.map((b) => b.seatNo), [15, 16, null]);
    expect(await repo.waitlistCount('ride-4'), 1);
    await repo.markNoShow(riders.first.id);
    final updated = await repo.rideBookings('ride-4');
    expect(updated.last.seatNo, 15);
    expect(await repo.waitlistCount('ride-4'), 0);
  });

  test('group booking, duplicate tap and cancellation preserve capacity', () async {
    final repo = DemoRepo();
    addTearDown(repo.dispose);
    final ride = (await repo.rides()).singleWhere((r) => r.id == 'ride-6');
    final quote = await repo.quoteBooking(ride.id, null, null, seats: 3);
    expect(quote.total, ride.price * 3);
    expect((await repo.book(ride.id, seats: 3)).reason, 'quote_required');
    expect((await repo.book(ride.id, seats: 3, expectedAmount: 1)).reason, 'fare_changed');
    final booked = await repo.book(ride.id, seats: 3, expectedAmount: quote.total);
    expect(booked.seatNumbers.toSet(), hasLength(3));
    expect((await repo.book(ride.id)).seatNumbers, booked.seatNumbers);
    final b = (await repo.myBookings()).singleWhere((b) => b.rideId == ride.id);
    await repo.setPayment(b.id, 'cash');
    final paid = (await repo.myBookings()).singleWhere((row) => row.id == b.id);
    expect(paid.seatCount, 3);
    expect(paid.seatNumbers, booked.seatNumbers);
    expect(paid.amount, quote.total);
    expect((await repo.cancel(b.id)).seatFreed, isTrue);
    expect((await repo.rides()).singleWhere((r) => r.id == ride.id).seatsLeft, ride.seatsLeft);
  });

  test('boarding keeps the group, payment choice and pickup details', () async {
    final repo = DemoRepo();
    addTearDown(repo.dispose);
    await repo.setPayment('bk-1', 'wallet');
    repo.setRole('driver');
    expect(await repo.markPickup('bk-1', 'wrong'), 'wrong_code');
    expect(await repo.markPickup('bk-1', DemoRepo.demoBoardingCode), isNull);
    final group = (await repo.rideBookings('ride-2')).singleWhere((b) => b.id == 'bk-1');
    expect(group.pickedUp, isTrue);
    expect(group.seatNumbers, [15, 16]);
    expect(group.paymentMethod, 'wallet');
    expect(group.pickupLabel, isNotEmpty);
    expect(group.amount, 53);
  });

  test('an off-route group pays the same per-seat surcharge as a single rider', () {
    Quote fare(int count) => quoteFor(
      price: 10, seats: count, route: const [[30, 31], [30, 32]],
      pickupLat: 30.01, pickupLng: 31.5,
    );
    expect(fare(1).surcharge, greaterThan(0));
    expect(fare(3).surcharge, closeTo(fare(1).surcharge * 3, 0.001));
    expect(fare(3).total, closeTo(fare(1).total * 3, 0.001));
  });
}
