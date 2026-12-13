-- SeatSwap: opt-in bearer links. Only the creator's location is eligible.
-- The app must present the exact audience/expiry and allow revocation.
create table if not exists public.ride_shares (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  created_by uuid not null references public.profiles(id) on delete cascade,
  token_hash bytea not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  check (expires_at > created_at and expires_at <= created_at + interval '24 hours')
);
create index if not exists ride_shares_active_party on public.ride_shares(ride_id, created_by) where revoked_at is null;
alter table public.ride_shares enable row level security;
revoke all on public.ride_shares from public, anon, authenticated;

create or replace function public.create_ride_share(p_ride_id uuid, p_consent_to_share_my_location boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare
  v_me uuid:=auth.uid();
  v_token text;
  v_id uuid;
  v_expires timestamptz;
begin
  if v_me is null then raise exception 'not_authenticated'; end if;
  if p_ride_id is null or p_consent_to_share_my_location is distinct from true then raise exception 'share_consent_required'; end if;
  perform pg_advisory_xact_lock(hashtextextended('seatswap-location:'||p_ride_id::text||':'||v_me::text,0));
  if not (public.is_ride_driver(p_ride_id) or public.has_active_booking(p_ride_id)) then raise exception 'not_on_this_ride'; end if;
  if not public.ride_is_active(p_ride_id) then raise exception 'ride_not_active'; end if;
  if public.sharing_stopped(p_ride_id,v_me) then raise exception 'sharing_stopped'; end if;
  if exists(select 1 from public.ride_shares s where s.ride_id=p_ride_id and s.created_by=v_me and s.revoked_at is null and s.expires_at>now()) then
    raise exception 'active_share_exists';
  end if;
  v_token:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
  insert into public.ride_shares(ride_id,created_by,token_hash,expires_at)
  values(p_ride_id,v_me,sha256(convert_to(v_token,'UTF8')),now()+interval '24 hours')
  returning id,expires_at into v_id,v_expires;
  return jsonb_build_object('share_id',v_id,'token',v_token,'expires_at',v_expires);
end $$;
revoke all on function public.create_ride_share(uuid,boolean) from public, anon;
grant execute on function public.create_ride_share(uuid,boolean) to authenticated;

create or replace function public.revoke_ride_share(p_share_id uuid)
returns boolean language sql security definer set search_path=pg_catalog,public as $$
  with changed as (
    update public.ride_shares s set revoked_at=now()
     where s.id=p_share_id and s.created_by=auth.uid() and s.revoked_at is null returning 1)
  select exists(select 1 from changed);
$$;
revoke all on function public.revoke_ride_share(uuid) from public, anon;
grant execute on function public.revoke_ride_share(uuid) to authenticated;

create or replace function public.my_ride_share(p_ride_id uuid)
returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$
  select jsonb_build_object('share_id',s.id,'expires_at',s.expires_at)
    from public.ride_shares s where s.ride_id=p_ride_id and s.created_by=auth.uid()
      and s.revoked_at is null and s.expires_at>now() and public.ride_is_active(s.ride_id)
    order by s.created_at desc limit 1;
$$;
revoke all on function public.my_ride_share(uuid) from public, anon;
grant execute on function public.my_ride_share(uuid) to authenticated;

create or replace function public.revoke_shares_on_location_stop()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  update public.ride_shares s set revoked_at=now()
   where s.ride_id=new.ride_id and s.created_by=new.user_id and s.revoked_at is null;
  return new;
end $$;
revoke all on function public.revoke_shares_on_location_stop() from public, anon, authenticated;
drop trigger if exists share_stop_revokes_links on public.ride_sharing_stops;
create trigger share_stop_revokes_links after insert or update on public.ride_sharing_stops
for each row execute function public.revoke_shares_on_location_stop();

-- End/waitlist transitions revoke current links permanently, so restoring a
-- booking or ride state cannot silently restore a prior public link.
create or replace function public.revoke_shares_on_ride_end()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  update public.ride_shares s set revoked_at=now() where s.ride_id=new.id and s.revoked_at is null;
  return new;
end $$;
revoke all on function public.revoke_shares_on_ride_end() from public, anon, authenticated;
drop trigger if exists share_ride_end_revokes_links on public.rides;
create trigger share_ride_end_revokes_links after update on public.rides for each row
when (old.status is distinct from new.status and new.status in ('arrived','cancelled')) execute function public.revoke_shares_on_ride_end();

create or replace function public.revoke_shares_on_booking_end()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  if not exists(select 1 from public.bookings b where b.ride_id=old.ride_id and b.rider_id=old.rider_id and b.status='confirmed') then
    update public.ride_shares s set revoked_at=now()
      where s.ride_id=old.ride_id and s.created_by=old.rider_id and s.revoked_at is null;
  end if;
  return null;
end $$;
revoke all on function public.revoke_shares_on_booking_end() from public, anon, authenticated;
drop trigger if exists share_booking_end_revokes_links on public.bookings;
create trigger share_booking_end_revokes_links after update or delete on public.bookings for each row
when (old.status='confirmed') execute function public.revoke_shares_on_booking_end();

create or replace function public.public_shared_ride(p_token text)
returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$
  select jsonb_build_object('route_line',r.route_line,'status',r.status,
    'vehicle_type',case when p.vehicle_type in ('microbus','minibus','bus','van') then p.vehicle_type else r.kind::text end,
    'eta_minutes',null,
    'position',case when l.user_id is not null then jsonb_build_object('lat',l.lat,'lng',l.lng,'updated_at',l.updated_at) else null end)
    from public.ride_shares s
    join public.rides r on r.id=s.ride_id
    left join public.profiles p on p.id=r.driver_id
    left join public.ride_locations l on l.ride_id=s.ride_id and l.user_id=s.created_by and l.updated_at>now()-interval '2 minutes'
   where p_token ~ '^[0-9a-f]{64}$' and s.token_hash=sha256(convert_to(p_token,'UTF8'))
     and s.revoked_at is null and s.expires_at>now()
     and r.status in ('scheduled','boarding','departed')
     and not public.sharing_stopped(s.ride_id,s.created_by)
     and (s.created_by=r.driver_id or exists(select 1 from public.bookings b
           where b.ride_id=s.ride_id and b.rider_id=s.created_by and b.status='confirmed'));
$$;
revoke all on function public.public_shared_ride(text) from public;
grant execute on function public.public_shared_ride(text) to anon,authenticated;
