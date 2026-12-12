-- 0008_driver_stats.sql
-- A driver's completed-ride count, computed in one query by the database.
--
-- A trip counts as completed when the ride reached status 'arrived': that is
-- how the app records a finished trip (driver_set_ride_status sets the ride to
-- arrived and its confirmed bookings to completed). A cancelled ride never
-- counts.
--
-- Idempotent: safe to run again.

create or replace view public.driver_stats as
  select r.driver_id,
         count(*) filter (where r.status = 'arrived')::int as rides_done,
         count(*) filter (where r.status in ('scheduled', 'boarding', 'departed'))::int
           as rides_open
    from public.rides r
   group by r.driver_id;

grant select on public.driver_stats to authenticated;
revoke all on public.driver_stats from anon;
