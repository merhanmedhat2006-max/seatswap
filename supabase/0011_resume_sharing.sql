-- 0011_resume_sharing.sql
-- Two things the app needed after the stop-sharing build:
--
-- 1. A way back. 0010 records a stop marker per ride and per user, and every
--    write path refuses once it exists. Nothing cleared it, so a driver who
--    tapped "نزلت" once could never share again on that ride: push_location
--    raised sharing_stopped for the rest of the ride. resume_sharing clears the
--    caller's own marker, so sharing can be turned back on deliberately.
--
-- 2. A public ride card, for the link a rider shares. It returns only what the
--    rider already chose to send: route, driver first name, car, time, price,
--    seats left, status, and the last shared positions. No phone numbers, no
--    booking details, no rider names.
--
-- Idempotent: safe to run again.

-- ----------------------------------------------------------- resume --------
create or replace function public.resume_sharing(p_ride_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_cleared int := 0;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  -- Same parties as rider_got_off: the ride's driver, or anyone holding a
  -- booking on it. Nobody else can turn someone else's sharing back on.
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

  if not public.ride_is_active(p_ride_id) then
    raise exception 'ride_not_active';
  end if;

  delete from public.ride_sharing_stops
   where ride_id = p_ride_id and user_id = auth.uid();
  get diagnostics v_cleared = row_count;

  return jsonb_build_object('ok', true, 'cleared', v_cleared, 'sharing', true);
end $$;

revoke all on function public.resume_sharing(uuid) from public, anon;
grant execute on function public.resume_sharing(uuid) to authenticated;

-- ------------------------------------------------------- public ride card --
-- One row per ride, readable by anyone holding the link. Positions are only
-- included while they are fresh (the app's own rule: two minutes), so a shared
-- link never leaks where somebody was an hour ago.
create or replace function public.public_ride(p_ride_id uuid)
returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', r.id,
    'kind', r.kind,
    'operator', r.operator_name,
    'from', r.from_label,
    'to', r.to_label,
    'stops', to_jsonb(r.stops),
    'depart_at', r.depart_at,
    'price', r.price,
    'seats_total', r.seats_total,
    'seats_taken', r.seats_taken,
    'status', r.status,
    'driver', nullif(split_part(coalesce(p.full_name, ''), ' ', 1), ''),
    'plate', p.plate,
    'vehicle', p.vehicle_type,
    'rating', case when p.rating_count > 0
                   then round(p.rating_sum::numeric / p.rating_count, 1) else null end,
    'lat', r.lat,
    'lng', r.lng,
    'positions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', l.user_id, 'lat', l.lat, 'lng', l.lng,
               'updated_at', l.updated_at))
        from public.ride_locations l
       where l.ride_id = r.id
         and l.updated_at > now() - interval '2 minutes'
    ), '[]'::jsonb)
  )
  from public.rides r
  left join public.profiles p on p.id = r.driver_id
  where r.id = p_ride_id;
$$;

revoke all on function public.public_ride(uuid) from public;
grant execute on function public.public_ride(uuid) to anon, authenticated;
