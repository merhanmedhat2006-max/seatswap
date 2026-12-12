-- 0009_driver_avatar.sql
-- Driver profile picture, and editing a posted ride.
--
-- The picture is not a document: a rider is meant to see it. Read access is
-- narrow - the caller's own file, an avatar a driver is using on a ride that is
-- still open, or the driver's avatar on a ride the caller booked - so the
-- bucket is never a browsable directory. Writes are driver-only, into the
-- caller's own folder, and the stored path must sit in the profile owner's own
-- folder so nobody can point his profile at somebody else's object.
--
-- The identity bucket and its policies are untouched.
--
-- Idempotent: safe to run again.

-- ------------------------------------------------------------- avatar --------
alter table public.profiles add column if not exists avatar_path text;

-- profiles is column-granted, so the new column has to be granted explicitly.
grant select (avatar_path) on public.profiles to authenticated;
grant update (avatar_path) on public.profiles to authenticated;

-- The path must be inside the caller's own folder, or it is refused outright.
create or replace function public.profiles_guard_avatar()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.avatar_path is null or new.avatar_path = '' then
    return new;
  end if;
  if split_part(new.avatar_path, '/', 1) <> new.id::text then
    raise exception 'bad_avatar_path';
  end if;
  return new;
end $$;

drop trigger if exists profiles_guard_avatar_trg on public.profiles;
create trigger profiles_guard_avatar_trg
  before insert or update on public.profiles
  for each row execute function public.profiles_guard_avatar();

-- my_profile exposes the column to its owner. Same columns, same order,
-- avatar_path appended.
create or replace view public.my_profile as
  select p.id,
         p.full_name,
         p.role,
         p.commitment_score,
         p.rating_sum,
         p.rating_count,
         p.verified,
         p.created_at,
         (select d.licence_path from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'licence') as licence_path,
         (select d.status from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'licence') as licence_status,
         (select d.uploaded_at from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'licence') as licence_uploaded_at,
         p.plate,
         p.vehicle_type,
         (select d.licence_path from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'national_id') as id_path,
         (select d.status from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'national_id') as id_status,
         (select d.uploaded_at from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'national_id') as id_uploaded_at,
         (select d.licence_path from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'vehicle') as vehicle_path,
         (select d.status from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'vehicle') as vehicle_status,
         (select d.uploaded_at from public.driver_licences d
           where d.driver_id = p.id and d.doc_type = 'vehicle') as vehicle_uploaded_at,
         p.avatar_path
  from public.profiles p
  where p.id = auth.uid();

grant select on public.my_profile to authenticated;
revoke all on public.my_profile from anon;

-- ------------------------------------------------------------- bucket -------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = false,
      file_size_limit = 5242880,
      allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

-- --------------------------------------------------------------- reads ------
-- Three ways in, nothing else: your own file; an avatar a driver is actually
-- using on a ride that is still open; or the avatar of the driver on a ride you
-- booked, so a thread keeps his photo after the ride closes. In every case the
-- object must sit in the profile owner's own folder and the profile must be a
-- driver, so a profile cannot borrow another account's photo.
drop policy if exists avatars_read on storage.objects;
create policy avatars_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'avatars'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (
        select 1
          from public.profiles p
         where p.avatar_path = name
           and p.role = 'driver'
           and split_part(p.avatar_path, '/', 1) = p.id::text
           and (
             exists (
               select 1 from public.rides r
                where r.driver_id = p.id
                  and r.status in ('scheduled', 'boarding', 'departed')
             )
             or exists (
               select 1
                 from public.bookings b
                 join public.rides r2 on r2.id = b.ride_id
                where r2.driver_id = p.id
                  and b.rider_id = auth.uid()
             )
           )
      )
    )
  );

-- -------------------------------------------------------------- writes ------
-- Drivers only, into their own folder.
drop policy if exists avatars_write on storage.objects;
create policy avatars_write on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.profiles p
       where p.id = auth.uid() and p.role = 'driver'
    )
  );

drop policy if exists avatars_update on storage.objects;
create policy avatars_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.profiles p
       where p.id = auth.uid() and p.role = 'driver'
    )
  )
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.profiles p
       where p.id = auth.uid() and p.role = 'driver'
    )
  );

drop policy if exists avatars_delete on storage.objects;
create policy avatars_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- --------------------------------------------------------- edit a ride ------
-- The driver changes seats, fare and departure time on his own ride while it is
-- still scheduled or boarding. The seat total can never fall below the seats
-- already booked, and nothing is clamped silently: each rule raises a name the
-- app turns into a plain message.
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

  select count(*) into v_booked
    from public.bookings b
   where b.ride_id = p_ride_id
     and b.status in ('confirmed', 'completed');

  if p_seats_total is null or p_seats_total < 1 then
    raise exception 'seats_invalid';
  end if;
  -- A booked seat is never taken away: the total cannot drop below the seats
  -- already booked, and the call is refused instead of clamping.
  if p_seats_total < v_booked then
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

  perform set_config('seatswap.server', 'off', true);

  return jsonb_build_object(
    'ok', true, 'seats_total', p_seats_total, 'booked', v_booked);
end $$;

revoke all on function public.driver_update_ride(uuid, int, numeric, timestamptz)
  from public, anon;
grant execute on function public.driver_update_ride(uuid, int, numeric, timestamptz)
  to authenticated;

-- Direct writes to these columns are not the driver's: they go through the RPC
-- above, so the seat rule cannot be skipped with a PATCH. Same pattern as the
-- status pin from 0005, extended to the columns this feature edits.
create or replace function public.rides_guard_status()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('seatswap.server', true), '') <> 'on'
     and not public.is_admin() then
    new.status := old.status;
    new.seats_total := old.seats_total;
    new.price := old.price;
    new.depart_at := old.depart_at;
  end if;
  return new;
end $$;

drop trigger if exists rides_status_guard on public.rides;
create trigger rides_status_guard
  before update on public.rides
  for each row execute function public.rides_guard_status();
