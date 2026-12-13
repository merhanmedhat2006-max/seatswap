-- 0011_resume_sharing.sql
-- One thing the app needed after the stop-sharing build:
--
-- 1. A way back. 0010 records a stop marker per ride and per user, and every
--    write path refuses once it exists. Nothing cleared it, so a driver who
--    tapped "نزلت" once could never share again on that ride: push_location
--    raised sharing_stopped for the rest of the ride. resume_sharing clears the
--    caller's own marker, so sharing can be turned back on deliberately.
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
