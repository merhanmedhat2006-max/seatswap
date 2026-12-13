import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';
import 'repo.dart';

/// The app's own navigator, so a tapped notification can open a screen.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// The repo of the shell that is on screen, so a tap knows what to open.
SeatRepo? activeRepo;

/// Which chat thread is open right now. A message in that thread is already in
/// front of her, so it does not also ring.
String? openChatBookingId;

/// System notifications, without Firebase.
///
/// What this can and cannot do: with no push service there is nothing to wake
/// the app, so a notification fires only while the app is running - in front or
/// in the background. With the app closed nothing arrives until it is opened
/// again. That limit is real and is not something this file can fix.
class SystemNotifier {
  SystemNotifier._();
  static final SystemNotifier instance = SystemNotifier._();

  static const String _chatChannel = 'seatswap_chat';
  static const String _rideChannel = 'seatswap_rides';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _asked = false;

  Future<void> init() async {
    if (_ready) return;
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    const AndroidInitializationSettings android =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const DarwinInitializationSettings ios = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const InitializationSettings settings =
        InitializationSettings(android: android, iOS: ios);
    try {
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: _onTap,
      );
      if (Platform.isAndroid) {
        final AndroidFlutterLocalNotificationsPlugin? android =
            _plugin.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        // Two channels, both high importance so they show as a heads-up banner
        // and make a sound instead of sitting silently in the shade.
        await android?.createNotificationChannel(const AndroidNotificationChannel(
          _chatChannel,
          'رسائل الرحلات',
          description: 'رسالة جديدة من السواق أو الراكب',
          importance: Importance.high,
          playSound: true,
        ));
        await android?.createNotificationChannel(const AndroidNotificationChannel(
          _rideChannel,
          'حالة الرحلة',
          description: 'الرحلة اتحركت، وصلت، خلصت أو اتلغت',
          importance: Importance.high,
          playSound: true,
        ));
      }
      _ready = true;
    } catch (_) {
      // No notification support on this device is not a crash.
      _ready = false;
    }
  }

  /// Asked in plain Arabic the first time something actually needs it.
  Future<bool> ensurePermission() async {
    await init();
    if (!_ready) return false;
    if (!Platform.isAndroid) return true;
    try {
      final AndroidFlutterLocalNotificationsPlugin? android =
          _plugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      final bool? granted = await android?.requestNotificationsPermission();
      _asked = true;
      return granted ?? true;
    } catch (_) {
      return false;
    }
  }

  bool get asked => _asked;

  /// The permission, asked in Arabic the first time something needs it. The
  /// system dialog that follows is the phone's own words; this one explains
  /// what it is for before that appears.
  Future<void> askWithExplanation(BuildContext context) async {
    if (kIsWeb) return;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('notif.asked') == true) return;
    if (!context.mounted) return;
    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(T('تنبيهات الرحلات', 'Ride notifications')),
        content: Text(
          T('عايزين نبلغك أول ما تيجي رسالة، أو الرحلة تتحرك أو توصل أو تتلغى. لازم تسمح بالإشعارات عشان ده يوصل لك.',
              'We want to tell you the moment a message arrives, or the ride sets off, arrives or is cancelled. Allow notifications so this reaches you.'),
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(T('مش دلوقتي', 'Not now'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(T('اسمح', 'Allow'))),
        ],
      ),
    );
    await prefs.setBool('notif.asked', true);
    if (go == true) await ensurePermission();
  }

  Future<void> chat({
    required String bookingId,
    required String rideId,
    required String title,
    required String body,
  }) async {
    // The thread on screen is already being read: no banner for it.
    if (openChatBookingId != null && openChatBookingId == bookingId) return;
    await _show(
      id: bookingId.hashCode & 0x7fffffff,
      channel: _chatChannel,
      title: title,
      body: body,
      payload: jsonEncode(<String, String>{
        'kind': 'message',
        'bookingId': bookingId,
        'rideId': rideId,
      }),
    );
  }

  Future<void> ride({
    required String rideId,
    required String title,
    required String body,
  }) async {
    await _show(
      id: rideId.hashCode & 0x7fffffff,
      channel: _rideChannel,
      title: title,
      body: body,
      payload: jsonEncode(<String, String>{'kind': 'ride', 'rideId': rideId}),
    );
  }

  Future<void> _show({
    required int id,
    required String channel,
    required String title,
    required String body,
    required String payload,
  }) async {
    await init();
    if (!_ready) return;
    if (!await ensurePermission()) return;
    final AndroidNotificationDetails android = AndroidNotificationDetails(
      channel,
      channel == _chatChannel ? 'رسائل الرحلات' : 'حالة الرحلة',
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
      // One notification per conversation or per ride: the next message on the
      // same thread replaces it instead of stacking a pile.
      onlyAlertOnce: false,
      styleInformation: BigTextStyleInformation(body),
    );
    try {
      await _plugin.show(
        id,
        title,
        body,
        NotificationDetails(
          android: android,
          iOS: const DarwinNotificationDetails(presentSound: true),
        ),
        payload: payload,
      );
    } catch (_) {
      // A refused notification must never break the app.
    }
  }

  void _onTap(NotificationResponse response) {
    final String? payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(jsonDecode(payload) as Map);
    } catch (_) {
      return;
    }
    final NavigatorState? nav = appNavigatorKey.currentState;
    final SeatRepo? repo = activeRepo;
    if (nav == null || repo == null) return;
    final String kind = '${data['kind'] ?? ''}';
    final String rideId = '${data['rideId'] ?? ''}';
    final String bookingId = '${data['bookingId'] ?? ''}';
    // The tap opens where the thing lives: the thread for a message, the ride
    // list (with that ride in it) for a status change.
    final void Function(NavigatorState, SeatRepo, String, String)? chat = openChat;
    final void Function(NavigatorState, SeatRepo)? rides = openRides;
    if (kind == 'message' && bookingId.isNotEmpty && chat != null) {
      chat(nav, repo, bookingId, rideId);
    } else if (rides != null) {
      rides(nav, repo);
    }
  }

  /// Set by the shells, so a tap lands in the app that is already running.
  void Function(NavigatorState nav, SeatRepo repo, String bookingId, String rideId)?
      openChat;
  void Function(NavigatorState nav, SeatRepo repo)? openRides;
}

final SystemNotifier notifier = SystemNotifier.instance;

String notificationTitleFor(String kind) {
  switch (kind) {
    case 'message':
      return T('رسالة جديدة', 'New message');
    case 'departed':
      return T('الرحلة اتحركت', 'The ride set off');
    case 'arrived':
      return T('العربية وصلت', 'The car has arrived');
    case 'completed':
      return T('الرحلة خلصت', 'Ride completed');
    case 'cancelled':
      return T('الرحلة اتلغت', 'Ride cancelled');
    default:
      return T('SeatSwap', 'SeatSwap');
  }
}
