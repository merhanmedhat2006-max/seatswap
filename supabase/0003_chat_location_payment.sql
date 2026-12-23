-- =============================================================================
--  SeatSwap migration 0003 - ride chat, live locations, payment record
--
--  Run in the Supabase SQL editor on the live project. Idempotent.
--
--  Chat      : ride_messages is keyed to a booking, so a thread is between that
--              booking's rider and the driver of that booking's ride. Another
--              rider on the same ride can neither read nor write it.
--  Locations : ride_locations holds one row per party per ride. A rider can read
--              the driver's row and their own; the driver can read the rows of
--              riders holding an active booking on that ride; never rider to
--              rider. Readable only while the ride is running and the point is
--              fresher than two minutes - both in the policy. updated_at is set
--              by a trigger, never by the device, and writes go through
--              push_location() so a party can always resume after expiry.
--  Payment   : bookings.payment_method / payment_status / amount, set through
--              set_payment(). Cash and wallet are recorded as pending - nothing
--              has been collected - and card as not_connected because no gateway
--              is wired up. 'paid' is reserved for a trusted confirmation path
--              and is never written by the client.
-- =============================================================================

alter table public.bookings add column if not exists payment_method text
  check (payment_method in ('cash', 'wallet', 'card'));
alter table public.bookings add column if not exists payment_status text
  not null default 'pending'
  check (payment_status in ('pending', 'paid', 'not_connected'));
alter table public.bookings add column if not exists amount numeric(10, 2);

-- ------------------------------------------------------------------ chat -----
-- Keyed to the booking, not the ride: one thread per rider-driver pair.
create table if not exists public.ride_messages (
  id         uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings (id) on delete cascade,
  sender_id  uuid not null references public.profiles (id) on delete cascade,
  body       text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists ride_messages_booking_idx
  on public.ride_messages (booking_id, created_at);

-- --------------------------------------------------------------- location ----
create table if not exists public.ride_locations (
  ride_id    uuid not null references public.rides (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  lat        double precision not null,
  lng        double precision not null,
  updated_at timestamptz not null default now(),
  primary key (ride_id, user_id)
);

-- updated_at is the server's clock, so the freshness rule cannot be spoofed by
-- a device clock.
create or replace function public.touch_ride_location()
returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists ride_locations_touch on public.ride_locations;
create trigger ride_locations_touch
  before insert or update on public.ride_locations
  for each row execute function public.touch_ride_location();

-- --------------------------------------------------------------- helpers -----
-- Am I a party to this booking's thread? Its rider, or the driver of its ride.
create or replace function public.booking_party(p_booking_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
           select 1 from public.bookings b
            where b.id = p_booking_id and b.rider_id = auth.uid()
         )
      or exists (
           select 1 from public.bookings b
             join public.rides r on r.id = b.ride_id
            where b.id = p_booking_id and r.driver_id = auth.uid()
         );
$$;
revoke all on function public.booking_party(uuid) from public, anon;
grant execute on function public.booking_party(uuid) to authenticated;

create or replace function public.ride_is_active(p_ride_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.rides r
     where r.id = p_ride_id and r.status in ('scheduled', 'boarding', 'departed')
  );
$$;

create or replace function public.is_ride_driver(p_ride_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.rides r
     where r.id = p_ride_id and r.driver_id = auth.uid()
  );
$$;

create or replace function public.has_active_booking(p_ride_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.bookings b
     where b.ride_id = p_ride_id and b.rider_id = auth.uid() and b.status = 'confirmed'
  );
$$;

revoke all on function public.ride_is_active(uuid) from public, anon;
revoke all on function public.is_ride_driver(uuid) from public, anon;
revoke all on function public.has_active_booking(uuid) from public, anon;
grant execute on function public.ride_is_active(uuid) to authenticated;
grant execute on function public.is_ride_driver(uuid) to authenticated;
grant execute on function public.has_active_booking(uuid) to authenticated;

-- ------------------------------------------------------------------- RLS -----
alter table public.ride_messages enable row level security;
alter table public.ride_locations enable row level security;

drop policy if exists ride_messages_select on public.ride_messages;
create policy ride_messages_select on public.ride_messages
  for select to authenticated
  using (public.booking_party(booking_id));

drop policy if exists ride_messages_insert on public.ride_messages;
create policy ride_messages_insert on public.ride_messages
  for insert to authenticated
  with check (sender_id = auth.uid() and public.booking_party(booking_id));

-- A live point is readable only:
--   * by its owner,
--   * by the driver of the ride, and only for a rider holding an active booking
--     on that ride,
--   * by a rider holding an active booking, and only for the driver's row.
-- Never rider to rider, never once the ride has ended, and never when the point
-- is older than two minutes - all three enforced here, not in the app.
drop policy if exists ride_locations_select on public.ride_locations;
create policy ride_locations_select on public.ride_locations
  for select to authenticated
  using (
    public.ride_is_active(ride_id)
    and updated_at > now() - interval '2 minutes'
    and (
      user_id = auth.uid()
      or (
        public.is_ride_driver(ride_id)
        and exists (
          select 1 from public.bookings b
           where b.ride_id = ride_locations.ride_id
             and b.rider_id = ride_locations.user_id
             and b.status = 'confirmed'
        )
      )
      or (
        public.has_active_booking(ride_id)
        and exists (
          select 1 from public.rides r
           where r.id = ride_locations.ride_id and r.driver_id = ride_locations.user_id
        )
      )
    )
  );

-- Direct writes stay possible for your own row while the ride runs. The app
-- actually writes through push_location() below, which also works after a row
-- has gone stale (a stale row is hidden from SELECT, so an update of it would be
-- invisible to the client and the upsert would be refused).
drop policy if exists ride_locations_insert on public.ride_locations;
create policy ride_locations_insert on public.ride_locations
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and public.ride_is_active(ride_id)
    and (public.is_ride_driver(ride_id) or public.has_active_booking(ride_id))
  );

drop policy if exists ride_locations_update on public.ride_locations;
create policy ride_locations_update on public.ride_locations
  for update to authenticated
  using (user_id = auth.uid() and public.ride_is_active(ride_id))
  with check (
    user_id = auth.uid()
    and public.ride_is_active(ride_id)
    and (public.is_ride_driver(ride_id) or public.has_active_booking(ride_id))
  );

grant select, insert on public.ride_messages to authenticated;
grant select, insert, update on public.ride_locations to authenticated;

-- Realtime: the app subscribes to these three tables instead of polling.
do $$
begin
  begin
    alter publication supabase_realtime add table public.rides;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.ride_messages;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.ride_locations;
  exception when duplicate_object then null;
  end;
end $$;

-- ------------------------------------------------------- write a position ----
-- One call that always works for a party to an active ride: insert on the first
-- ping, update afterwards, and no dependence on the row being visible first.
create or replace function public.push_location(
  p_ride_id uuid,
  p_lat double precision,
  p_lng double precision
)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if not public.ride_is_active(p_ride_id) then raise exception 'ride_not_active'; end if;
  if not (public.is_ride_driver(p_ride_id) or public.has_active_booking(p_ride_id)) then
    raise exception 'not_a_party';
  end if;

  insert into public.ride_locations (ride_id, user_id, lat, lng, updated_at)
  values (p_ride_id, auth.uid(), p_lat, p_lng, now())
  on conflict (ride_id, user_id) do update
    set lat = excluded.lat,
        lng = excluded.lng,
        updated_at = now();

  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.push_location(uuid, double precision, double precision)
  from public, anon;
grant execute on function public.push_location(uuid, double precision, double precision)
  to authenticated;

-- --------------------------------------------------------------- payment -----
create or replace function public.set_payment(p_booking_id uuid, p_method text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
  v_ride public.rides%rowtype;
  v_status text;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if p_method not in ('cash', 'wallet', 'card') then raise exception 'bad_method'; end if;

  select * into v_booking from public.bookings
   where id = p_booking_id and rider_id = auth.uid();
  if not found then raise exception 'booking_not_found'; end if;

  select * into v_ride from public.rides where id = v_booking.ride_id;

  -- Nothing has actually been collected here: cash is handed over on boarding
  -- and the wallet has no confirmed debit, so both stay pending. 'paid' is only
  -- ever written by a trusted confirmation path, never by the client.
  v_status := case p_method
                when 'card' then 'not_connected'
                else 'pending'
              end;

  update public.bookings
     set payment_method = p_method,
         payment_status = v_status,
         amount = coalesce(amount, v_ride.price)
   where id = p_booking_id;

  return jsonb_build_object(
    'payment_method', p_method,
    'payment_status', v_status,
    'amount', coalesce(v_booking.amount, v_ride.price));
end $$;

revoke all on function public.set_payment(uuid, text) from public, anon;
grant execute on function public.set_payment(uuid, text) to authenticated;
