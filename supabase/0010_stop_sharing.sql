-- 0010_stop_sharing.sql
-- The rider ends his own location sharing when he gets off.
--
-- There is no delete policy on ride_locations (0003 only allows select, insert
-- and update), so this is a security-definer RPC that removes exactly the
-- caller's own row. Nothing else can be removed with it.
--
-- Idempotent: safe to run again.

create or replace function public.rider_got_off(p_ride_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_removed int := 0;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  -- Only a rider who actually holds a booking on this ride may stop sharing
  -- here; the driver ends his own sharing the same way.
  if not exists (
    select 1
      from public.bookings b
      join public.rides r on r.id = b.ride_id
     where b.ride_id = p_ride_id
       and (b.rider_id = auth.uid() or r.driver_id = auth.uid())
  ) then
    raise exception 'not_on_this_ride';
  end if;

  delete from public.ride_locations
   where ride_id = p_ride_id and user_id = auth.uid();
  get diagnostics v_removed = row_count;

  return jsonb_build_object('ok', true, 'removed', v_removed);
end $$;

revoke all on function public.rider_got_off(uuid) from public, anon;
grant execute on function public.rider_got_off(uuid) to authenticated;

-- Unread messages per thread, for the caller only: what he has not read yet,
-- written by the other party. Security definer so it can count without the
-- client pulling every row, and it answers only about the caller's own threads.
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
