-- 0012_pickup_surcharge.sql
-- A microbus follows one route. A rider whose pickup sits on that route pays
-- the normal fare; a rider who asks to be picked up off the line pays for the
-- detour, and the amount is fixed when the booking is made, not recalculated
-- as the driver moves.
--
-- The rule lives here, on the server, so a phone cannot book itself a cheaper
-- fare: the route is the ride's own line, the pickup is the rider's own point,
-- and the surcharge is written by a trigger on insert.
--
-- Idempotent: safe to run again.

-- ------------------------------------------------------------- the route ----
-- The line the microbus actually drives, origin -> stops -> destination, as
-- [lat, lng] pairs, plus its length. Filled by the app when the ride is created
-- or edited; null means the ride has no route yet and nobody is charged extra.
alter table public.rides add column if not exists route_line jsonb;
alter table public.rides add column if not exists route_km numeric(8, 2);

-- ----------------------------------------------------------- the booking ----
-- off-route distance beyond the tolerance, and the money it added. Stored, not
-- derived, so the fare a rider agreed to is the fare they pay.
alter table public.bookings add column if not exists pickup_label text;
alter table public.bookings add column if not exists offroute_km numeric(6, 2)
  not null default 0 check (offroute_km >= 0);
alter table public.bookings add column if not exists surcharge numeric(10, 2)
  not null default 0 check (surcharge >= 0);

-- --------------------------------------------------------- the arithmetic ---
-- One place for the two numbers she set: anything within 500 m of the line is
-- on the route, and every kilometre beyond that costs 5 جنيه.
create or replace function public.pickup_tolerance_km()
returns numeric language sql immutable as $$ select 0.5::numeric $$;

create or replace function public.pickup_surcharge_per_km()
returns numeric language sql immutable as $$ select 5.0::numeric $$;

-- Distance in km from a point to the ride's route line, measured to the nearest
-- segment of the line. Straight-line metres: it is a detour estimate, and being
-- generous to the rider is the right direction for a fare rule.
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
    return (public.point_to_route_km(jsonb_build_array(a, a), p_lat, p_lng));
  end if;
  for i in 0 .. v_n - 2 loop
    a := p_route -> i;
    b := p_route -> (i + 1);
    alat := (a ->> 0)::double precision; alng := (a ->> 1)::double precision;
    blat := (b ->> 0)::double precision; blng := (b ->> 1)::double precision;
    -- Work in metres around the point, which is close enough at city scale.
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

-- ------------------------------------------------------- fix it on insert --
-- Runs on every new booking. The pickup point is the rider's profile position,
-- which is what the rider picked before booking; if the ride has no route yet,
-- nothing is added and the fare stays the plain price.
create or replace function public.booking_set_surcharge()
returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_route jsonb;
  v_lat double precision;
  v_lng double precision;
  v_off numeric;
  v_price numeric;
begin
  select r.route_line into v_route from public.rides r where r.id = new.ride_id;
  if v_route is null then
    new.offroute_km := 0;
    new.surcharge := 0;
    return new;
  end if;

  select p.lat, p.lng into v_lat, v_lng
    from public.profiles p where p.id = new.rider_id;
  if v_lat is null or v_lng is null then
    new.offroute_km := 0;
    new.surcharge := 0;
    return new;
  end if;

  v_off := public.point_to_route_km(v_route, v_lat, v_lng);
  if v_off is null then
    new.offroute_km := 0;
    new.surcharge := 0;
    return new;
  end if;

  -- Only the distance beyond the tolerance is charged.
  v_off := greatest(0, v_off - public.pickup_tolerance_km());
  select r.price into v_price from public.rides r where r.id = new.ride_id;

  new.offroute_km := round(v_off, 2);
  new.surcharge := round(v_off * public.pickup_surcharge_per_km(), 2);

  -- The amount the rider owes: the seat price plus the detour.
  if new.amount is null or new.amount = 0 then
    new.amount := coalesce(v_price, 0) + new.surcharge;
  end if;
  return new;
end $$;

drop trigger if exists bookings_set_surcharge on public.bookings;
create trigger bookings_set_surcharge
  before insert on public.bookings
  for each row execute function public.booking_set_surcharge();

-- A booking that already exists keeps the fare it was made at: the trigger is
-- insert-only, and no policy lets a client rewrite these two columns.
create or replace function public.bookings_lock_fare()
returns trigger
language plpgsql as $$
begin
  if new.offroute_km is distinct from old.offroute_km
     or new.surcharge is distinct from old.surcharge then
    raise exception 'fare_is_fixed';
  end if;
  return new;
end $$;

drop trigger if exists bookings_lock_fare on public.bookings;
create trigger bookings_lock_fare
  before update on public.bookings
  for each row execute function public.bookings_lock_fare();
