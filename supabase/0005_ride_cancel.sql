-- 0005_ride_cancel.sql
-- A ride is cancelled, never deleted. The row stays, its bookings are cancelled
-- with it so every rider still sees what they had, and the ride closes for new
-- bookings, chat and live locations.
--
-- The status value already exists in ride_status, so this only changes the
-- behaviour around it.
--
-- Idempotent: safe to run again.

-- ------------------------------------------------------------ no deletes -----
-- The driver cancels; nobody deletes a ride, so a ride with history can never
-- take its bookings away with it.
drop policy if exists rides_delete_own on public.rides;

-- ------------------------------------------- the transition cancels bookings -
-- Same function, same signature the app already calls. When the status becomes
-- cancelled, every live booking on the ride is cancelled with it. The booking
-- rows stay, with their fare and payment state untouched.
create or replace function public.driver_set_ride_status(p_ride_id uuid, p_status text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
  v_bookings int := 0;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if p_status not in ('scheduled', 'boarding', 'departed', 'arrived', 'cancelled') then
    raise exception 'bad_status';
  end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if v_ride.driver_id <> auth.uid() and not public.is_admin() then
    raise exception 'not_your_ride';
  end if;
  -- Cancelling is final: a cancelled ride cannot be reopened, through this RPC
  -- or any other path.
  if v_ride.status = 'cancelled' and p_status <> 'cancelled' then
    raise exception 'ride_cancelled';
  end if;

  perform set_config('seatswap.server', 'on', true);

  update public.rides set status = p_status::public.ride_status where id = p_ride_id;

  if p_status = 'arrived' then
    update public.bookings set status = 'completed'
     where ride_id = p_ride_id and status = 'confirmed';
  elsif p_status = 'cancelled' then
    update public.bookings
       set status = 'cancelled'
     where ride_id = p_ride_id
       and status in ('confirmed', 'waitlisted');
    get diagnostics v_bookings = row_count;
  end if;

  perform set_config('seatswap.server', 'off', true);

  return jsonb_build_object('status', p_status, 'bookings_cancelled', v_bookings);
end $$;

revoke all on function public.driver_set_ride_status(uuid, text) from public, anon;
grant execute on function public.driver_set_ride_status(uuid, text) to authenticated;

-- ------------------------------------------------ a cancelled ride is hidden -
-- A cancelled ride is hidden from new riders, not from the people who had a
-- seat: the driver still sees it, and so does a rider holding a booking on it,
-- so nobody's history loses the ride. The booking test is a definer helper
-- because a plain join to bookings inside this policy would recurse (bookings
-- policies read rides).
create or replace function public.holds_booking_on_ride(p_ride_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.bookings b
     where b.ride_id = p_ride_id and b.rider_id = auth.uid()
  );
$$;

revoke all on function public.holds_booking_on_ride(uuid) from public, anon;
grant execute on function public.holds_booking_on_ride(uuid) to authenticated;

drop policy if exists rides_select on public.rides;
create policy rides_select on public.rides
  for select to authenticated
  using (
    status <> 'cancelled'
    or driver_id = auth.uid()
    or public.holds_booking_on_ride(id)
  );

-- ------------------------------------------- status changes go through the RPC -
-- A driver can update his own ride row, but the status column is not his to
-- write directly: it changes only inside driver_set_ride_status (and the admin
-- path), which is what cancels the bookings. Without this a client could cancel
-- a ride without cancelling its bookings, or reopen a cancelled ride.
create or replace function public.rides_guard_status()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('seatswap.server', true), '') <> 'on'
     and not public.is_admin() then
    new.status := old.status;
  end if;
  return new;
end $$;

drop trigger if exists rides_status_guard on public.rides;
create trigger rides_status_guard
  before update on public.rides
  for each row execute function public.rides_guard_status();

-- --------------------------------------------------- a cancelled ride is shut -
-- No new booking on a cancelled ride, whatever the caller does.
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

-- Chat closes with the ride: no new message on a booking whose ride is
-- cancelled. The thread stays readable as history.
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

-- Live locations close with the ride too.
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
