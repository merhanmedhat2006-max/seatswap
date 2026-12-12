# SeatSwap

Smart Transit & Bus Sharing. A Flutter app with two interfaces - **rider** and
**driver** - on a Supabase backend (Postgres + Auth + Storage), plus a local
demo mode for showing the whole product without a server.

- Riders: find a nearby microbus or bus seat, book it, see the route, driver and
  arrival estimate, join the waitlist when a ride is full, and see how many
  people are waiting and where they sit in the queue.
- Students: the campus bus tab, a one-tap **Going / Not Going** check-in. Not
  Going releases the seat immediately to the first student on the waitlist.
- Drivers: sign up with a vehicle plate and type, upload a driving licence and
  see it read back from the private bucket, publish empty seats, see the
  manifest, mark pickup, no-show, departure and arrival.
- Location: the device fix with the runtime permission flow, real distances
  from where the rider is, distance sorting, and a keyless OpenStreetMap map to
  pick the location by hand when permission is refused.
- Ratings and commitment: riders rate the driver after a trip, late
  cancellations (-8) and no-shows (-15) lower the commitment score.
- Admin: reviews driver licences and approves or rejects them.

Arabic first (RTL), with an English toggle in the profile tab.

## Backend setup (one time)

1. Create a project on [supabase.com](https://supabase.com).
2. SQL Editor -> paste **`supabase/schema.sql`** -> Run. It creates the tables,
   row level security policies, the profile-on-signup trigger, the RPCs, the
   private `licences` storage bucket and its storage policies. It is safe to run
   more than once. An existing project that predates the vehicle columns takes
   **`supabase/0002_driver_vehicle.sql`** instead (idempotent ALTER + grants).
3. Auth -> Providers -> Email: leave *Confirm email* on if you want verified
   addresses. The app then tells the user to confirm before signing in.
4. Project Settings -> API: copy the **Project URL** and the **anon /
   publishable key**.

## Running the app

The project URL and key are build-time config; there is no key-entry screen in
the app:

```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<project>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon key>
```

A build without config shows a short error (no inputs) and still offers **demo
mode**, a local, seeded, offline version with a role switcher (rider / driver /
admin) so every flow can be shown on one phone. Demo mode never touches the
server, and its entry point is a small secondary action on the sign-in screen.

## Building the APK in CI

`.github/workflows/build-apk.yml` generates the Android platform folder for the
runner's Flutter version, patches the label, permissions and launcher icons
(`tool/patch_android.py`), builds a release APK and publishes it as a GitHub
release asset. Set the repository variables `SUPABASE_URL` and
`SUPABASE_ANON_KEY` (Settings -> Secrets and variables -> Actions -> Variables)
to bake the config in; the publishable key is safe to expose, the service key
never is.

## Layout

```
lib/main.dart              boot: config, Supabase, auth gate, shells
lib/location.dart          device fix, manual point, labelled fallback
lib/skeletons.dart         shimmer placeholders for loading lists and cards
lib/repo.dart              SeatRepo: SupabaseRepo (live) and DemoRepo (offline)
lib/models.dart            Profile, Ride, Booking, CampusTrip, results
lib/screens/               auth, rider, ride detail, bookings, campus, map
                           picker, driver, admin, profile, shells
lib/i18n.dart              Arabic/English strings and date/money helpers
lib/theme.dart             brand colours from the logo
supabase/schema.sql        the whole backend in one file
supabase/0002_driver_vehicle.sql   plate + vehicle type on an existing project
tool/patch_android.py      Android manifest, permissions, icons, release lint
assets/logo/               logo and wordmark
assets/android_res/res/        launcher icons (legacy + adaptive)
```

## Notes

- Release lint (`lintVital*`) is disabled in CI: AGP's JavaDoc parser crashes on
  one plugin's Java sources and fails the build. `flutter analyze` still runs.
- A release APK built this way is signed with the debug key, which is fine for
  sideloading and demos, not for the Play Store.
- The waitlist is visible as counts and your own queue position only. Other
  riders' names are never returned by the API.
- Screen transitions are one shared fade-through (`SeatSwapPageTransition` in
  `lib/theme.dart`); loading states are shimmer skeletons sized like the real
  cards, so nothing jumps when data lands.
