-- 0012_pickup_surcharge.sql
-- A microbus follows one route. A rider whose pickup sits on that route pays
-- the normal fare; a rider picked up off the line pays for the detour, and the
-- fare is fixed the moment the booking is made.
--
-- Three rules the server owns, not the app:
--   1. The pickup point is passed into book_seat() as a snapshot. Nothing reads
--      a location from the profile.
--   2. The total is written in exactly one place: the booking insert. The client
--      never supplies an amount.
--   3. Once written, amount, offroute_km and surcharge cannot change.
--
-- Idempotent: safe to run again.

-- ------------------------------------------------------------- the route ----
alter table public.rides add column if not exists route_line jsonb;
alter table public.rides add column if not exists route_km numeric(8, 2);

-- ----------------------------------------------------------- the booking ----
-- The pickup the rider chose, kept as a snapshot with the booking, plus the
-- detour and the money it added.
alter table public.bookings add column if not exists pickup_lat double precision;
alter table public.bookings add column if not exists pickup_lng double precision;
alter table public.bookings add column if not exists pickup_label text;
alter table public.bookings add column if not exists offroute_km numeric(6, 2)
  not null default 0 check (offroute_km >= 0);
alter table public.bookings add column if not exists surcharge numeric(10, 2)
  not null default 0 check (surcharge >= 0);
-- True on every booking written by this flow. Rows that existed before 0012 keep
-- false, so set_payment() can still fill their amount the way it always did.
alter table public.bookings add column if not exists fare_locked boolean
  not null default false;

-- --------------------------------------------------------- the arithmetic ---
-- The two numbers she set, in one place: on the route means within 500 m, and
-- every kilometre beyond that costs 5 جنيه.
create or replace function public.pickup_tolerance_km()
returns numeric language sql immutable as $$ select 0.5::numeric $$;

create or replace function public.pickup_surcharge_per_km()
returns numeric language sql immutable as $$ select 5.0::numeric $$;

-- Distance in km from a point to the ride's route line, to the nearest segment.
create or replace function public.point_to_route_km(
  p_route jsonb,
  p_lat double precision,
  p_lng double precision
)
returns numeric
language plpgsql immutable as $$
declare
  v_best double precision := null;
  v_n int;
  i int;
  a jsonb;
  b jsonb;
  alat double precision; alng double precision;
  blat double precision; blng double precision;
  dx double precision; dy double precision;
  t double precision;
  px double precision; py double precision;
  d double precision;
begin
  if p_route is null or jsonb_typeof(p_route) <> 'array' then return null; end if;
  v_n := jsonb_array_length(p_route);
  if v_n = 0 then return null; end if;
  if v_n = 1 then
    a := p_route -> 0;
    return public.point_to_route_km(jsonb_build_array(a, a), p_lat, p_lng);
  end if;
  for i in 0 .. v_n - 2 loop
    a := p_route -> i;
    b := p_route -> (i + 1);
    alat := (a ->> 0)::double precision; alng := (a ->> 1)::double precision;
    blat := (b ->> 0)::double precision; blng := (b ->> 1)::double precision;
    dy := 111320.0;
    dx := 111320.0 * cos(radians(p_lat));
    px := (p_lng - alng) * dx;
    py := (p_lat - alat) * dy;
    dx := (blng - alng) * dx;
    dy := (blat - alat) * dy;
    if (dx * dx + dy * dy) = 0 then
      d := sqrt(px * px + py * py);
    else
      t := (px * dx + py * dy) / (dx * dx + dy * dy);
      if t < 0 then t := 0; elsif t > 1 then t := 1; end if;
      d := sqrt((px - t * dx) * (px - t * dx) + (py - t * dy) * (py - t * dy));
    end if;
    if v_best is null or d < v_best then v_best := d; end if;
  end loop;
  return round((v_best / 1000.0)::numeric, 2);
end $$;

revoke all on function public.point_to_route_km(jsonb, double precision, double precision)
  from public, anon;
grant execute on function public.point_to_route_km(jsonb, double precision, double precision)
  to authenticated;

-- ------------------------------------------------- the one place fare is set -
-- Before insert: the detour comes from the pickup snapshot on the row itself,
-- and the total is written here and nowhere else. A client-supplied amount is
-- overwritten, so no phone can book itself a cheaper seat.
create or replace function public.booking_set_surcharge()
returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_route jsonb;
  v_price numeric;
  v_off numeric;
begin
  select r.route_line, r.price into v_route, v_price
    from public.rides r where r.id = new.ride_id;

  if v_route is null or new.pickup_lat is null or new.pickup_lng is null then
    new.offroute_km := 0;
    new.surcharge := 0;
  else
    v_off := public.point_to_route_km(v_route, new.pickup_lat, new.pickup_lng);
    if v_off is null then
      new.offroute_km := 0;
      new.surcharge := 0;
    else
      -- Only the distance beyond the tolerance is charged.
      v_off := greatest(0, v_off - public.pickup_tolerance_km());
      new.offroute_km := round(v_off, 2);
      new.surcharge := round(v_off * public.pickup_surcharge_per_km(), 2);
    end if;
  end if;

  -- The single authoritative total, whatever the caller sent.
  new.amount := coalesce(v_price, 0) + new.surcharge;
  new.fare_locked := true;
  return new;
end $$;

drop trigger if exists bookings_set_surcharge on public.bookings;
create trigger bookings_set_surcharge
  before insert on public.bookings
  for each row execute function public.booking_set_surcharge();

-- ------------------------------------------------------------ freeze it -----
-- The fare a rider agreed to cannot drift: total, detour and surcharge move
-- together or not at all.
create or replace function public.bookings_lock_fare()
returns trigger
language plpgsql as $$
begin
  -- Only rows written by this flow are frozen. A booking made before 0012 has
  -- no quote to protect and keeps taking payments the old way.
  if not old.fare_locked then return new; end if;
  if new.amount is distinct from old.amount
     or new.offroute_km is distinct from old.offroute_km
     or new.surcharge is distinct from old.surcharge
     or new.pickup_lat is distinct from old.pickup_lat
     or new.pickup_lng is distinct from old.pickup_lng
     or new.pickup_label is distinct from old.pickup_label
     or new.fare_locked is distinct from old.fare_locked then
    raise exception 'fare_is_fixed';
  end if;
  return new;
end $$;

drop trigger if exists bookings_lock_fare on public.bookings;
create trigger bookings_lock_fare
  before update on public.bookings
  for each row execute function public.bookings_lock_fare();

-- --------------------------------------------------------------- the quote -
-- What the rider is agreeing to, computed by the server so the preview and the
-- booking cannot disagree.
create or replace function public.quote_booking(
  p_ride_id uuid,
  p_pickup_lat double precision,
  p_pickup_lng double precision
)
returns jsonb
language plpgsql stable security invoker set search_path = public as $$
declare
  v_route jsonb;
  v_price numeric;
  v_status text;
  v_depart timestamptz;
  v_off numeric := 0;
  v_surcharge numeric := 0;
  v_on_route boolean := true;
begin
  select r.route_line, r.price, r.status, r.depart_at
    into v_route, v_price, v_status, v_depart
    from public.rides r where r.id = p_ride_id;
  if not found then raise exception 'ride_not_found'; end if;
  -- Only a ride that can still be booked can be quoted: a cancelled or closed
  -- ride answers nothing, the same way it does not appear in the list.
  if v_status not in ('scheduled', 'boarding') or v_depart < now() then
    raise exception 'ride_closed';
  end if;

  if v_route is not null and p_pickup_lat is not null and p_pickup_lng is not null then
    v_off := coalesce(public.point_to_route_km(v_route, p_pickup_lat, p_pickup_lng), 0);
    v_on_route := v_off <= public.pickup_tolerance_km();
    v_off := greatest(0, v_off - public.pickup_tolerance_km());
    v_surcharge := round(v_off * public.pickup_surcharge_per_km(), 2);
  end if;

  return jsonb_build_object(
    'price', coalesce(v_price, 0),
    'offroute_km', round(v_off, 2),
    'surcharge', v_surcharge,
    'total', coalesce(v_price, 0) + v_surcharge,
    'on_route', v_on_route,
    'tolerance_km', public.pickup_tolerance_km(),
    'per_km', public.pickup_surcharge_per_km());
end $$;

revoke all on function public.quote_booking(uuid, double precision, double precision)
  from public, anon;
grant execute on function public.quote_booking(uuid, double precision, double precision)
  to authenticated;

-- ----------------------------------------------------- booking, with pickup -
-- Same behaviour as before, with the pickup snapshot passed in. The old
-- one-argument signature is dropped so there is a single entry point and no
-- ambiguity about which one runs.
drop function if exists public.book_seat(uuid);

create or replace function public.book_seat(
  p_ride_id uuid,
  p_pickup_lat double precision default null,
  p_pickup_lng double precision default null,
  p_pickup_label text default null,
  p_expected_amount numeric default null
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
  v_existing public.bookings%rowtype;
  v_booking public.bookings%rowtype;
  v_seat int;
  v_held int;
  v_quote jsonb;
  v_total numeric;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if v_ride.driver_id = auth.uid() then raise exception 'cannot_book_own_ride'; end if;
  if v_ride.status not in ('scheduled', 'boarding') then raise exception 'ride_closed'; end if;
  if v_ride.depart_at < now() then raise exception 'ride_in_past'; end if;

  select * into v_existing from public.bookings
   where ride_id = p_ride_id and rider_id = auth.uid()
     and status in ('confirmed', 'waitlisted');
  if found then
    return jsonb_build_object(
      'status', v_existing.status,
      'seat_no', v_existing.seat_no,
      'already', true,
      'amount', v_existing.amount,
      'surcharge', v_existing.surcharge,
      'offroute_km', v_existing.offroute_km,
      'waitlisted_count', (select count(*) from public.bookings b
                            where b.ride_id = p_ride_id and b.status = 'waitlisted'),
      'my_position', public.my_waitlist_position(p_ride_id));
  end if;

  -- The rider agreed to a total. Recompute it the way the insert will, and
  -- refuse rather than quietly record a different price.
  v_quote := public.quote_booking(p_ride_id, p_pickup_lat, p_pickup_lng);
  v_total := (v_quote ->> 'total')::numeric;
  -- A surcharge is money the rider has to agree to, so it can never be booked
  -- without the total that was shown. A plain-fare booking needs no quote, which
  -- keeps the legacy one-argument call working.
  if (v_quote ->> 'surcharge')::numeric > 0 and p_expected_amount is null then
    raise exception 'quote_required' using detail = v_total::text;
  end if;
  if p_expected_amount is not null
     and round(p_expected_amount, 2) <> round(v_total, 2) then
    raise exception 'fare_changed' using detail = v_total::text;
  end if;

  perform set_config('seatswap.server', 'on', true);

  select count(*) into v_held from public.bookings
   where ride_id = p_ride_id and status = 'confirmed';
  v_seat := public.next_free_seat(p_ride_id, v_ride.seats_total);

  if v_seat is not null and v_held < v_ride.seats_total then
    insert into public.bookings
      (ride_id, rider_id, seat_no, status, pickup_lat, pickup_lng, pickup_label)
    values
      (p_ride_id, auth.uid(), v_seat, 'confirmed', p_pickup_lat, p_pickup_lng, p_pickup_label)
    returning * into v_booking;
  else
    insert into public.bookings
      (ride_id, rider_id, seat_no, status, pickup_lat, pickup_lng, pickup_label)
    values
      (p_ride_id, auth.uid(), null, 'waitlisted', p_pickup_lat, p_pickup_lng, p_pickup_label)
    returning * into v_booking;
  end if;

  update public.rides
     set seats_taken = (select count(*) from public.bookings b
                         where b.ride_id = p_ride_id and b.status = 'confirmed')
   where id = p_ride_id;

  return jsonb_build_object(
    'status', v_booking.status,
    'seat_no', v_booking.seat_no,
    'already', false,
    'amount', v_booking.amount,
    'surcharge', v_booking.surcharge,
    'offroute_km', v_booking.offroute_km,
    'waitlisted_count', (select count(*) from public.bookings b
                          where b.ride_id = p_ride_id and b.status = 'waitlisted'),
    'my_position', public.my_waitlist_position(p_ride_id));
end $$;

revoke all on function public.book_seat(uuid, double precision, double precision, text, numeric)
  from public, anon;
grant execute on function public.book_seat(uuid, double precision, double precision, text, numeric)
  to authenticated;
