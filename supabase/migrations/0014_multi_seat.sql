-- SeatSwap multi-seat booking. Execute atomically after 0012.
alter table public.bookings add column if not exists seat_count integer not null default 1 check (seat_count between 1 and 60);
alter table public.bookings add column if not exists seat_numbers integer[] not null default '{}';
update public.bookings set seat_numbers=array[seat_no] where seat_no is not null and cardinality(seat_numbers)=0;

create or replace function public.free_ride_seats(p_ride_id uuid,p_total int,p_count int)
returns integer[] language sql stable security definer set search_path=pg_catalog,public as $$
  select coalesce(array_agg(s order by s), '{}') from (
    select s from generate_series(1,p_total) s
     where not exists(select 1 from public.bookings b where b.ride_id=p_ride_id
       and b.status in ('confirmed','completed') and s=any(b.seat_numbers))
     order by s limit p_count) a;
$$;
revoke all on function public.free_ride_seats(uuid,int,int) from public,anon,authenticated;

-- Called only with the ride locked. Existing FIFO, no partial group allocation.
create or replace function public.promote_ride_queue(p_ride_id uuid)
returns boolean language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_ride public.rides%rowtype; v_next public.bookings%rowtype; v_numbers int[]; v_promoted boolean:=false;
begin
 select * into v_ride from public.rides where id=p_ride_id for update;
 if not found or v_ride.status not in ('scheduled','boarding') or v_ride.depart_at<now() then return false; end if;
 loop
  select * into v_next from public.bookings where ride_id=p_ride_id and status='waitlisted' order by created_at,id limit 1 for update;
  exit when not found;
  v_numbers:=public.free_ride_seats(p_ride_id,v_ride.seats_total,v_next.seat_count);
  exit when cardinality(v_numbers)<v_next.seat_count;
  update public.bookings set status='confirmed',seat_no=v_numbers[1],seat_numbers=v_numbers where id=v_next.id;
  v_promoted:=true;
 end loop;
 return v_promoted;
end $$;
revoke all on function public.promote_ride_queue(uuid) from public,anon,authenticated;

create or replace function public.quote_seats(
  p_ride_id uuid,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_seat_count integer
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
  if p_seat_count is null or p_seat_count not between 1 and 60 then raise exception 'invalid_seat_count'; end if;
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
    'surcharge', v_surcharge * p_seat_count,
    'unit_surcharge', v_surcharge,
    'seat_count',p_seat_count,
    'unit_total',coalesce(v_price,0)+v_surcharge,
    'total', (coalesce(v_price, 0) + v_surcharge) * p_seat_count,
    'on_route', v_on_route,
    'tolerance_km', public.pickup_tolerance_km(),
    'per_km', public.pickup_surcharge_per_km());
end $$;

revoke all on function public.quote_seats(uuid,double precision,double precision,int) from public,anon;
grant execute on function public.quote_seats(uuid,double precision,double precision,int) to authenticated;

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
  new.surcharge := new.surcharge * new.seat_count;
  new.amount := coalesce(v_price, 0) * new.seat_count + new.surcharge;
  new.fare_locked := true;
  return new;
end $$;

create or replace function public.bookings_lock_fare()
returns trigger
language plpgsql as $$
begin
  -- Only rows written by this flow are frozen. A booking made before 0012 has
  -- no quote to protect and keeps taking payments the old way.
  if not old.fare_locked then return new; end if;
  if new.seat_count is distinct from old.seat_count
     or new.amount is distinct from old.amount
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

create or replace function public.book_seats(
  p_ride_id uuid,
  p_seat_count int,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_pickup_label text,
  p_expected_amount numeric
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
  v_existing public.bookings%rowtype;
  v_booking public.bookings%rowtype;
  v_numbers int[];
  v_quote jsonb;
  v_total numeric;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if p_seat_count is null or p_seat_count not between 1 and 60 then raise exception 'invalid_seat_count'; end if;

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
      'seat_count', v_existing.seat_count,
      'seat_numbers', v_existing.seat_numbers,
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
  v_quote := public.quote_seats(p_ride_id, p_pickup_lat, p_pickup_lng, p_seat_count);
  v_total := (v_quote ->> 'total')::numeric;
  -- A surcharge is money the rider has to agree to, so it can never be booked
  -- without the total that was shown. A plain-fare booking needs no quote, which
  -- keeps the legacy one-argument call working.
  if (p_seat_count > 1 or (v_quote ->> 'surcharge')::numeric > 0) and p_expected_amount is null then
    raise exception 'quote_required' using detail = v_total::text;
  end if;
  if p_expected_amount is not null
     and round(p_expected_amount, 2) <> round(v_total, 2) then
    raise exception 'fare_changed' using detail = v_total::text;
  end if;

  perform set_config('seatswap.server', 'on', true);

  perform public.promote_ride_queue(p_ride_id);
  v_numbers:=public.free_ride_seats(p_ride_id,v_ride.seats_total,p_seat_count);
  if cardinality(v_numbers)=p_seat_count then
    insert into public.bookings (ride_id,rider_id,seat_no,seat_count,seat_numbers,status,pickup_lat,pickup_lng,pickup_label)
    values (p_ride_id,auth.uid(),v_numbers[1],p_seat_count,v_numbers,'confirmed',p_pickup_lat,p_pickup_lng,p_pickup_label) returning * into v_booking;
  elsif p_seat_count > 1 then
    raise exception 'not_enough_seats' using detail=cardinality(v_numbers)::text;
  else
    insert into public.bookings (ride_id,rider_id,status,pickup_lat,pickup_lng,pickup_label)
    values (p_ride_id,auth.uid(),'waitlisted',p_pickup_lat,p_pickup_lng,p_pickup_label) returning * into v_booking;
  end if;

  update public.rides
     set seats_taken = (select coalesce(sum(seat_count),0) from public.bookings b
                         where b.ride_id = p_ride_id and b.status = 'confirmed')
   where id = p_ride_id;

  return jsonb_build_object(
    'status', v_booking.status,
    'seat_no', v_booking.seat_no,
    'seat_count', v_booking.seat_count,
    'seat_numbers', v_booking.seat_numbers,
    'already', false,
    'amount', v_booking.amount,
    'surcharge', v_booking.surcharge,
    'offroute_km', v_booking.offroute_km,
    'waitlisted_count', (select count(*) from public.bookings b
                          where b.ride_id = p_ride_id and b.status = 'waitlisted'),
    'my_position', public.my_waitlist_position(p_ride_id));
end $$;

revoke all on function public.book_seats(uuid,int,double precision,double precision,text,numeric) from public,anon;
grant execute on function public.book_seats(uuid,int,double precision,double precision,text,numeric) to authenticated;
create or replace function public.book_seat(p_ride_id uuid,p_pickup_lat double precision default null,p_pickup_lng double precision default null,p_pickup_label text default null,p_expected_amount numeric default null)
returns jsonb language sql security invoker set search_path=pg_catalog,public as $$
  select public.book_seats(p_ride_id,1,p_pickup_lat,p_pickup_lng,p_pickup_label,p_expected_amount);
$$;

create or replace function public.cancel_booking(p_booking_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
  v_ride public.rides%rowtype;
  v_promoted boolean := false;
  v_late boolean;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select r.* into v_ride from public.rides r join public.bookings b on b.ride_id=r.id
   where b.id=p_booking_id and b.rider_id=auth.uid() for update of r;
  if not found then raise exception 'booking_not_found'; end if;
  select * into v_booking from public.bookings where id=p_booking_id for update;
  if not found then raise exception 'booking_not_found'; end if;
  if v_booking.status not in ('confirmed','waitlisted') then raise exception 'booking_closed'; end if;
  v_late := (v_ride.depart_at - now()) < interval '60 minutes';

  perform set_config('seatswap.server', 'on', true);

  update public.bookings set status = 'cancelled' where id = v_booking.id;

  if v_booking.status = 'confirmed' then v_promoted:=public.promote_ride_queue(v_ride.id); end if;

  update public.rides
     set seats_taken = (select coalesce(sum(seat_count),0) from public.bookings b
                         where b.ride_id = v_ride.id and b.status = 'confirmed')
   where id = v_ride.id;

  if v_late then
    update public.profiles
       set commitment_score = greatest(commitment_score - 8, 0)
     where id = auth.uid();
  end if;

  return jsonb_build_object(
    'seat_freed', v_booking.status = 'confirmed',
    'promoted', v_promoted,
    'late', v_late,
    'waitlisted_count', (select count(*) from public.bookings b
                          where b.ride_id = v_ride.id and b.status = 'waitlisted'));
end $$;

create or replace function public.driver_mark_no_show(p_booking_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
  v_ride public.rides%rowtype;
  v_promoted boolean := false;
  v_rows int;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select r.* into v_ride from public.rides r join public.bookings b on b.ride_id=r.id
   where b.id=p_booking_id and (r.driver_id=auth.uid() or public.is_admin()) for update of r;
  if not found then raise exception 'booking_not_found'; end if;
  select * into v_booking from public.bookings where id=p_booking_id for update;
  if not found then raise exception 'booking_not_found'; end if;
  if v_booking.status <> 'confirmed' then return jsonb_build_object('ok',false,'reason','not_active','status',v_booking.status); end if;

  perform set_config('seatswap.server', 'on', true);

  update public.bookings set status = 'no_show'
   where id = v_booking.id and status = 'confirmed';
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    return jsonb_build_object('ok', false, 'reason', 'already_final');
  end if;

  update public.profiles set commitment_score = greatest(commitment_score - 15, 0)
   where id = v_booking.rider_id;

  v_promoted:=public.promote_ride_queue(v_ride.id);

  update public.rides
     set seats_taken = (select coalesce(sum(seat_count),0) from public.bookings b
                         where b.ride_id = v_ride.id and b.status = 'confirmed')
   where id = v_ride.id;

  return jsonb_build_object(
    'ok', true,
    'promoted', v_promoted,
    'waitlisted_count', (select count(*) from public.bookings b
                          where b.ride_id = v_ride.id and b.status = 'waitlisted'));
end $$;

create or replace function public.driver_update_ride(
  p_ride_id uuid,
  p_seats_total int,
  p_price numeric,
  p_depart_at timestamptz)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
  v_booked int;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if v_ride.driver_id <> auth.uid() then raise exception 'not_your_ride'; end if;
  if v_ride.status not in ('scheduled', 'boarding') then
    raise exception 'ride_not_editable';
  end if;

  select coalesce(sum(seat_count),0) into v_booked
    from public.bookings b
   where b.ride_id = p_ride_id
     and b.status in ('confirmed', 'completed');

  if p_seats_total is null or p_seats_total not between 1 and 60 then
    raise exception 'seats_invalid';
  end if;
  if p_seats_total < v_booked or exists(select 1 from public.bookings b cross join lateral unnest(b.seat_numbers) s(n) where b.ride_id=p_ride_id and b.status in ('confirmed','completed') and s.n>p_seats_total) then
    raise exception 'seats_below_booked';
  end if;
  if p_price is null or p_price < 0 then
    raise exception 'price_invalid';
  end if;
  if p_depart_at is null or p_depart_at < now() then
    raise exception 'depart_in_past';
  end if;

  perform set_config('seatswap.server', 'on', true);

  update public.rides
     set seats_total = p_seats_total,
         price = p_price,
         depart_at = p_depart_at
   where id = p_ride_id;

  if p_seats_total > v_ride.seats_total then perform public.promote_ride_queue(p_ride_id); end if;
  update public.rides set seats_taken=(select coalesce(sum(b.seat_count),0) from public.bookings b where b.ride_id=p_ride_id and b.status='confirmed') where id=p_ride_id;
  perform set_config('seatswap.server', 'off', true);

  return jsonb_build_object(
    'ok', true, 'seats_total', p_seats_total, 'booked', v_booked);
end $$;

create or replace view public.ride_stats as
select ride_id, coalesce(sum(seat_count) filter (where status='confirmed'),0) as confirmed_count,
       count(*) filter (where status='waitlisted') as waitlisted_count
from public.bookings group by ride_id;
