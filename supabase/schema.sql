-- =============================================================================
--  SeatSwap - Smart Transit & Bus Sharing
--  Full backend schema for Supabase (Postgres + Auth + Storage).
--
--  HOW TO RUN
--    1. Supabase dashboard -> SQL Editor -> New query
--    2. Paste this whole file and press Run. It is safe to run more than once.
--    3. Auth -> Providers -> Email: turn OFF "Confirm email" while testing so
--       sign-up gives a session immediately (the app also handles the
--       confirm-by-email flow).
--    4. Copy Project URL and the anon public key into the app
--       (setup screen, or --dart-define at build time).
--
--  WHAT IS IN HERE
--    * profiles / rides / bookings / ratings / campus_trips / attendance
--    * driver_licences - the private licence row, readable by the driver and
--      admins only; profiles carries just the public `verified` badge
--    * explicit least-privilege grants (anon gets nothing, authenticated gets
--      only the columns and verbs the app uses)
--    * row level security: a driver writes only his own rides, a rider only
--      his own bookings, a rider sees waitlist COUNTS but never other riders
--    * trigger that creates a profile row on sign-up (role from metadata)
--    * RPCs: book_seat, cancel_booking, waitlist_info, rate_driver,
--      driver_set_ride_status, driver_mark_pickup, driver_mark_no_show,
--      set_attendance, admin_set_licence_status
--    * private "licences" storage bucket + storage policies (a driver can
--      upload/read only his own file, admins can read all)
--    * my_profile view: the caller's own row, including his own licence
-- =============================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------- enums ------
do $$ begin
  create type public.user_role as enum ('rider', 'driver', 'admin');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.ride_kind as enum ('microbus', 'bus', 'campus');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.ride_status as enum ('scheduled', 'boarding', 'departed', 'arrived', 'cancelled');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.booking_status as enum ('confirmed', 'waitlisted', 'cancelled', 'no_show', 'completed');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.attendance_state as enum ('going', 'not_going', 'waitlisted');
exception when duplicate_object then null; end $$;

-- --------------------------------------------------------------- tables ------
-- Public-facing profile. Nothing private lives here: the licence file path and
-- its review state sit in driver_licences, which only the driver and an admin
-- can read. `verified` is the public badge riders may see.
create table if not exists public.profiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  full_name        text not null default '',
  role             public.user_role not null default 'rider',
  commitment_score int not null default 100 check (commitment_score between 0 and 100),
  rating_sum       int not null default 0,
  rating_count     int not null default 0,
  verified         boolean not null default false,
  plate            text,
  vehicle_type     text,
  created_at       timestamptz not null default now()
);

-- Driver-only private record: the licence file and its review state.
create table if not exists public.driver_licences (
  driver_id   uuid primary key references public.profiles (id) on delete cascade,
  licence_path text not null,
  status      text not null default 'pending'
              check (status in ('pending', 'approved', 'rejected')),
  uploaded_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles (id)
);

create table if not exists public.rides (
  id            uuid primary key default gen_random_uuid(),
  driver_id     uuid not null references public.profiles (id) on delete cascade,
  kind          public.ride_kind not null default 'microbus',
  operator_name text,
  from_label    text not null,
  to_label      text not null,
  stops         text[] not null default '{}',
  depart_at     timestamptz not null,
  price         numeric(10, 2) not null default 0 check (price >= 0),
  seats_total   int not null check (seats_total between 1 and 60),
  seats_taken   int not null default 0 check (seats_taken >= 0),
  plate         text,
  lat           double precision,
  lng           double precision,
  status        public.ride_status not null default 'scheduled',
  created_at    timestamptz not null default now()
);
create index if not exists rides_depart_idx on public.rides (depart_at);
create index if not exists rides_driver_idx on public.rides (driver_id);

create table if not exists public.bookings (
  id         uuid primary key default gen_random_uuid(),
  ride_id    uuid not null references public.rides (id) on delete cascade,
  rider_id   uuid not null references public.profiles (id) on delete cascade,
  seat_no    int,
  status     public.booking_status not null default 'confirmed',
  picked_up  boolean not null default false,
  rated      boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index if not exists bookings_active_unique
  on public.bookings (ride_id, rider_id)
  where status in ('confirmed', 'waitlisted');
-- A seat number is unique per ride while it is held (or has been held and the
-- ride completed). Cancelled / no-show rows keep their old number for history
-- but drop out of the index, so the number can be handed to the next rider.
create unique index if not exists bookings_seat_unique
  on public.bookings (ride_id, seat_no)
  where seat_no is not null and status in ('confirmed', 'completed');
create index if not exists bookings_ride_idx on public.bookings (ride_id);
create index if not exists bookings_rider_idx on public.bookings (rider_id);

create table if not exists public.ratings (
  id         uuid primary key default gen_random_uuid(),
  ride_id    uuid not null references public.rides (id) on delete cascade,
  rider_id   uuid not null references public.profiles (id) on delete cascade,
  driver_id  uuid not null references public.profiles (id) on delete cascade,
  stars      int not null check (stars between 1 and 5),
  comment    text,
  created_at timestamptz not null default now(),
  unique (ride_id, rider_id)
);

create table if not exists public.campus_trips (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null references public.profiles (id) on delete cascade,
  route_name text not null,
  depart_at  timestamptz not null,
  capacity   int not null check (capacity between 1 and 80),
  created_at timestamptz not null default now()
);
create index if not exists campus_trips_depart_idx on public.campus_trips (depart_at);

create table if not exists public.attendance (
  id         uuid primary key default gen_random_uuid(),
  trip_id    uuid not null references public.campus_trips (id) on delete cascade,
  student_id uuid not null references public.profiles (id) on delete cascade,
  state      public.attendance_state not null,
  updated_at timestamptz not null default now(),
  unique (trip_id, student_id)
);

-- --------------------------------------------------------------- helpers -----
create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin'
  );
$$;

-- Keep server-owned columns server-owned: a client can never promote itself to
-- admin, raise its own commitment score, fake its rating, or approve its own
-- licence. Security-definer RPCs set the local flag 'seatswap.server' first.
create or replace function public.profiles_guard()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('seatswap.server', true), '') <> 'on' then
    new.id := old.id;
    new.role := old.role;
    new.commitment_score := old.commitment_score;
    new.rating_sum := old.rating_sum;
    new.rating_count := old.rating_count;
    new.verified := old.verified;
  end if;
  return new;
end $$;

drop trigger if exists profiles_guard_trg on public.profiles;
create trigger profiles_guard_trg
  before update on public.profiles
  for each row execute function public.profiles_guard();

-- Profile row on sign-up (role + name come from the sign-up metadata).
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, role)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), split_part(new.email, '@', 1)),
    case when new.raw_user_meta_data ->> 'role' = 'driver'
         then 'driver'::public.user_role
         else 'rider'::public.user_role end
  )
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ------------------------------------------------------- aggregate views -----
-- Waitlist / booking counts per ride. Counts only, no rider identities, so the
-- waitlist is visible to every rider looking at nearby trips.
create or replace view public.ride_stats as
  select ride_id,
         count(*) filter (where status = 'confirmed') as confirmed_count,
         count(*) filter (where status = 'waitlisted') as waitlisted_count
  from public.bookings
  group by ride_id;

-- Campus bus: how many said Going / how many are waiting.
create or replace view public.campus_trip_stats as
  select trip_id,
         count(*) filter (where state = 'going') as going_count,
         count(*) filter (where state = 'waitlisted') as waitlisted_count
  from public.attendance
  group by trip_id;

-- The caller's own profile, including their own licence fields. The WHERE clause
-- is what keeps this safe: a view runs as its owner, so it must filter itself.
drop view if exists public.my_profile;
create view public.my_profile as
  select p.id,
         p.full_name,
         p.role,
         p.commitment_score,
         p.rating_sum,
         p.rating_count,
         p.verified,
         p.created_at,
         l.licence_path,
         l.status      as licence_status,
         l.uploaded_at as licence_uploaded_at,
         p.plate,
         p.vehicle_type
  from public.profiles p
  left join public.driver_licences l on l.driver_id = p.id
  where p.id = auth.uid();

grant select on public.ride_stats to authenticated;
grant select on public.campus_trip_stats to authenticated;
grant select on public.my_profile to authenticated;
revoke all on public.my_profile from anon;

-- ------------------------------------------------------------------ RPCs -----
-- My own place in a ride's waitlist. Only the caller's position, never anyone
-- else's identity.
create or replace function public.my_waitlist_position(p_ride_id uuid)
returns int
language sql security definer set search_path = public as $$
  select q.position
  from (
    select rider_id, row_number() over (order by created_at) as position
    from public.bookings
    where ride_id = p_ride_id and status = 'waitlisted'
  ) q
  where q.rider_id = auth.uid();
$$;
revoke all on function public.my_waitlist_position(uuid) from public, anon, authenticated;

-- Lowest seat number not currently held on this ride (NULL when full).
create or replace function public.next_free_seat(p_ride_id uuid, p_total int)
returns int
language sql security definer set search_path = public as $$
  select min(s)
  from generate_series(1, greatest(p_total, 1)) as g(s)
  where not exists (
    select 1 from public.bookings b
    where b.ride_id = p_ride_id
      and b.seat_no = s
      and b.status in ('confirmed', 'completed')
  );
$$;
revoke all on function public.next_free_seat(uuid, int) from public, anon, authenticated;

-- Rider books a seat, or joins the waitlist when the ride is full. The lowest
-- free seat number is assigned inside the transaction, so a released seat is
-- reused instead of duplicating a number.
create or replace function public.book_seat(p_ride_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
  v_existing public.bookings%rowtype;
  v_booking public.bookings%rowtype;
  v_seat int;
  v_held int;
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
      'waitlisted_count', (select count(*) from public.bookings b
                            where b.ride_id = p_ride_id and b.status = 'waitlisted'),
      'my_position', public.my_waitlist_position(p_ride_id));
  end if;

  perform set_config('seatswap.server', 'on', true);

  select count(*) into v_held from public.bookings
   where ride_id = p_ride_id and status = 'confirmed';
  v_seat := public.next_free_seat(p_ride_id, v_ride.seats_total);

  if v_seat is not null and v_held < v_ride.seats_total then
    insert into public.bookings (ride_id, rider_id, seat_no, status)
    values (p_ride_id, auth.uid(), v_seat, 'confirmed')
    returning * into v_booking;
  else
    insert into public.bookings (ride_id, rider_id, seat_no, status)
    values (p_ride_id, auth.uid(), null, 'waitlisted')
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
    'waitlisted_count', (select count(*) from public.bookings b
                          where b.ride_id = p_ride_id and b.status = 'waitlisted'),
    'my_position', public.my_waitlist_position(p_ride_id));
end $$;

-- Rider cancels. A confirmed seat goes straight to the longest-waiting rider.
-- Returns counts only: no other rider's identity ever leaves this function.
create or replace function public.cancel_booking(p_booking_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
  v_ride public.rides%rowtype;
  v_next public.bookings%rowtype;
  v_promoted boolean := false;
  v_late boolean;
  v_seat int;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into v_booking from public.bookings
   where id = p_booking_id and rider_id = auth.uid()
   for update;
  if not found then raise exception 'booking_not_found'; end if;
  if v_booking.status not in ('confirmed', 'waitlisted') then
    raise exception 'booking_closed';
  end if;

  select * into v_ride from public.rides where id = v_booking.ride_id for update;
  v_late := (v_ride.depart_at - now()) < interval '60 minutes';

  perform set_config('seatswap.server', 'on', true);

  update public.bookings set status = 'cancelled' where id = v_booking.id;

  if v_booking.status = 'confirmed' then
    select * into v_next from public.bookings
     where ride_id = v_ride.id and status = 'waitlisted'
     order by created_at
     limit 1
     for update;
    if found then
      v_seat := public.next_free_seat(v_ride.id, v_ride.seats_total);
      update public.bookings
         set status = 'confirmed', seat_no = v_seat
       where id = v_next.id;
      v_promoted := true;
    end if;
  end if;

  update public.rides
     set seats_taken = (select count(*) from public.bookings b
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

-- Waitlist visibility for one ride: total waiting + my own queue position.
create or replace function public.waitlist_info(p_ride_id uuid)
returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'count', (select count(*) from public.bookings b
               where b.ride_id = p_ride_id and b.status = 'waitlisted'),
    'my_position', (
      select q.position from (
        select rider_id, row_number() over (order by created_at) as position
        from public.bookings
        where ride_id = p_ride_id and status = 'waitlisted'
      ) q
      where q.rider_id = auth.uid()
    )
  );
$$;

-- Rider rates the driver after a trip.
create or replace function public.rate_driver(p_ride_id uuid, p_stars int, p_comment text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
  v_booking public.bookings%rowtype;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if p_stars is null or p_stars < 1 or p_stars > 5 then raise exception 'bad_stars'; end if;

  select * into v_ride from public.rides where id = p_ride_id;
  if not found then raise exception 'ride_not_found'; end if;

  select * into v_booking from public.bookings
   where ride_id = p_ride_id and rider_id = auth.uid()
     and status in ('confirmed', 'completed', 'no_show')
   order by created_at desc
   limit 1;
  if not found then raise exception 'no_booking'; end if;

  perform set_config('seatswap.server', 'on', true);

  insert into public.ratings (ride_id, rider_id, driver_id, stars, comment)
  values (p_ride_id, auth.uid(), v_ride.driver_id, p_stars, p_comment)
  on conflict (ride_id, rider_id)
    do update set stars = excluded.stars, comment = excluded.comment;

  update public.bookings set rated = true where id = v_booking.id;

  update public.profiles p
     set rating_sum = coalesce((select sum(r.stars) from public.ratings r where r.driver_id = p.id), 0),
         rating_count = coalesce((select count(*) from public.ratings r where r.driver_id = p.id), 0)
   where p.id = v_ride.driver_id;

  return jsonb_build_object('ok', true);
end $$;

-- Driver moves his own ride through its states.
create or replace function public.driver_set_ride_status(p_ride_id uuid, p_status text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides%rowtype;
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

  perform set_config('seatswap.server', 'on', true);

  update public.rides set status = p_status::public.ride_status where id = p_ride_id;

  if p_status = 'arrived' then
    update public.bookings set status = 'completed'
     where ride_id = p_ride_id and status = 'confirmed';
  end if;

  return jsonb_build_object('status', p_status);
end $$;

-- Driver marks a booked rider as picked up.
create or replace function public.driver_mark_pickup(p_booking_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select b.* into v_booking from public.bookings b
    join public.rides r on r.id = b.ride_id
   where b.id = p_booking_id
     and (r.driver_id = auth.uid() or public.is_admin());
  if not found then raise exception 'booking_not_found'; end if;

  perform set_config('seatswap.server', 'on', true);
  update public.bookings set picked_up = true where id = p_booking_id;
  return jsonb_build_object('ok', true);
end $$;

-- Driver marks a no-show: the seat is freed, the next waiting rider gets it,
-- and the rider loses commitment points.
-- Driver marks a no-show. Only a still-confirmed booking can transition, so a
-- second call is a clean no-op instead of a second penalty. The seat is freed,
-- the longest-waiting rider gets it, and the rider loses commitment points.
create or replace function public.driver_mark_no_show(p_booking_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_booking public.bookings%rowtype;
  v_ride public.rides%rowtype;
  v_next public.bookings%rowtype;
  v_promoted boolean := false;
  v_seat int;
  v_rows int;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select b.* into v_booking from public.bookings b
    join public.rides r on r.id = b.ride_id
   where b.id = p_booking_id
     and (r.driver_id = auth.uid() or public.is_admin())
   for update of b;
  if not found then raise exception 'booking_not_found'; end if;

  if v_booking.status <> 'confirmed' then
    return jsonb_build_object('ok', false, 'reason', 'not_active',
                              'status', v_booking.status);
  end if;

  select * into v_ride from public.rides where id = v_booking.ride_id for update;

  perform set_config('seatswap.server', 'on', true);

  update public.bookings set status = 'no_show'
   where id = v_booking.id and status = 'confirmed';
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    return jsonb_build_object('ok', false, 'reason', 'already_final');
  end if;

  update public.profiles set commitment_score = greatest(commitment_score - 15, 0)
   where id = v_booking.rider_id;

  select * into v_next from public.bookings
   where ride_id = v_ride.id and status = 'waitlisted'
   order by created_at limit 1 for update;
  if found then
    v_seat := public.next_free_seat(v_ride.id, v_ride.seats_total);
    update public.bookings set status = 'confirmed', seat_no = v_seat
     where id = v_next.id;
    v_promoted := true;
  end if;

  update public.rides
     set seats_taken = (select count(*) from public.bookings b
                         where b.ride_id = v_ride.id and b.status = 'confirmed')
   where id = v_ride.id;

  return jsonb_build_object(
    'ok', true,
    'promoted', v_promoted,
    'waitlisted_count', (select count(*) from public.bookings b
                          where b.ride_id = v_ride.id and b.status = 'waitlisted'));
end $$;

-- University bus: Going / Not Going. Not Going releases the seat and promotes
-- the longest-waiting student.
-- University bus: Going / Not Going. Not Going releases the seat and promotes
-- the longest-waiting student. The response carries counts and the caller's own
-- position, never another student's name.
create or replace function public.set_attendance(p_trip_id uuid, p_going boolean)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_trip public.campus_trips%rowtype;
  v_prev public.attendance_state;
  v_state public.attendance_state;
  v_going int;
  v_promoted_id uuid;
  v_promoted boolean := false;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into v_trip from public.campus_trips where id = p_trip_id for update;
  if not found then raise exception 'trip_not_found'; end if;

  select state into v_prev from public.attendance
   where trip_id = p_trip_id and student_id = auth.uid();

  select count(*) into v_going from public.attendance
   where trip_id = p_trip_id and state = 'going';

  if p_going then
    if v_going < v_trip.capacity then
      v_state := 'going';
    else
      v_state := 'waitlisted';
    end if;
  else
    v_state := 'not_going';
  end if;

  insert into public.attendance (trip_id, student_id, state, updated_at)
  values (p_trip_id, auth.uid(), v_state, now())
  on conflict (trip_id, student_id)
    do update set state = excluded.state, updated_at = now();

  if v_prev = 'going' and v_state <> 'going' then
    select a.student_id into v_promoted_id
      from public.attendance a
     where a.trip_id = p_trip_id and a.state = 'waitlisted'
     order by a.updated_at
     limit 1;

    if v_promoted_id is not null then
      update public.attendance set state = 'going', updated_at = now()
       where trip_id = p_trip_id and student_id = v_promoted_id;
      v_promoted := true;
      if v_promoted_id = auth.uid() then
        v_state := 'going';
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'state', v_state,
    'promoted', v_promoted,
    'going', (select count(*) from public.attendance where trip_id = p_trip_id and state = 'going'),
    'waitlisted', (select count(*) from public.attendance where trip_id = p_trip_id and state = 'waitlisted'),
    'my_position', (select q.position from (
        select student_id, row_number() over (order by updated_at) as position
        from public.attendance
        where trip_id = p_trip_id and state = 'waitlisted') q
      where q.student_id = auth.uid()));
end $$;

-- Admin approves / rejects a driver licence.
create or replace function public.admin_set_licence_status(p_driver_id uuid, p_status text)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not_admin'; end if;
  if p_status not in ('pending', 'approved', 'rejected') then raise exception 'bad_status'; end if;

  perform set_config('seatswap.server', 'on', true);

  update public.driver_licences
     set status = p_status, reviewed_at = now(), reviewed_by = auth.uid()
   where driver_id = p_driver_id;
  if not found then raise exception 'no_licence'; end if;

  update public.profiles set verified = (p_status = 'approved') where id = p_driver_id;
  return jsonb_build_object('ok', true);
end $$;

-- Admin promotion. The profiles guard trigger blocks a plain UPDATE on role,
-- so promotion has to go through this security-definer function (it sets the
-- server flag first). Executable by the service role only; from the SQL editor
-- you are the postgres owner, so call it as:
--   select public.promote_to_admin('someone@example.com');
create or replace function public.promote_to_admin(p_email text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  select id into v_id from auth.users where lower(email) = lower(p_email);
  if v_id is null then raise exception 'user_not_found'; end if;

  perform set_config('seatswap.server', 'on', true);
  update public.profiles set role = 'admin' where id = v_id;
  return jsonb_build_object('ok', true, 'user_id', v_id);
end $$;
revoke all on function public.promote_to_admin(text) from public, anon, authenticated;
grant execute on function public.promote_to_admin(text) to service_role;

-- ------------------------------------------------------------- privileges ----
-- Least privilege. Anonymous visitors get nothing at all. A signed-in user gets
-- exactly the columns and verbs the app uses, and RLS narrows every one of them
-- to the caller's own rows. Nothing here is inherited by default.

grant usage on schema public to anon, authenticated;

revoke all on public.profiles, public.rides, public.bookings, public.ratings,
              public.campus_trips, public.attendance, public.driver_licences
  from anon;
revoke all on public.ride_stats, public.campus_trip_stats, public.my_profile
  from anon;

-- profiles: a rider may read a driver's name, role, rating and verified badge.
-- Commitment score is NOT in the grant; it only comes back through my_profile,
-- for the caller's own row. The only column a client may write is its own name.
revoke all on public.profiles from authenticated;
grant select (id, full_name, role, rating_sum, rating_count, verified, plate,
              vehicle_type, created_at)
  on public.profiles to authenticated;
grant update (full_name, plate, vehicle_type) on public.profiles to authenticated;

-- rides: read the network, write only rows RLS accepts (the owning driver).
grant select, insert, update, delete on public.rides to authenticated;

-- bookings / ratings / attendance: read only - every write is an RPC.
grant select on public.bookings to authenticated;
grant select on public.ratings to authenticated;
grant select on public.attendance to authenticated;

-- campus trips: read all, write the ones you own.
grant select, insert, update, delete on public.campus_trips to authenticated;

-- driver licences: the driver manages his own row, an admin reviews it. The
-- RLS policies below keep the row private to the driver and the admin.
grant select, insert, update, delete on public.driver_licences to authenticated;

-- aggregate views: counts only, signed-in users only.
grant select on public.ride_stats to authenticated;
grant select on public.campus_trip_stats to authenticated;
grant select on public.my_profile to authenticated;

-- Helper functions are internal: no API caller can execute them.
revoke all on function public.next_free_seat(uuid, int) from public, anon, authenticated;
revoke all on function public.my_waitlist_position(uuid) from public, anon, authenticated;
revoke all on function public.handle_new_user() from public, anon, authenticated;
revoke all on function public.profiles_guard() from public, anon, authenticated;
revoke all on function public.promote_to_admin(text) from public, anon, authenticated;
grant execute on function public.promote_to_admin(text) to service_role;

-- is_admin() is called from RLS policies, so signed-in users need to execute it.
revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- The RPC surface, signed-in users only.
revoke all on function public.book_seat(uuid) from public, anon;
revoke all on function public.cancel_booking(uuid) from public, anon;
revoke all on function public.waitlist_info(uuid) from public, anon;
revoke all on function public.rate_driver(uuid, int, text) from public, anon;
revoke all on function public.driver_set_ride_status(uuid, text) from public, anon;
revoke all on function public.driver_mark_pickup(uuid) from public, anon;
revoke all on function public.driver_mark_no_show(uuid) from public, anon;
revoke all on function public.set_attendance(uuid, boolean) from public, anon;
revoke all on function public.admin_set_licence_status(uuid, text) from public, anon;

grant execute on function public.book_seat(uuid) to authenticated;
grant execute on function public.cancel_booking(uuid) to authenticated;
grant execute on function public.waitlist_info(uuid) to authenticated;
grant execute on function public.rate_driver(uuid, int, text) to authenticated;
grant execute on function public.driver_set_ride_status(uuid, text) to authenticated;
grant execute on function public.driver_mark_pickup(uuid) to authenticated;
grant execute on function public.driver_mark_no_show(uuid) to authenticated;
grant execute on function public.set_attendance(uuid, boolean) to authenticated;
grant execute on function public.admin_set_licence_status(uuid, text) to authenticated;

-- -------------------------------------------------------- row level security -
alter table public.profiles     enable row level security;
alter table public.rides        enable row level security;
alter table public.bookings     enable row level security;
alter table public.ratings      enable row level security;
alter table public.campus_trips enable row level security;
alter table public.attendance   enable row level security;

-- profiles: everyone signed in can read names / ratings (needed to show a
-- driver on a ride). Only the owner can update his row, and the guard trigger
-- keeps role, scores and licence status out of his hands.
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles
  for select to authenticated using (true);

drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles
  for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- rides: read for every signed-in rider, writes only for the owning driver.
drop policy if exists rides_select on public.rides;
create policy rides_select on public.rides
  for select to authenticated using (true);

drop policy if exists rides_insert_own on public.rides;
create policy rides_insert_own on public.rides
  for insert to authenticated
  with check (driver_id = auth.uid() and exists (
    select 1 from public.profiles p where p.id = auth.uid() and p.role = 'driver'
  ));

drop policy if exists rides_update_own on public.rides;
create policy rides_update_own on public.rides
  for update to authenticated
  using (driver_id = auth.uid())
  with check (driver_id = auth.uid());

drop policy if exists rides_delete_own on public.rides;
create policy rides_delete_own on public.rides
  for delete to authenticated using (driver_id = auth.uid());

-- bookings: a rider sees his own rows, a driver sees the manifest of his ride.
-- No insert/update/delete policies on purpose: every write goes through the
-- RPCs above so seat numbers and waitlists stay consistent.
drop policy if exists bookings_select on public.bookings;
create policy bookings_select on public.bookings
  for select to authenticated
  using (
    rider_id = auth.uid()
    or exists (select 1 from public.rides r
                where r.id = bookings.ride_id and r.driver_id = auth.uid())
    or public.is_admin()
  );

-- ratings: own rating, or the driver being rated.
drop policy if exists ratings_select on public.ratings;
create policy ratings_select on public.ratings
  for select to authenticated
  using (rider_id = auth.uid() or driver_id = auth.uid() or public.is_admin());

-- campus trips: readable by all, written by the owner.
drop policy if exists campus_trips_select on public.campus_trips;
create policy campus_trips_select on public.campus_trips
  for select to authenticated using (true);

drop policy if exists campus_trips_insert_own on public.campus_trips;
create policy campus_trips_insert_own on public.campus_trips
  for insert to authenticated with check (owner_id = auth.uid());

drop policy if exists campus_trips_update_own on public.campus_trips;
create policy campus_trips_update_own on public.campus_trips
  for update to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists campus_trips_delete_own on public.campus_trips;
create policy campus_trips_delete_own on public.campus_trips
  for delete to authenticated using (owner_id = auth.uid());

-- attendance: own row, or the trip owner's manifest.
drop policy if exists attendance_select on public.attendance;
create policy attendance_select on public.attendance
  for select to authenticated
  using (
    student_id = auth.uid()
    or exists (select 1 from public.campus_trips t
                where t.id = attendance.trip_id and t.owner_id = auth.uid())
    or public.is_admin()
  );

alter table public.driver_licences enable row level security;

-- Private: only the driver himself and an admin can read the licence row.
drop policy if exists driver_licences_select on public.driver_licences;
create policy driver_licences_select on public.driver_licences
  for select to authenticated
  using (driver_id = auth.uid() or public.is_admin());

-- The driver may upload or replace his own licence, and the row can only be
-- written with status 'pending'. Approval happens through the admin RPC, which
-- runs as the definer and is therefore not limited by this policy.
drop policy if exists driver_licences_insert_own on public.driver_licences;
create policy driver_licences_insert_own on public.driver_licences
  for insert to authenticated
  with check (driver_id = auth.uid() and status = 'pending');

drop policy if exists driver_licences_update_own on public.driver_licences;
create policy driver_licences_update_own on public.driver_licences
  for update to authenticated
  using (driver_id = auth.uid())
  with check (driver_id = auth.uid() and status = 'pending');

drop policy if exists driver_licences_delete_own on public.driver_licences;
create policy driver_licences_delete_own on public.driver_licences
  for delete to authenticated using (driver_id = auth.uid());

-- ------------------------------------------------ storage: driver licences ---
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('licences', 'licences', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do update
  set public = false,
      file_size_limit = 5242880,
      allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'];

-- Files live at <auth.uid()>/<file>, so the first folder segment is the owner.
drop policy if exists licences_read on storage.objects;
create policy licences_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'licences'
    and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin())
  );

drop policy if exists licences_insert on storage.objects;
create policy licences_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'licences'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists licences_update on storage.objects;
create policy licences_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'licences'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'licences'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists licences_delete on storage.objects;
create policy licences_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'licences'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- ------------------------------------------------------------------ notes ----
-- Make an account an admin (run once in this SQL editor, replace the email):
--   select public.promote_to_admin('admin@example.com');
-- Do not UPDATE profiles.role directly: the profiles_guard trigger reverts role
-- changes that do not come from a security-definer function.
--
-- Optional sample campus trip (replace the owner email with a driver/admin):
--   insert into public.campus_trips (owner_id, route_name, depart_at, capacity)
--   select u.id, 'El Shorouk - Innovation University',
--          date_trunc('day', now()) + interval '1 day 7 hours', 30
--     from auth.users u where u.email = 'driver@example.com';
-- =============================================================================
