# SeatSwap

[Open SeatSwap](https://merhanmedhat2006-max.github.io/seatswap/) · [Build and tests](https://github.com/merhanmedhat2006-max/seatswap/actions/workflows/pages.yml)

**جرّب التطبيق** من شاشة الدخول اختار **تجربة الوضع التجريبي**. جرّب حجز أكتر من كرسي، أو انضم لقائمة الانتظار في رحلة ممتلئة. من أيقونة تبديل الحساب اختار واجهة السائق أو المشرف.

Smart Transit & Bus Sharing. A Flutter app with two interfaces - **rider** and
**driver** - on a Supabase backend (Postgres + Auth + Storage), plus a local
demo mode for exploring rides and bookings without a Supabase account.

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

## Run locally

Use a stable Flutter SDK with Dart 3.14 or later, Chrome, and the dependencies in `pubspec.lock`. From the repository root run

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-fatal-infos lib test
flutter test
flutter run -d chrome
```

Choose **Open demo mode** on the setup screen. Demo changes stay in memory. External map tiles, search, routing and device location may require network access or permission. Live tracking links require Supabase. Payments record a method and status only. No money is collected.

## Connect Supabase

**New project** — Open the SQL Editor in a fresh Supabase project and run [schema.sql](supabase/schema.sql) once. This generated transaction includes the base tables, policies, storage buckets, booking and sharing functions and Realtime setup. Keep email confirmation enabled if you want verified signups.

**Existing project** — Back up first and check which scripts have already run. Apply only missing numbered scripts under `supabase/` in filename order, including both `0005` scripts, then [0014_multi_seat.sql](supabase/migrations/0014_multi_seat.sql) in one transaction. Do not replay the installer over a live database. For Realtime, check that `rides`, `ride_messages` and `ride_locations` are enabled under [Supabase Publications](https://supabase.com/docs/guides/realtime/subscribing-to-database-changes). Older installations may be missing `rides`.

Supply the project URL and publishable or legacy anon key at build time. Never use a service role or secret key in a client.

```sh
flutter run -d chrome --dart-define=SUPABASE_URL=https://PROJECT.supabase.co --dart-define=SUPABASE_ANON_KEY=PUBLIC_KEY
```

## Test the database

Edit `supabase/base.sql` or the numbered scripts, then regenerate the installer with `python tool/build_schema.py`. CI uses a disposable PostgreSQL instance with minimal Auth and Storage fixtures. It checks fare changes, group allocation, duplicate taps, waitlist promotion, link revocation and Realtime table registration. Never load `tool/db_test/bootstrap.sql` into Supabase or a shared database.

## Web deployment

Pushes to `main` build the app under `/seatswap/`. Pages deploys after the web and database checks succeed and the site artifact is available. Configure GitHub Pages to use GitHub Actions. The public tracking URL in `lib/sharing_link.dart` should match the deployed site when forking.

## Building the APK in CI

`.github/workflows/build-apk.yml` generates the Android platform folder for the
runner's Flutter version, patches the label, permissions and launcher icons
(`tool/patch_android.py`), builds a release APK and publishes it as a GitHub
release asset when manually dispatched. Configure the signing secrets `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` and `KEY_PASSWORD`. Set the repository variables `SUPABASE_URL` and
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
supabase/schema.sql        generated fresh-project installer
supabase/0002_driver_vehicle.sql   plate + vehicle type on an existing project
tool/patch_android.py      Android manifest, permissions, icons, release lint
assets/logo/               logo and wordmark
assets/android_res/res/        launcher icons (legacy + adaptive)
```

## Notes

- Release lint (`lintVital*`) is disabled in CI: AGP's JavaDoc parser crashes on
  one plugin's Java sources and fails the build. `flutter analyze` still runs.
- The automated Android check builds a debug APK without release credentials. Only the manual release workflow publishes signed artifacts.
- The waitlist is visible as counts and your own queue position only. Other
  riders' names are never returned by the API.
- Screen transitions are one shared fade-through (`SeatSwapPageTransition` in
  `lib/theme.dart`); loading states are shimmer skeletons sized like the real
  cards, so nothing jumps when data lands.
