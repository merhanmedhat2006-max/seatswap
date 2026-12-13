import 'package:flutter/material.dart';

import '../i18n.dart';
import '../models.dart';
import '../notify.dart';
import '../repo.dart';
import '../sharing.dart';
import '../notify_system.dart';
import '../theme.dart';
import '../widgets.dart';
import 'admin.dart';
import 'campus.dart';
import 'chat.dart';
import 'driver.dart';
import 'my_bookings.dart';
import 'profile.dart';
import 'ride_detail.dart';
import 'rider_home.dart';

class RiderShell extends StatefulWidget {
  const RiderShell({
    super.key,
    required this.repo,
    required this.onSignOut,
    this.onExitDemo,
    this.banner,
    this.extraActions = const <Widget>[],
  });

  final SeatRepo repo;
  final VoidCallback onSignOut;
  final VoidCallback? onExitDemo;
  final Widget? banner;
  final List<Widget> extraActions;

  @override
  State<RiderShell> createState() => _RiderShellState();
}

class _RiderShellState extends State<RiderShell> {
  int _index = 0;
  int _bookingsEpoch = 0;
  late final NotifyHub _hub = NotifyHub(widget.repo);

  @override
  void initState() {
    super.initState();
    // Sharing starts by itself: a booked rider shows on the driver's map
    // without opening any screen or tapping anything.
    sharingService.start(widget.repo);
    // A tapped notification lands here: the thread for a message, this list for
    // a ride status change.
    activeRepo = widget.repo;
    notifier.openChat = (NavigatorState nav, SeatRepo repo, String bookingId,
        String rideId) {
      nav.push(MaterialPageRoute<void>(
        builder: (_) => RideChatScreen(
          repo: repo,
          bookingId: bookingId,
          counterpartName: '',
        ),
      ));
    };
    notifier.openRides = (NavigatorState nav, SeatRepo repo) {
      nav.push(MaterialPageRoute<void>(
        builder: (_) => MyBookingsScreen(repo: repo),
      ));
    };
    _hub.start();
    // One Arabic explanation, the first time she is in the app.
    // Demo mode is not an account, so it never asks for the permission.
    if (!widget.repo.isDemo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifier.askWithExplanation(context);
      });
    }
  }

  @override
  void dispose() {
    sharingService.stop();
    _hub.dispose();
    super.dispose();
  }

  void _openNotice(RideNotice n) {
    _hub.dismissBanner();
    final Ride? ride = _hub.rides[n.rideId];
    if (ride == null) {
      toast(context, T('الرحلة دي مش في قايمة رحلاتك', 'That ride is not in your list'));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RideDetailScreen(repo: widget.repo, ride: ride),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = <Widget>[
      RiderHome(
        repo: widget.repo,
        onOpenRide: (Ride ride) async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => RideDetailScreen(repo: widget.repo, ride: ride),
            ),
          );
          setState(() {});
        },
      ),
      // A key that changes when the tab is picked, so a booking made a moment
      // ago is in the list the moment she opens it, not only after a restart.
      MyBookingsScreen(key: ValueKey<int>(_bookingsEpoch), repo: widget.repo),
      CampusScreen(repo: widget.repo),
      ProfileScreen(
        repo: widget.repo,
        onSignOut: widget.onSignOut,
        onExitDemo: widget.onExitDemo,
      ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const BrandLockup(emblem: 28, fontSize: 19),
        actions: <Widget>[
          ...widget.extraActions,
          NotifyBell(
            hub: _hub,
            onOpen: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NoticesScreen(hub: _hub, onOpenRide: _openNotice),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (widget.banner != null) widget.banner!,
          NotifyBanner(hub: _hub, onTap: _openNotice),
          Expanded(child: IndexedStack(index: _index, children: pages)),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (int i) => setState(() {
          if (i == 1) _bookingsEpoch++;
          _index = i;
        }),
        backgroundColor: Colors.white,
        indicatorColor: C.cyan.withValues(alpha: 0.14),
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home, color: C.navy),
            label: T('الرئيسية', 'Home'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.confirmation_number_outlined),
            selectedIcon: const Icon(Icons.confirmation_number, color: C.navy),
            label: T('حجوزاتي', 'Bookings'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.school_outlined),
            selectedIcon: const Icon(Icons.school, color: C.navy),
            label: T('الجامعة', 'Campus'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person, color: C.navy),
            label: T('حسابي', 'Profile'),
          ),
        ],
      ),
    );
  }
}

class DriverShell extends StatefulWidget {
  const DriverShell({
    super.key,
    required this.repo,
    required this.onSignOut,
    this.onExitDemo,
    this.banner,
    this.extraActions = const <Widget>[],
  });

  final SeatRepo repo;
  final VoidCallback onSignOut;
  final VoidCallback? onExitDemo;
  final Widget? banner;
  final List<Widget> extraActions;

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // The driver's phone publishes for the whole active ride, from the moment
    // the ride goes active, with nothing to switch on.
    sharingService.start(widget.repo);
    activeRepo = widget.repo;
    notifier.openChat = (NavigatorState nav, SeatRepo repo, String bookingId,
        String rideId) {
      nav.push(MaterialPageRoute<void>(
        builder: (_) => RideChatScreen(
          repo: repo,
          bookingId: bookingId,
          counterpartName: '',
        ),
      ));
    };
    notifier.openRides = (NavigatorState nav, SeatRepo repo) {
      nav.push(MaterialPageRoute<void>(
        builder: (_) => DriverRidesScreen(repo: repo),
      ));
    };
    // Demo mode is not an account, so it never asks for the permission.
    if (!widget.repo.isDemo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifier.askWithExplanation(context);
      });
    }
  }

  @override
  void dispose() {
    sharingService.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const BrandLockup(emblem: 28, fontSize: 19),
        actions: <Widget>[
          ...widget.extraActions,
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (widget.banner != null) widget.banner!,
          Expanded(
            child: IndexedStack(
              index: _index,
              children: <Widget>[
                DriverRidesScreen(repo: widget.repo),
                ProfileScreen(
                  repo: widget.repo,
                  onSignOut: widget.onSignOut,
                  onExitDemo: widget.onExitDemo,
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (int i) => setState(() => _index = i),
        backgroundColor: Colors.white,
        indicatorColor: C.cyan.withValues(alpha: 0.14),
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: const Icon(Icons.route_outlined),
            selectedIcon: const Icon(Icons.route, color: C.navy),
            label: T('رحلاتي', 'My rides'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person, color: C.navy),
            label: T('حسابي', 'Profile'),
          ),
        ],
      ),
    );
  }
}

class AdminShell extends StatelessWidget {
  const AdminShell({
    super.key,
    required this.repo,
    required this.onSignOut,
    this.banner,
    this.extraActions = const <Widget>[],
  });

  final SeatRepo repo;
  final VoidCallback onSignOut;
  final Widget? banner;
  final List<Widget> extraActions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const BrandLockup(emblem: 28, fontSize: 19),
        actions: <Widget>[
          ...extraActions,
          IconButton(
            onPressed: onSignOut,
            icon: const Icon(Icons.logout),
            tooltip: T('خروج', 'Sign out'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (banner != null) banner!,
          Expanded(child: AdminScreen(repo: repo)),
        ],
      ),
    );
  }
}

/// Local demo: one phone, three sides, no server.
class DemoShell extends StatefulWidget {
  const DemoShell({super.key, required this.onExit});

  final VoidCallback onExit;

  @override
  State<DemoShell> createState() => _DemoShellState();
}

class _DemoShellState extends State<DemoShell> {
  final DemoRepo _repo = DemoRepo();
  String _role = 'rider';

  void _switch(String role) {
    setState(() => _role = role);
    _repo.setRole(role == 'admin' ? 'driver' : role);
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> actions = <Widget>[
      PopupMenuButton<String>(
        onSelected: _switch,
        icon: const Icon(Icons.switch_account_outlined),
        tooltip: T('تبديل الواجهة', 'Switch side'),
        itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
              value: 'rider', child: Text(T('واجهة الراكب', 'Rider side'))),
          PopupMenuItem<String>(
              value: 'driver', child: Text(T('واجهة السائق', 'Driver side'))),
          PopupMenuItem<String>(
              value: 'admin', child: Text(T('لوحة الإدارة', 'Admin view'))),
        ],
      ),
    ];
    final Widget banner = DemoBanner(onExit: widget.onExit);
    if (_role == 'driver') {
      return DriverShell(
        repo: _repo,
        onSignOut: widget.onExit,
        onExitDemo: widget.onExit,
        banner: banner,
        extraActions: actions,
      );
    }
    if (_role == 'admin') {
      return AdminShell(
        repo: _repo,
        onSignOut: widget.onExit,
        banner: banner,
        extraActions: actions,
      );
    }
    return RiderShell(
      repo: _repo,
      onSignOut: widget.onExit,
      onExitDemo: widget.onExit,
      banner: banner,
      extraActions: actions,
    );
  }
}
