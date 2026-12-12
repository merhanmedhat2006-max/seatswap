-- 0005_ride_delete.sql
-- The driver can delete his own ride, and everything that hangs off it goes
-- with it. Nothing is marked cancelled: the ride is gone.
--
-- Cascade map, from schema.sql and 0003:
--   bookings.ride_id          -> rides(id) on delete cascade
--   ratings.ride_id           -> rides(id) on delete cascade
--   ride_locations.ride_id    -> rides(id) on delete cascade
--   ride_messages.booking_id  -> bookings(id) on delete cascade
-- so deleting the ride removes its bookings, ratings and live locations, and
-- each booking takes its chat thread with it. No orphan rows are left, and
-- Postgres does it in the same statement.
--
-- Idempotent: safe to run again.

-- Only the ride's own driver may delete it: the policy is the whole rule, and a
-- delete from anyone else simply matches no rows.
drop policy if exists rides_delete_own on public.rides;
create policy rides_delete_own on public.rides
  for delete to authenticated
  using (driver_id = auth.uid());

-- A cancelled ride stays closed for new bookings, chat and locations, in case a
-- ride is ever cancelled through driver_set_ride_status. (Kept from the earlier
-- draft of this migration; harmless for deletes.)
create or replace function public.bookings_guard_ride_open()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (
    select 1 from public.rides r
     where r.id = new.ride_id and r.status = 'cancelled'
  ) then
    raise exception 'ride_cancelled';
  end if;
  return new;
end $$;

drop trigger if exists bookings_ride_open on public.bookings;
create trigger bookings_ride_open
  before insert on public.bookings
  for each row execute function public.bookings_guard_ride_open();

create or replace function public.ride_messages_guard_open()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (
    select 1
      from public.bookings b
      join public.rides r on r.id = b.ride_id
     where b.id = new.booking_id and r.status = 'cancelled'
  ) then
    raise exception 'ride_cancelled';
  end if;
  return new;
end $$;

drop trigger if exists ride_messages_open on public.ride_messages;
create trigger ride_messages_open
  before insert on public.ride_messages
  for each row execute function public.ride_messages_guard_open();

create or replace function public.ride_locations_guard_open()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (
    select 1 from public.rides r
     where r.id = new.ride_id and r.status = 'cancelled'
  ) then
    raise exception 'ride_cancelled';
  end if;
  return new;
end $$;

drop trigger if exists ride_locations_open on public.ride_locations;
create trigger ride_locations_open
  before insert or update on public.ride_locations
  for each row execute function public.ride_locations_guard_open();

-- The cancel RPC from the earlier draft is not part of this feature.
drop function if exists public.driver_cancel_ride(uuid);
