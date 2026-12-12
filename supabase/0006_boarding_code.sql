-- 0006_boarding_code.sql
-- A boarding code per booking, so a driver cannot confirm a pickup for someone
-- who is not in the car.
--
-- The code lives in its own table rather than a bookings column, because the
-- driver can read the manifest of his ride: a column there would show him every
-- rider's code. Here the rider is the only account that can read the code, and
-- the pickup RPC compares it as the definer.
--
-- Idempotent: safe to run again.

create table if not exists public.booking_codes (
  booking_id uuid primary key references public.bookings (id) on delete cascade,
  code       text not null check (code ~ '^[0-9]{6}$'),
  created_at timestamptz not null default now()
);

alter table public.booking_codes enable row level security;

-- The rider reads the code of his own booking. Nobody else, and no client
-- writes: rows are created by the trigger below, which runs as the definer.
drop policy if exists booking_codes_select on public.booking_codes;
create policy booking_codes_select on public.booking_codes
  for select to authenticated
  using (
    exists (
      select 1 from public.bookings b
       where b.id = booking_codes.booking_id and b.rider_id = auth.uid()
    )
  );

grant select on public.booking_codes to authenticated;

-- ------------------------------------------------------------ generation -----
-- gen_random_uuid() draws from the platform's strong random source, so the
-- code is not a plain random() modulo.
-- 48 bits of a v4 UUID: twelve hex characters, so the value is always a
-- positive bigint (never a signed cast), and 100000..999999 always prints as
-- exactly six digits. gen_random_uuid() is the platform's strong source.
create or replace function public.new_boarding_code()
returns text
language sql volatile as $$
  select lpad(
           ((('x' || substr(translate(gen_random_uuid()::text, '-', ''), 1, 12))::bit(48)::bigint
             & 281474976710655) % 900000 + 100000)::text, 6, '0');
$$;

create or replace function public.assign_boarding_code()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.booking_codes (booking_id, code)
  values (new.id, public.new_boarding_code())
  on conflict (booking_id) do nothing;
  return new;
end $$;

drop trigger if exists bookings_boarding_code on public.bookings;
create trigger bookings_boarding_code
  after insert on public.bookings
  for each row execute function public.assign_boarding_code();

-- Bookings that already exist get a code too.
insert into public.booking_codes (booking_id, code)
select b.id, public.new_boarding_code()
  from public.bookings b
 where not exists (select 1 from public.booking_codes c where c.booking_id = b.id);

-- ------------------------------------------------------ attempt cap ----------
-- Six digits are guessable, so failed attempts are counted server side per
-- booking: five misses lock that booking's check for five minutes.
create table if not exists public.pickup_attempts (
  booking_id     uuid primary key references public.bookings (id) on delete cascade,
  failed         int not null default 0,
  last_failed_at timestamptz
);

alter table public.pickup_attempts enable row level security;
-- No policies: no client reads or writes this table, only the RPC as definer.

-- ------------------------------------------------------ pickup needs it ------
create or replace function public.driver_mark_pickup(p_booking_id uuid, p_code text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
  v_ride public.rides%rowtype;
  v_code text;
  v_failed int;
  v_last timestamptz;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then raise exception 'booking_not_found'; end if;

  select * into v_ride from public.rides where id = v_booking.ride_id;
  if not found then raise exception 'ride_not_found'; end if;
  if v_ride.driver_id <> auth.uid() and not public.is_admin() then
    raise exception 'not_your_ride';
  end if;

  -- Repeating the call on a rider already marked as boarded is not an error and
  -- does not transition anything again.
  if v_booking.picked_up then
    return jsonb_build_object('ok', true, 'picked_up', true, 'already', true);
  end if;

  -- Only a confirmed booking, on a ride that is actually boarding or running.
  if v_booking.status <> 'confirmed' then
    raise exception 'booking_not_boardable';
  end if;
  if v_ride.status not in ('boarding', 'departed') then
    raise exception 'ride_not_boarding';
  end if;

  select c.code into v_code from public.booking_codes c where c.booking_id = p_booking_id;
  if v_code is null then raise exception 'no_boarding_code'; end if;

  -- Server-side cap: five misses lock this booking's check for five minutes.
  select a.failed, a.last_failed_at into v_failed, v_last
    from public.pickup_attempts a where a.booking_id = p_booking_id;
  if coalesce(v_failed, 0) >= 5
     and v_last is not null
     and v_last > now() - interval '5 minutes' then
    raise exception 'too_many_attempts';
  end if;

  if p_code is null or btrim(p_code) <> v_code then
    -- The miss is written and the call returns a failure shape. It must not
    -- raise: an exception would roll the counter back and the cap would never
    -- bite.
    insert into public.pickup_attempts (booking_id, failed, last_failed_at)
    values (p_booking_id, 1, now())
    on conflict (booking_id) do update
      set failed = case
                     when public.pickup_attempts.last_failed_at is null
                       or public.pickup_attempts.last_failed_at < now() - interval '5 minutes'
                     then 1
                     else public.pickup_attempts.failed + 1
                   end,
          last_failed_at = now();

    select a.failed into v_failed
      from public.pickup_attempts a where a.booking_id = p_booking_id;

    return jsonb_build_object(
      'ok', false,
      'picked_up', false,
      'reason', 'wrong_code',
      'remaining', greatest(0, 5 - coalesce(v_failed, 1)));
  end if;

  perform set_config('seatswap.server', 'on', true);
  update public.bookings set picked_up = true where id = p_booking_id;
  perform set_config('seatswap.server', 'off', true);

  delete from public.pickup_attempts where booking_id = p_booking_id;

  return jsonb_build_object('ok', true, 'picked_up', true, 'already', false);
end $$;

revoke all on function public.driver_mark_pickup(uuid, text) from public, anon;
grant execute on function public.driver_mark_pickup(uuid, text) to authenticated;

-- The one-argument call from older builds fails loudly instead of confirming a
-- pickup without a code.
create or replace function public.driver_mark_pickup(p_booking_id uuid)
returns jsonb
language plpgsql as $$
begin
  raise exception 'code_required';
end $$;

revoke all on function public.driver_mark_pickup(uuid) from public, anon;
grant execute on function public.driver_mark_pickup(uuid) to authenticated;
