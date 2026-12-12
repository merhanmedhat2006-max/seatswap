-- 0010_stop_sharing.sql
-- The rider (or the driver) ends his own location sharing on a ride.
--
-- A one-time delete is not enough: push_location recreates the row on the next
-- ping, and a ping can already be in flight when the button is tapped. So the
-- stop is a fact recorded per ride and per user, and every write path refuses a
-- position once that fact exists.
--
-- Idempotent: safe to run again.

-- ------------------------------------------------------- the stop marker ----
create table if not exists public.ride_sharing_stops (
  ride_id    uuid not null references public.rides (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  stopped_at timestamptz not null default now(),
  primary key (ride_id, user_id)
);

alter table public.ride_sharing_stops enable row level security;
-- No policies: no client reads or writes this table. Only the definer RPCs below
-- touch it, and the helper answers a yes/no question for the caller's own row.

create or replace function public.sharing_stopped(p_ride_id uuid, p_user_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.ride_sharing_stops s
     where s.ride_id = p_ride_id and s.user_id = p_user_id
  );
$$;

revoke all on function public.sharing_stopped(uuid, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------- the stop -----
create or replace function public.rider_got_off(p_ride_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_removed int := 0;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  -- A rider on the ride, or the ride's own driver even when nobody has booked:
  -- both must be able to end their own sharing.
  if not (
    exists (
      select 1 from public.rides r
       where r.id = p_ride_id and r.driver_id = auth.uid()
    )
    or exists (
      select 1 from public.bookings b
       where b.ride_id = p_ride_id and b.rider_id = auth.uid()
    )
  ) then
    raise exception 'not_on_this_ride';
  end if;

  insert into public.ride_sharing_stops (ride_id, user_id, stopped_at)
  values (p_ride_id, auth.uid(), now())
  on conflict (ride_id, user_id) do update set stopped_at = now();

  delete from public.ride_locations
   where ride_id = p_ride_id and user_id = auth.uid();
  get diagnostics v_removed = row_count;

  return jsonb_build_object('ok', true, 'removed', v_removed, 'stopped', true);
end $$;

revoke all on function public.rider_got_off(uuid) from public, anon;
grant execute on function public.rider_got_off(uuid) to authenticated;

-- ------------------------------------------------------- every write path ---
-- push_location refuses once the caller has stopped, so a ping in flight cannot
-- bring the row back.
create or replace function public.push_location(
  p_ride_id uuid,
  p_lat double precision,
  p_lng double precision
)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if public.sharing_stopped(p_ride_id, auth.uid()) then
    raise exception 'sharing_stopped';
  end if;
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

-- And a direct write to the table is refused too, so the rule does not depend
-- on the app going through the RPC.
create or replace function public.ride_locations_guard_stop()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.sharing_stopped(new.ride_id, new.user_id) then
    raise exception 'sharing_stopped';
  end if;
  return new;
end $$;

drop trigger if exists ride_locations_stop on public.ride_locations;
create trigger ride_locations_stop
  before insert or update on public.ride_locations
  for each row execute function public.ride_locations_guard_stop();

-- ------------------------------------------------------------ unread --------
-- Unread messages per thread, for the caller only: what he has not read yet,
-- written by the other party.
create or replace function public.my_unread_counts()
returns table (booking_id uuid, unread int)
language sql stable security definer set search_path = public as $$
  select m.booking_id, count(*)::int
    from public.ride_messages m
    join public.bookings b on b.id = m.booking_id
    join public.rides r on r.id = b.ride_id
   where m.read_at is null
     and m.sender_id <> auth.uid()
     and (b.rider_id = auth.uid() or r.driver_id = auth.uid())
   group by m.booking_id;
$$;

revoke all on function public.my_unread_counts() from public, anon;
grant execute on function public.my_unread_counts() to authenticated;
