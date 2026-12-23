import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../sharing_link.dart';

import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../skeletons.dart';
import '../theme.dart';
import '../widgets.dart';
import 'ride_detail.dart';
import 'chat.dart';
import '../errors.dart';
import '../placelabel.dart';

class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key, required this.repo});

  final SeatRepo repo;

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen> {
  Map<String, int> _unread = <String, int>{};
  /// The live tracking link for this booking's ride, if one exists. Kept here
  /// so the revoke button sits next to the share button.
  final Map<String, ShareState> _shares = {};
  /// A booking is past once its ride is finished or cancelled, or the booking
  /// itself is closed. Past rides stay as history, behind a collapsed section.
  bool _isPast(Booking b) {
    if (b.status == 'cancelled' || b.status == 'no_show' || b.status == 'completed') {
      return true;
    }
    final Ride? ride = b.ride;
    if (ride == null) return false;
    if (ride.status == 'cancelled') return true;
    // An arrived ride is not history for a rider who has not boarded yet: that
    // is exactly the moment they read their code out to the driver.
    if (ride.status == 'arrived') return b.pickedUp;
    return false;
  }

  List<Booking> get _current =>
      _bookings.where((Booking b) => !_isPast(b)).toList();

  List<Booking> get _past => _bookings.where(_isPast).toList();

  /// The rider's boarding code, shown on demand: it is what the driver types to
  /// confirm the pickup, so it stays out of sight until the rider asks for it.
  /// The driver is here: the rider reads the code out loud, the driver types it.
  /// Same code and same holder as before, just shown large enough to read.
  Future<void> _showBoardingNow(Booking b) async {
    String? code;
    try {
      code = await widget.repo.boardingCode(b.id);
    } catch (_) {
      code = null;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(T('دي الكود بتاعك', 'This is your code')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: C.bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: C.navy, width: 2),
              ),
              child: Text(
                code ??
                    T('الكود لسه مش جاهز، جرب تاني',
                        'The code is not ready yet, try again'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 10,
                    color: C.navy),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              T('قول الكود ده للسواق بصوت واضح. هو اللي بيكتبه عشان يسجل إنك ركبت.',
                  'Read this code out to the driver. The driver types it in to record that you boarded.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: C.ink, height: 1.6),
            ),
          ],
        ),
        actions: <Widget>[
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(T('تمام', 'Got it')),
          ),
        ],
      ),
    );
  }

  Future<void> _showCode(Booking b) async {
    String? code;
    try {
      code = await widget.repo.boardingCode(b.id);
    } catch (_) {
      code = null;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(T('كود الركوب', 'Your ride code')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              code ?? T('الكود لسه مش جاهز، جرب تاني', 'The code is not ready yet, try again'),
              style: const TextStyle(
                  fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 6),
            ),
            const SizedBox(height: 10),
            Text(
              T('قول الكود للسواق وقت ما تتحركوا. من غيره مش هيقدر يسجل التحرك.',
                  'Give this code to the driver when you set off. Without it the ride cannot be recorded.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: C.muted, height: 1.5),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(T('إغلاق', 'Close')),
          ),
        ],
      ),
    );
  }

  /// The consent line she has to see before a link that shows her live place
  /// exists at all.
  Future<bool> _consentToShare() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(T('لينك متابعة لايف', 'A live tracking link')),
        content: Text(
          T('أي حد معاه اللينك يقدر يشوف مكانك لايف لحد ما توقف أو تلغي أو الرحلة تخلص (٢٤ ساعة كحد أقصى).',
              'Anyone with the link can see your live location until you stop, revoke it, or the ride ends (24 hours at most).'),
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(T('لا', 'No'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(T('موافقة', 'Agree'))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _revokeShare(String rideId) async {
    final ShareState? live = _shares[rideId];
    if (live == null) return;
    final bool ok = await widget.repo.revokeRideShare(live.shareId);
    if (!mounted) return;
    if (ok) setState(() => _shares.remove(rideId));
    toast(
        context,
        ok
            ? T('اللينك اتلغى، محدش يقدر يتابع مكانك', 'The link is revoked, nobody can follow you now')
            : T('مش قادر ألغي اللينك دلوقتي', 'Could not revoke the link right now'));
  }

  /// A plain text summary through the phone's own share sheet.
  Future<void> _shareBooking(Booking b) async {
    final repo = widget.repo;
    final Ride? ride = b.ride;
    final StringBuffer text = StringBuffer()
      ..writeln(T('رحلة على SeatSwap', 'A ride on SeatSwap'));
    if (ride != null) {
      // The words that go to whoever she sends this to: a real origin or none.
      final String origin = await originName(
          stored: ride.fromLabel, lat: ride.lat, lng: ride.lng);
      final String dest = placeName(ride.toLabel);
      if (origin.isNotEmpty) {
        text.writeln(dest.isEmpty ? origin : '$origin ← $dest');
      } else if (dest.isNotEmpty) {
        text.writeln('→ $dest');
      }
      text.writeln(dateTimeLabel(ride.departAt));
      if (ride.driverName.isNotEmpty) {
        text.writeln('${T('السواق', 'Driver')}: ${ride.driverName}');
      }
      final String car = <String>[
        if (ride.driverVehicleType.isNotEmpty) vehicleLabel(ride.driverVehicleType) else ride.kindLabel,
        if (ride.plate.isNotEmpty) ride.plate,
      ].join(' · ');
      if (car.isNotEmpty) text.writeln('${T('العربية', 'Car')}: $car');
      final fare = b.amount > 0 ? b.amount : ride.price * b.seatCount;
      text.writeln('${T('السعر', 'Fare')}: ${money(fare)}');
      // A location, not just words: the pin opens in any maps app.
      final double? lat = ride.lat;
      final double? lng = ride.lng;
      if (lat != null && lng != null) {
        text.writeln('https://www.google.com/maps/search/?api=1&query=$lat,$lng');
      }
    }
    if (b.seatCount > 1) {
      text.writeln(T('مقاعد: ${b.seatCount} (${b.seatsLabel})',
          'Seats: ${b.seatCount} (${b.seatsLabel})'));
    } else if (b.seatNo != null) {
      text.writeln('${T('كرسي', 'Seat')}: ${b.seatNo}');
    }
    // The live tracking link: minted only after she agrees to the consent line,
    // and it goes in the message as text so she still chooses who gets it.
    if (!mounted) return;
    final ShareState? existing = _shares[b.rideId];
    RideShare? link;
    if (existing == null && !widget.repo.isDemo && b.status == 'confirmed' && !_isPast(b)) {
      if (!await _consentToShare() || !mounted) return;
      link = await widget.repo.createRideShare(b.rideId);
      if (link != null && mounted) {
        setState(() => _shares[b.rideId] = ShareState(shareId: link!.shareId, expiresAt: link.expiresAt));
      }
    }
    if (link != null) {
      text.writeln('');
      text.writeln(T('تابع الرحلة لايف من اللينك ده:', 'Follow the ride live here:'));
      text.writeln(link.url);
    }
    // She sees exactly what will go out before it goes: the share sheet opens
    // only after she confirms the words.
    final String body = text.toString().trim();
    if (!mounted) {
      if (link != null) await repo.revokeRideShare(link.shareId);
      return;
    }
    final bool? send = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(T('الرسالة اللي هتتبعت', 'The message you will send')),
        content: SingleChildScrollView(
          child: Text(body, style: const TextStyle(fontSize: 13, height: 1.5)),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(T('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(T('إرسال', 'Send')),
          ),
        ],
      ),
    );
    if (send != true) {
      if (link != null) {
        if (mounted) {
          await _revokeShare(b.rideId);
        } else {
          await repo.revokeRideShare(link.shareId);
        }
      }
      return;
    }
    try {
      final result = await SharePlus.instance.share(ShareParams(text: body));
      if (link != null && result.status == ShareResultStatus.dismissed) {
        if (mounted) {
          await _revokeShare(b.rideId);
        } else {
          await repo.revokeRideShare(link.shareId);
        }
      }
    } catch (e) {
      if (link != null && await repo.revokeRideShare(link.shareId) && mounted) {
        setState(() => _shares.remove(b.rideId));
      }
      if (mounted) {
        toast(context, friendly(e, fallback: T('مش قادر أفتح المشاركة', 'Could not open sharing')));
      }
    }
  }

  List<Booking> _bookings = <Booking>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final List<Booking> list = await widget.repo.myBookings();
      final Map<String, int> unread = await widget.repo.unreadCounts();
      if (!mounted) return;
      final active = list.where((b) => b.status == 'confirmed' && !_isPast(b));
      final links = await Future.wait(active.map((b) async =>
          MapEntry(b.rideId, await widget.repo.myRideShare(b.rideId))));
      if (mounted) {
        setState(() {
          for (final link in links) {
            if (link.value != null) _shares[link.key] = link.value!;
          }
          _shares.removeWhere((_, v) => v.expiresAt?.isBefore(DateTime.now()) ?? false);
          _unread = unread;
          _bookings = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, friendly(e, fallback: T('مش قادر أجيب الحجوزات', 'Could not load bookings')));
      }
    }
  }

  Future<void> _cancel(Booking b) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(T('إلغاء الحجز؟', 'Cancel this booking?')),
        content: Text(T(
            'لو الإلغاء قبل الرحلة بأقل من ساعة، درجة الالتزام بتنزل ٨ درجات.',
            'Cancelling less than an hour before departure lowers your commitment score by 8.')),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(T('رجوع', 'Back'))),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(T('إلغاء', 'Cancel booking'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final CancelOutcome out = await widget.repo.cancel(b.id);
      if (!mounted) return;
      String msg = T('اتلغى الحجز', 'Booking cancelled');
      if (out.promoted) {
        msg = T('الكرسي اتحول لأول واحد في قائمة الانتظار',
            'The seat went to the first rider on the waitlist');
      }
      toast(context, msg);
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل الإلغاء', 'Cancel failed')));
    }
  }

  Future<void> _rate(Booking b) async {
    int stars = 5;
    final TextEditingController comment = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, void Function(void Function()) setD) => AlertDialog(
          title: Text(T('قيّمي السواق', 'Rate the driver')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stars(
                value: stars.toDouble(),
                size: 32,
                onTap: (int v) => setD(() => stars = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: comment,
                decoration: InputDecoration(
                  hintText: T('تعليق (اختياري)', 'Comment (optional)'),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(T('إلغاء', 'Cancel'))),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(T('إرسال', 'Send'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await widget.repo.rate(b.rideId, stars, comment.text.trim().isEmpty ? null : comment.text.trim());
      if (!mounted) return;
      toast(context, T('شكراً على تقييمك', 'Thanks for rating'));
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل التقييم', 'Rating failed')));
    }
  }

  Widget _card(Booking b) {
    final Ride? ride = b.ride;
    final bool canRate = !b.rated &&
        b.status != 'waitlisted' &&
        b.status != 'cancelled' &&
        (ride == null ||
            ride.status == 'arrived' ||
                ride.departAt.isBefore(DateTime.now()));
    return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SsCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: ride == null
                                    ? Text(b.rideId,
                                        style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800))
                                    : DirectionText(
                                        from: ride.fromLabel,
                                        to: ride.toLabel,
                                        lat: ride.lat,
                                        lng: ride.lng,
                                        style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800),
                                      ),
                              ),
                              Pill(
                                text: b.statusLabel,
                                color: b.status == 'confirmed'
                                    ? C.green
                                    : b.status == 'waitlisted'
                                        ? C.amber
                                        : b.status == 'no_show'
                                            ? C.red
                                            : C.muted,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (ride != null)
                            Text(
                              '${dateTimeLabel(ride.departAt)} · ${ride.kindLabel}',
                              style: const TextStyle(fontSize: 12, color: C.muted),
                            ),
                          const SizedBox(height: 8),
                          if (ride != null && (_unread[b.id] ?? 0) > 0)
                              TextButton.icon(
                                icon: const Icon(Icons.chat_outlined),
                                label: Text(T('رسائل جديدة: ${_unread[b.id]}',
                                    'Unread messages: ${_unread[b.id]}')),
                                onPressed: () async {
                                  await Navigator.of(context).push(MaterialPageRoute<void>(
                                    builder: (_) => RideChatScreen(
                                      repo: widget.repo,
                                      bookingId: b.id,
                                      counterpartName: ride.driverName,
                                    ),
                                  ));
                                  if (mounted) await _load();
                                },
                              ),
                            if (b.paymentMethod.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                children: <Widget>[
                                  const Icon(Icons.payments_outlined,
                                      size: 15, color: C.muted),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${paymentLabel(b)} · ${paymentStatusLabel(b)}',
                                    style: const TextStyle(
                                        fontSize: 11.5, color: C.muted),
                                  ),
                                ],
                              ),
                            ),
                          if (ride != null &&
                              ride.status == 'arrived' &&
                              !b.pickedUp &&
                              b.status == 'confirmed')
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: C.navy,
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 14),
                                  ),
                                  onPressed: () => _showBoardingNow(b),
                                  icon: const Icon(Icons.directions_walk,
                                      size: 20),
                                  label: Text(
                                    T('ركبت - اعرض الكود للسواق', 'I boarded - show my code'),
                                    style: const TextStyle(
                                        fontSize: 14, fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ),
                            ),
                          Wrap(
                            children: <Widget>[
                              TextButton.icon(
                                onPressed: () => _showCode(b),
                                icon: const Icon(Icons.confirmation_number_outlined,
                                    size: 18),
                                label: Text(T('كود الصعود', 'Boarding code'),
                                    style: const TextStyle(fontSize: 12.5)),
                              ),
                              TextButton.icon(
                                onPressed: () => _shareBooking(b),
                                icon: const Icon(Icons.share_outlined, size: 18),
                                label: Text(T('شارك الرحلة', 'Share the ride'),
                                    style: const TextStyle(fontSize: 12.5)),
                              ),
                              // Killing the link sits right next to the button
                              // that made it: she should not have to hunt for it.
                              if (_shares.containsKey(b.rideId))
                                TextButton.icon(
                                  onPressed: () => _revokeShare(b.rideId),
                                  icon: const Icon(Icons.link_off, size: 18,
                                      color: C.red),
                                  label: Text(
                                      T('إلغاء اللينك', 'Revoke the link'),
                                      style: const TextStyle(
                                          fontSize: 12.5, color: C.red)),
                                ),
                            ],
                          ),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              if (b.seatNo != null)
                                Pill(
                                  text: b.seatCount > 1
                                      ? T('${b.seatCount} مقاعد · كراسي ${b.seatsLabel}',
                                          '${b.seatCount} seats · ${b.seatsLabel}')
                                      : T('كرسي ${b.seatNo}', 'Seat ${b.seatNo}'),
                                  color: C.navy,
                                  icon: Icons.event_seat_outlined,
                                  small: true,
                                ),
                              if (b.isActive)
                                TextButton(
                                  onPressed: () => _cancel(b),
                                  child: Text(T('إلغاء', 'Cancel')),
                                ),
                              if (canRate)
                                TextButton(
                                  onPressed: () => _rate(b),
                                  child: Text(T('قيّمي', 'Rate')),
                                ),
                              if (ride != null)
                                TextButton(
                                  onPressed: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => RideDetailScreen(
                                            repo: widget.repo, ride: ride),
                                      ),
                                    );
                                    _load();
                                  },
                                  child: Text(T('الرحلة', 'Ride')),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
  }
  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      color: C.cyan,
      child: _loading
          ? const ListSkeleton(count: 3)
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: <Widget>[
                const SizedBox(height: 4),
                Text(T('حجوزاتي', 'My bookings'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                if (_bookings.isEmpty)
                  EmptyState(
                    icon: Icons.event_seat_outlined,
                    title: T('مفيش حجوزات لسه', 'No bookings yet'),
                    subtitle: T('احجزي كرسي من الرئيسية وهيظهر هنا',
                        'Book a seat from Home and it will show up here'),
                  )
                else ...<Widget>[
                  ..._current.map(_card),
                  if (_past.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    Theme(
                      data: Theme.of(context)
                          .copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: EdgeInsets.zero,
                        title: Text(
                            T('رحلات سابقة (${_past.length})',
                                'Past rides (${_past.length})'),
                            style: const TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w800)),
                        children: _past.map(_card).toList(),
                      ),
                    ),
                  ],
                ],
              ],
            ),
    );
  }
}
