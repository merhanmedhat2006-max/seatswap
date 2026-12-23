import 'package:flutter/material.dart';

import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../skeletons.dart';
import 'chat.dart';
import 'live_map.dart';
import '../theme.dart';
import '../widgets.dart';
import '../errors.dart';
import '../place_field.dart';
import '../location.dart';
import '../placesearch.dart';
import '../placelabel.dart';

class DriverRidesScreen extends StatefulWidget {
  const DriverRidesScreen({super.key, required this.repo});

  final SeatRepo repo;

  @override
  State<DriverRidesScreen> createState() => _DriverRidesScreenState();
}

class _DriverRidesScreenState extends State<DriverRidesScreen> {
  List<Ride> _rides = <Ride>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final List<Ride> rides = await widget.repo.driverRides();
      if (mounted) {
        setState(() {
          // A finished or cancelled ride leaves the list: it is no longer
          // something the driver can act on.
          _rides = rides
              .where((Ride r) =>
                  r.status == 'scheduled' ||
                  r.status == 'boarding' ||
                  r.status == 'departed')
              .toList();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, friendly(e, fallback: T('مش قادر أجيب رحلاتك', 'Could not load your rides')));
      }
    }
  }

  /// Publishing needs the national ID, the licence and the car photo on file.
  /// The database enforces the same rule, so this is only the plain message.
  Future<bool> _documentsComplete() async {
    final Profile me = widget.repo.profile;
    final bool ok = me.idPath.isNotEmpty &&
        me.idStatus == 'approved' &&
        me.licencePath.isNotEmpty &&
        me.licenceStatus == 'approved' &&
        me.vehiclePath.isNotEmpty &&
        me.vehicleStatus == 'approved';
    if (!ok && mounted) {
      toast(
          context,
          T('لازم ترفع البطاقة والرخصة وصورة العربية الأول من صفحة حسابك',
              'Upload your ID, licence and car photo first, from your profile'));
    }
    return ok;
  }

  Future<void> _newRide() async {
    if (!await _documentsComplete() || !mounted) return;
    final bool? created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext context) => NewRideSheet(repo: widget.repo),
    );
    if (created == true) await _load();
  }

  String _editMessage(String reason) {
    switch (reason) {
      case 'seats_below_booked':
        return T('الكراسي أقل من الحجوزات الموجودة، زوّد العدد',
            'That is fewer seats than the bookings you already have');
      case 'seats_invalid':
        return T('عدد الكراسي لازم يكون ١ على الأقل', 'Seats must be at least 1');
      case 'price_invalid':
        return T('السعر مش صح', 'That fare is not valid');
      case 'depart_in_past':
        return T('الميعاد لازم يكون في المستقبل', 'The departure must be in the future');
      case 'ride_not_editable':
        return T('الرحلة دي مش قابلة للتعديل دلوقتي',
            'This ride can no longer be edited');
      default:
        return T('التعديل متمش', 'The change was not saved');
    }
  }

  Future<void> _editRide(Ride ride) async {
    final TextEditingController seats =
        TextEditingController(text: '${ride.seatsTotal}');
    final TextEditingController price =
        TextEditingController(text: ride.price.toStringAsFixed(0));
    DateTime when = ride.departAt;

    final bool? save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, void Function(void Function()) setSheet) =>
            Padding(
          padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 18,
              bottom: MediaQuery.of(context).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(T('تعديل الرحلة', 'Edit ride'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                T('محجوز ${ride.seatsTaken} كرسي، مينفعش تقل عن كده.',
                    '${ride.seatsTaken} seat(s) booked, the total cannot go below that.'),
                style: const TextStyle(fontSize: 11.5, color: C.muted),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: seats,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: T('عدد الكراسي', 'Total seats')),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: T('السعر (جنيه)', 'Fare (EGP)')),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  const Icon(Icons.schedule, size: 18, color: C.muted),
                  const SizedBox(width: 8),
                  Expanded(child: Text(dateTimeLabel(when))),
                  TextButton(
                    onPressed: () async {
                      final TimeOfDay? t = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.fromDateTime(when),
                      );
                      if (t == null) return;
                      setSheet(() {
                        when = DateTime(
                            when.year, when.month, when.day, t.hour, t.minute);
                      });
                    },
                    child: Text(T('تغيير الوقت', 'Change time')),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(T('إلغاء', 'Cancel')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(T('حفظ', 'Save')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (save != true) return;

    try {
      final String? reason = await widget.repo.updateRide(
        rideId: ride.id,
        seatsTotal: int.tryParse(seats.text.trim()) ?? ride.seatsTotal,
        price: double.tryParse(price.text.trim()) ?? ride.price,
        departAt: when,
      );
      if (!mounted) return;
      toast(
          context,
          reason == null
              ? T('الرحلة اتعدلت', 'Ride updated')
              : _editMessage(reason));
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل التعديل', 'Could not save')));
    }
  }

  /// Cancels a ride. The ride keeps its row and shows as cancelled here; its
  /// bookings are cancelled with it, and riders stop seeing it at all.
  Future<void> _cancelRide(Ride ride) async {
    int live = 0;
    try {
      final List<Booking> rows = await widget.repo.rideBookings(ride.id);
      live = rows
          .where((Booking b) => b.status == 'confirmed' || b.status == 'waitlisted')
          .length;
    } catch (_) {
      if (mounted) {
        toast(context,
            T('مش قادر أقرأ حجوزات الرحلة', 'Could not read the ride bookings'));
      }
      return;
    }
    if (!mounted) return;

    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(T('إلغاء الرحلة', 'Cancel ride')),
        content: Text(
          live == 0
              ? T('الرحلة هتتلغي وهتفضل في قائمتك بحالة ملغية. مش هتظهر للركاب تاني.',
                  'The ride will be cancelled and stays in your list marked cancelled. Riders will not see it again.')
              : T('الرحلة هتتلغي، و$live حجز عليها هيتلغي معاها. الركاب هيشوفوا حجزهم ملغي، والمحادثة والموقع هيقفلوا على الرحلة دي.',
                  'The ride will be cancelled and its $live booking(s) cancelled with it. Riders will see their booking as cancelled, and chat and live location close for this ride.'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(T('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: C.red),
            child: Text(T('الغي الرحلة', 'Cancel ride')),
          ),
        ],
      ),
    );
    if (go != true) return;

    try {
      await widget.repo.setRideStatus(ride.id, 'cancelled');
      if (mounted) {
        toast(
            context,
            live == 0
                ? T('الرحلة اتلغت', 'Ride cancelled')
                : T('الرحلة اتلغت و$live حجز معاها',
                    'Ride cancelled with $live booking(s)'));
      }
      await _load();
    } catch (e) {
      if (mounted) {
        toast(context, friendly(e, fallback: T('فشل إلغاء الرحلة', 'Could not cancel the ride')));
      }
    }
  }

  Future<void> _setStatus(Ride ride, String status) async {
    try {
      await widget.repo.setRideStatus(ride.id, status);
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل التحديث', 'Update failed')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newRide,
        backgroundColor: C.navy,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: Text(T('انشر كراسي', 'Post seats')),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        color: C.cyan,
        child: _loading
            ? const ListSkeleton(count: 3)
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                children: <Widget>[
                  Text(T('رحلاتي', 'My rides'),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    T('انشر الكراسي الفاضية، تابع الحجوزات، وسجّل التحرك والوصول.',
                        'Post empty seats, follow the bookings, and mark pickup and arrival.'),
                    style: const TextStyle(fontSize: 12.5, color: C.muted, height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  if (_rides.isEmpty)
                    EmptyState(
                      icon: Icons.add_road_outlined,
                      title: T('مفيش رحلات منشورة', 'No rides published yet'),
                      subtitle: T('اضغط "انشر كراسي" وحدد الخط والميعاد والسعر',
                          'Tap "Post seats" and set the route, time and price'),
                    )
                  else
                    ..._rides.map((Ride r) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _rideCard(r),
                        )),
                ],
              ),
      ),
    );
  }

  Widget _rideCard(Ride ride) {
    final double fill =
        ride.seatsTotal == 0 ? 0 : ride.seatsTaken / ride.seatsTotal;
    return SsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: DirectionText(
                    from: ride.fromLabel,
                    to: ride.toLabel,
                    lat: ride.lat,
                    lng: ride.lng,
                    style: const TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w800)),
              ),
              if (ride.status == 'scheduled' || ride.status == 'boarding')
                IconButton(
                  tooltip: T('تعديل الرحلة', 'Edit ride'),
                  onPressed: () => _editRide(ride),
                  icon: const Icon(Icons.edit_outlined, size: 20, color: C.navy),
                ),
              if (ride.status != 'cancelled' && ride.status != 'arrived')
                IconButton(
                  tooltip: T('إلغاء الرحلة', 'Cancel ride'),
                  onPressed: () => _cancelRide(ride),
                  icon: const Icon(Icons.delete_outline, size: 20, color: C.red),
                ),
              Pill(
                text: ride.status == 'scheduled'
                    ? T('مجدولة', 'Scheduled')
                    : ride.status == 'boarding'
                        ? T('صعود', 'Boarding')
                        : ride.status == 'departed'
                            ? T('ماشية', 'Running')
                            : ride.status == 'arrived'
                                ? T('وصلت', 'Arrived')
                                : T('ملغية', 'Cancelled'),
                color: ride.status == 'arrived'
                    ? C.green
                    : ride.status == 'cancelled'
                        ? C.red
                        : C.navy,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
              '${dateTimeLabel(ride.departAt)} · ${ride.kindLabel}'
              '${ride.plate.isEmpty ? '' : ' · ${ride.plate}'}'
              '${ride.distanceFrom(widget.repo.profile) == null ? '' : ' · ${km(ride.distanceFrom(widget.repo.profile)!)}'}',
              style: const TextStyle(fontSize: 11.5, color: C.muted)),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: fill.clamp(0, 1),
              minHeight: 8,
              backgroundColor: C.line,
              valueColor: AlwaysStoppedAnimation<Color>(fill >= 1 ? C.green : C.cyan),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(T('${ride.seatsTaken} من ${ride.seatsTotal} محجوز',
                  '${ride.seatsTaken} of ${ride.seatsTotal} booked'),
                  style: const TextStyle(fontSize: 11.5, color: C.muted)),
              const Spacer(),
              if (ride.waitlistCount > 0)
                Pill(
                  text: T('${ride.waitlistCount} انتظار', '${ride.waitlistCount} waiting'),
                  color: C.amber,
                  small: true,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => RideManifestScreen(repo: widget.repo, ride: ride),
                      ),
                    );
                    _load();
                  },
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                  child: Text(T('الركاب', 'Passengers')),
                ),
              ),
              const SizedBox(width: 10),
              if (ride.status == 'scheduled')
                Expanded(
                  child: FilledButton(
                    onPressed: () => _setStatus(ride, 'boarding'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                    child: Text(T('احنا اتحركنا', 'We set off')),
                  ),
                )
              else if (ride.status == 'boarding')
                Expanded(
                  child: FilledButton(
                    onPressed: () => _setStatus(ride, 'departed'),
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(42),
                        backgroundColor: C.cyanDeep),
                    child: Text(T('بدأت الرحلة', 'Depart')),
                  ),
                )
              else if (ride.status == 'departed')
                Expanded(
                  child: FilledButton(
                    onPressed: () => _setStatus(ride, 'arrived'),
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(42),
                        backgroundColor: C.green),
                    child: Text(T('وصلنا', 'Arrived')),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class RideManifestScreen extends StatefulWidget {
  const RideManifestScreen({super.key, required this.repo, required this.ride});

  final SeatRepo repo;
  final Ride ride;

  @override
  State<RideManifestScreen> createState() => _RideManifestScreenState();
}

class _RideManifestScreenState extends State<RideManifestScreen> {
  List<Booking> _bookings = <Booking>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final List<Booking> list = await widget.repo.rideBookings(widget.ride.id);
      if (mounted) {
        setState(() {
          _bookings = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, friendly(e, fallback: T('مش قادر أجيب الركاب', 'Could not load passengers')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Booking> confirmed =
        _bookings.where((Booking b) => b.status == 'confirmed').toList();
    final List<Booking> waiting =
        _bookings.where((Booking b) => b.status == 'waitlisted').toList();
    return Scaffold(
      appBar: AppBar(title: Text(T('ركاب الرحلة', 'Ride passengers'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: C.cyan))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: <Widget>[
                SsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      DirectionText(
                          from: widget.ride.fromLabel,
                          to: widget.ride.toLabel,
                          lat: widget.ride.lat,
                          lng: widget.ride.lng,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(dateTimeLabel(widget.ride.departAt),
                          style: const TextStyle(fontSize: 12, color: C.muted)),
                      if (widget.ride.distanceFrom(widget.repo.profile) != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                              T('${km(widget.ride.distanceFrom(widget.repo.profile)!)} من موقعك',
                                  '${km(widget.ride.distanceFrom(widget.repo.profile)!)} from you'),
                              style: const TextStyle(fontSize: 12, color: C.navy)),
                        ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Pill(
                            text: T('${confirmed.length} مؤكد', '${confirmed.length} confirmed'),
                            color: C.green,
                          ),
                          const SizedBox(width: 8),
                          Pill(
                            text: T('${waiting.length} انتظار', '${waiting.length} waiting'),
                            color: C.amber,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => LiveRideMapScreen(
                                    repo: widget.repo,
                                    ride: widget.ride,
                                    counterpartName: T('الراكب', 'the rider'),
                                  ),
                                ),
                              ),
                              icon: const Icon(Icons.map_outlined, size: 18),
                              label: Text(T('الخريطة', 'Live map')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SectionTitle(T('المؤكدين', 'Confirmed')),
                if (confirmed.isEmpty)
                  Text(T('لسه محدش حجز', 'No bookings yet'),
                      style: const TextStyle(fontSize: 12.5, color: C.muted))
                else
                  ...confirmed.map((Booking b) => _row(b, true)),
                if (waiting.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 16),
                  SectionTitle(T('قائمة الانتظار', 'Waitlist')),
                  ...waiting.map((Booking b) => _row(b, false)),
                ],
              ],
            ),
    );
  }

  String _pickupMessage(String reason) {
    switch (reason) {
      case 'wrong_code':
        return T('الكود غلط، مفيش تحرك', 'Wrong code, nothing was recorded');
      case 'too_many_attempts':
        return T('محاولات كتير غلط. استنى ٥ دقايق وجرب تاني',
            'Too many wrong attempts. Wait five minutes and try again');
      case 'ride_not_boarding':
        return T('ابدأ الرحلة الأول (اتحركنا أو ماشية) قبل ما تسجل التحرك',
            'Start the ride first (set off or running) before recording it');
      case 'booking_not_boardable':
        return T('الحجز ده مش مؤكد، مينفعش يتسجل صعوده',
            'This booking is not confirmed, so it cannot be boarded');
      case 'no_boarding_code':
        return T('مفيش كود على الحجز ده', 'This booking has no code');
      default:
        return T('التحرك متسجلش', 'Nothing was recorded');
    }
  }

  /// Boarding asks for the six-digit code the rider has. A wrong code does not
  /// confirm anything: the database refuses it and counts the miss.
  Future<void> _board(Booking b) async {
    final TextEditingController code = TextEditingController();
    final String? entered = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(T('تسجيل صعود ${b.riderName.isEmpty ? 'الراكب' : b.riderName}',
            'Boarding ${b.riderName.isEmpty ? 'the rider' : b.riderName}')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              T('اسأل ${b.riderName.isEmpty ? 'الراكب' : b.riderName} عن الكود السداسي اللي عنده في الحجز.',
                  'Ask ${b.riderName.isEmpty ? 'the rider' : b.riderName} for the six-digit code on their booking.'),
              style: const TextStyle(fontSize: 12.5, color: C.muted, height: 1.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              decoration: InputDecoration(
                labelText: T('الكود', 'Code'),
                counterText: '',
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(T('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(code.text.trim()),
            child: Text(T('تأكيد', 'Confirm')),
          ),
        ],
      ),
    );
    if (entered == null || entered.isEmpty) return;

    try {
      final String? reason = await widget.repo.markPickup(b.id, entered);
      if (!mounted) return;
      if (reason == null) {
        toast(context, T('اتسجل إننا اتحركنا', 'Recorded: we set off'));
      } else {
        toast(context, _pickupMessage(reason));
      }
      await _load();
    } catch (e) {
      if (mounted) {
        toast(context, friendly(e, fallback: T('مش قادر أسجل التحرك', 'Could not record it')));
      }
    }
  }

  Widget _row(Booking b, bool canAct) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SsCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: <Widget>[
            CircleAvatar(
              radius: 16,
              backgroundColor: C.navy.withValues(alpha: 0.08),
              child: Text(
                b.riderName.isEmpty ? '?' : b.riderName.substring(0, 1),
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w800, color: C.navy),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(b.riderName.isEmpty ? T('راكب', 'Rider') : b.riderName,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w700)),
                  Text(
                    b.seatNo == null
                        ? b.statusLabel
                        : (b.seatCount > 1
                                ? T('${b.seatCount} مقاعد (${b.seatsLabel})',
                                    '${b.seatCount} seats (${b.seatsLabel})')
                                : '${T('كرسي', 'Seat')} ${b.seatNo}') +
                            ' · ${b.statusLabel}'
                            '${b.pickedUp ? ' · ${T('اتحركنا', 'set off')}' : ''}',
                    style: const TextStyle(fontSize: 11.5, color: C.muted),
                  ),
                  if (placeName(b.pickupLabel).isNotEmpty)
                    Text(
                      '${T('بيصعد من', 'Picks up at')}: ${placeName(b.pickupLabel)}',
                      style: const TextStyle(fontSize: 10.5, color: C.muted),
                    ),
                  // The driver sees the same breakdown the rider agreed to: the
                  // fare, and the detour it includes.
                  if (b.surcharge > 0)
                    Text(
                      T(
                          '+${b.offrouteKm.toStringAsFixed(1)} كم برّه الخط · +${money(b.surcharge)} · الإجمالي ${money(b.amount)}',
                          '+${b.offrouteKm.toStringAsFixed(1)} km off the route · +${money(b.surcharge)} · total ${money(b.amount)}'),
                      style: const TextStyle(fontSize: 10.5, color: C.amber),
                    )
                  else if (b.amount > 0)
                    Text(
                      T('على الخط · ${money(b.amount)}', 'On the route · ${money(b.amount)}'),
                      style: const TextStyle(fontSize: 10.5, color: C.green),
                    ),
                  if (b.paymentMethod.isNotEmpty)
                    Text(
                      '${paymentLabel(b)} · ${paymentStatusLabel(b)}',
                      style: const TextStyle(fontSize: 10.5, color: C.amber),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: T('محادثة', 'Chat'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RideChatScreen(
                    repo: widget.repo,
                    bookingId: b.id,
                    counterpartName:
                        b.riderName.isEmpty ? T('الراكب', 'the rider') : b.riderName,
                  ),
                ),
              ),
              icon: const Icon(Icons.chat_bubble_outline,
                  size: 20, color: C.navy),
            ),
            if (canAct && !b.pickedUp)
              // Boarding and its code are one step: tapping this asks for the
              // rider's six-digit code right away, in the same dialog.
              TextButton.icon(
                onPressed: () => _board(b),
                style: TextButton.styleFrom(
                  foregroundColor: C.green,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.how_to_reg_outlined, size: 18),
                label: Text(T('ركب', 'Boarded'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            if (canAct)
              IconButton(
                tooltip: T('مش جاي', 'No show'),
                onPressed: () async {
                  await widget.repo.markNoShow(b.id);
                  if (!mounted) return;
                  toast(context, T('اتسجل عدم حضور، والكرسي اتحرر',
                      'Marked as no-show, the seat was released'));
                  _load();
                },
                icon: const Icon(Icons.person_off_outlined, color: C.red),
              ),
          ],
        ),
      ),
    );
  }
}

class NewRideSheet extends StatefulWidget {
  const NewRideSheet({super.key, required this.repo});

  final SeatRepo repo;

  @override
  State<NewRideSheet> createState() => _NewRideSheetState();
}

class _NewRideSheetState extends State<NewRideSheet> {
  final TextEditingController _from = TextEditingController(text: 'الشروق - الحي الأول');
  final TextEditingController _to = TextEditingController(text: 'الرحاب - البوابة ٤');
  final TextEditingController _stops = TextEditingController();
  final TextEditingController _operator = TextEditingController(text: 'مشروع الشروق');
  final TextEditingController _plate = TextEditingController();
  final TextEditingController _price = TextEditingController(text: '15');
  final TextEditingController _seats = TextEditingController(text: '14');
  String _kind = 'microbus';
  DateTime _departAt = DateTime.now().add(const Duration(hours: 2));
  // The points behind the two place fields: the line the microbus drives is
  // built from them, and the fare of every rider is measured against it.
  double? _fromLat;
  double? _fromLng;
  double? _toLat;
  double? _toLng;

  @override
  void initState() {
    super.initState();
    // The plate and the vehicle type live on the driver, so a ride he posts
    // inherits them instead of asking again.
    final Profile me = widget.repo.profile;
    if (me.plate.isNotEmpty) _plate.text = me.plate;
    if (me.vehicleType == 'bus' || me.vehicleType == 'microbus') {
      _kind = me.vehicleType;
    }
  }
  bool _busy = false;
  String? _error;

  /// Origin, the stops in the order they were typed, then the destination. A
  /// stop the map cannot place is skipped rather than guessed.
  Future<List<List<double>>?> _routePoints() async {
    final double fromLat = _fromLat ?? locationService.lat;
    final double fromLng = _fromLng ?? locationService.lng;
    final List<List<double>> points = <List<double>>[
      <double>[fromLat, fromLng],
    ];
    final PlaceSearch searcher = PlaceSearch();
    for (final String stop in _stops.text
        .split(',')
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)) {
      final List<PlaceSuggestion> found = await searcher.suggest(stop);
      if (found.isNotEmpty) {
        points.add(<double>[found.first.lat, found.first.lng]);
      }
    }
    if (_toLat != null && _toLng != null) {
      points.add(<double>[_toLat!, _toLng!]);
    } else {
      return null;
    }
    return points.length >= 2 ? points : null;
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _stops.dispose();
    _operator.dispose();
    _plate.dispose();
    _price.dispose();
    _seats.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final DateTime? date = await showDatePicker(
      context: context,
      initialDate: _departAt,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (date == null) return;
    if (!mounted) return;
    final TimeOfDay? time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_departAt),
    );
    setState(() {
      _departAt = DateTime(date.year, date.month, date.day,
          time?.hour ?? _departAt.hour, time?.minute ?? _departAt.minute);
    });
  }

  Future<void> _submit() async {
    final double price = double.tryParse(_price.text.trim()) ?? 0;
    final int seats = int.tryParse(_seats.text.trim()) ?? 0;
    if (_plate.text.trim().isEmpty) {
      setState(() => _error = T(
          'رقم اللوحة مطلوب. سجّله من صفحة حسابك الأول.',
          'A plate number is required. Set it on your profile first.'));
      return;
    }
    if (_from.text.trim().isEmpty || _to.text.trim().isEmpty || seats <= 0) {
      setState(() => _error = T('املأ الخط وعدد الكراسي', 'Fill the route and seat count'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repo.createRide(
        kind: _kind,
        from: _from.text.trim(),
        to: _to.text.trim(),
        stops: _stops.text
            .split(',')
            .map((String s) => s.trim())
            .where((String s) => s.isNotEmpty)
            .toList(),
        departAt: _departAt,
        price: price,
        seatsTotal: seats,
        plate: _plate.text.trim(),
        operatorName: _operator.text.trim(),
        lat: _fromLat ?? locationService.lat,
        lng: _fromLng ?? locationService.lng,
        routePoints: await _routePoints(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendly(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                    color: C.line, borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 14),
            Text(T('نشر كراسي فاضية', 'Post empty seats'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            SegmentedButton<String>(
              segments: <ButtonSegment<String>>[
                ButtonSegment<String>(
                    value: 'microbus', label: Text(T('ميكروباص', 'Microbus'))),
                ButtonSegment<String>(value: 'bus', label: Text(T('أتوبيس', 'Bus'))),
                ButtonSegment<String>(
                    value: 'campus', label: Text(T('جامعة', 'Campus'))),
              ],
              selected: <String>{_kind},
              onSelectionChanged: (Set<String> v) => setState(() => _kind = v.first),
            ),
            const SizedBox(height: 14),
            PlaceField(
              controller: _from,
              label: T('من', 'From'),
              hint: T('اكتب اسم المكان', 'Type a place name'),
              onPicked: (double lat, double lng) {
                _fromLat = lat;
                _fromLng = lng;
              },
            ),
            const SizedBox(height: 10),
            PlaceField(
              controller: _to,
              label: T('إلى', 'To'),
              hint: T('اكتب اسم المكان', 'Type a place name'),
              onPicked: (double lat, double lng) {
                _toLat = lat;
                _toLng = lng;
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _stops,
              decoration: InputDecoration(
                labelText: T('المواقف (بينهم فاصلة)', 'Stops (comma separated)'),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _operator,
              decoration: InputDecoration(labelText: T('اسم المشغل', 'Operator')),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _plate,
                    decoration: InputDecoration(labelText: T('رقم اللوحة', 'Plate')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _price,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: T('السعر', 'Price')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _seats,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: T('كراسي', 'Seats')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.schedule),
              label: Text(dateTimeLabel(_departAt)),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(fontSize: 12, color: C.red)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(T('نشر', 'Publish')),
            ),
          ],
        ),
      ),
    );
  }
}
