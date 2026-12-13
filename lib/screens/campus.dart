import 'package:flutter/material.dart';

import '../i18n.dart';
import '../models.dart';
import '../repo.dart';
import '../skeletons.dart';
import '../theme.dart';
import '../widgets.dart';
import '../errors.dart';

class CampusScreen extends StatefulWidget {
  const CampusScreen({super.key, required this.repo});

  final SeatRepo repo;

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen> {
  List<CampusTrip> _trips = <CampusTrip>[];
  bool _loading = true;
  String? _busyTrip;
  bool _busyGoing = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final List<CampusTrip> trips = await widget.repo.campusTrips();
      if (mounted) {
        setState(() {
          _trips = trips;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, friendly(e, fallback: T('مش قادر أجيب رحلات الجامعة', 'Could not load campus trips')));
      }
    }
  }

  Future<void> _set(CampusTrip trip, bool going) async {
    setState(() {
      _busyTrip = trip.id;
      _busyGoing = going;
    });
    try {
      final AttendanceOutcome out = await widget.repo.setAttendance(trip.id, going);
      if (!mounted) return;
      String msg;
      if (going) {
        msg = out.state == 'going'
            ? T('تمام، كرسيك محجوز للجامعة', 'You are going, your seat is held')
            : T('الباص كامل، انتي في قائمة الانتظار', 'The bus is full, you are on the waitlist');
      } else {
        msg = T('تم تسجيل Not Going، والكرسي اتحرر', 'Not Going saved, the seat is released');
        if (out.promoted) {
          msg = T('تم تحرير الكرسي واتسلم لأول واحد في قائمة الانتظار',
              'Seat released and given to the first student on the waitlist');
        }
      }
      toast(context, msg);
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendly(e, fallback: T('فشل التسجيل', 'Could not save')));
    } finally {
      if (mounted) setState(() => _busyTrip = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      color: C.cyan,
      child: _loading
          ? const ListSkeleton(count: 2)
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: <Widget>[
                Text(T('باص الجامعة', 'Campus bus'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(
                  T('سجّلي Going أو Not Going قبل الرحلة، والكرسي بيتحرر فوراً لأول واحد في الانتظار.',
                      'Tap Going or Not Going before the trip. A released seat goes to the first student waiting.'),
                  style: const TextStyle(fontSize: 12.5, color: C.muted, height: 1.5),
                ),
                const SizedBox(height: 16),
                if (_trips.isEmpty)
                  EmptyState(
                    icon: Icons.school_outlined,
                    title: T('مفيش رحلات جامعة قريبة', 'No campus trips coming up'),
                    subtitle: T('أول ما تتنشر رحلة هتظهر هنا',
                        'Trips appear here as soon as they are published'),
                  )
                else
                  ..._trips.map((CampusTrip t) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _tripCard(t),
                      )),
              ],
            ),
    );
  }

  Widget _tripCard(CampusTrip trip) {
    final double fill = trip.capacity == 0 ? 0 : trip.goingCount / trip.capacity;
    final bool going = trip.myState == 'going';
    final bool notGoing = trip.myState == 'not_going';
    final bool waiting = trip.myState == 'waitlisted';
    final bool busy = _busyTrip == trip.id;
    return SsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: C.cyan.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.school_rounded, color: C.cyanDeep),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(trip.routeName,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('${dateTimeLabel(trip.departAt)} · ${relativeMinutes(trip.departAt)}',
                        style: const TextStyle(fontSize: 11.5, color: C.muted)),
                  ],
                ),
              ),
              if (trip.myState != 'none')
                Pill(
                  text: going
                      ? T('رايحة', 'Going')
                      : notGoing
                          ? T('مش رايحة', 'Not going')
                          : T('انتظار', 'Waiting'),
                  color: going
                      ? C.green
                      : notGoing
                          ? C.muted
                          : C.amber,
                ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: fill.clamp(0, 1),
              minHeight: 8,
              backgroundColor: C.line,
              valueColor: AlwaysStoppedAnimation<Color>(
                  fill >= 1 ? C.red : (fill > 0.8 ? C.amber : C.cyan)),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                T('${trip.goingCount} من ${trip.capacity} راكب',
                    '${trip.goingCount} of ${trip.capacity} seats'),
                style: const TextStyle(fontSize: 11.5, color: C.muted),
              ),
              const Spacer(),
              if (trip.waitlistCount > 0)
                Pill(
                  text: T('${trip.waitlistCount} في الانتظار', '${trip.waitlistCount} waiting'),
                  color: C.amber,
                  icon: Icons.hourglass_bottom,
                  small: true,
                ),
            ],
          ),
          if (waiting) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              T('انتي في قائمة الانتظار، أول ما كرسي يتحرر هتاخديه.',
                  'You are on the waitlist. The next released seat is yours.'),
              style: const TextStyle(fontSize: 11.5, color: C.amber, height: 1.4),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton(
                  onPressed: busy || going ? null : () => _set(trip, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: going ? C.green : C.navy,
                    minimumSize: const Size.fromHeight(44),
                  ),
                  child: busy && _busyGoing
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : Text(T('Going', 'Going')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: busy || notGoing ? null : () => _set(trip, false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    foregroundColor: C.red,
                    side: const BorderSide(color: C.line),
                  ),
                  child: Text(T('Not Going', 'Not Going')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
