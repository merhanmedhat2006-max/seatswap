-- 0004_driver_documents.sql
-- A driver proves three documents: the national ID card, the licence, and a
-- photo of the car. One row per document in the existing driver_licences
-- table, one status each.
--
-- Two private buckets:
--   identity - the national ID and the licence. The driver and an admin only.
--   vehicle  - the car photo. Readable by any signed-in user, so a rider can
--              recognise the car. Neither bucket is public.
--
-- No waiting: a document is stored and approved in the same call, so the badge
-- appears at once. An admin can still reject a document later.
--
-- A document counts only when a real object exists in the right bucket under
-- the driver's own uid folder, checked by a security-definer helper that
-- authenticated users cannot execute, so nobody can probe another driver.
--
-- Idempotent: safe to run again on a project where it already ran.

-- ---------------------------------------------------------------- shape -----
alter table public.driver_licences
  add column if not exists doc_type text not null default 'licence';

alter table public.driver_licences drop constraint if exists driver_licences_pkey;
alter table public.driver_licences
  add constraint driver_licences_pkey primary key (driver_id, doc_type);

alter table public.driver_licences drop constraint if exists driver_licences_doc_type_check;
alter table public.driver_licences
  add constraint driver_licences_doc_type_check
  check (doc_type in ('licence', 'national_id', 'vehicle'));

create index if not exists driver_licences_driver_idx
  on public.driver_licences (driver_id);
create index if not exists driver_licences_vehicle_idx
  on public.driver_licences (doc_type) where doc_type = 'vehicle';

alter table public.driver_licences alter column status set default 'approved';

-- ---------------------------------------------------------------- buckets ----
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('identity', 'identity', false, 5242880,
   array['image/jpeg', 'image/png', 'image/webp', 'application/pdf']),
  ('vehicle', 'vehicle', false, 5242880,
   array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- identity: the driver is the only account that reads his own ID and licence
-- files. An admin sees the document status, never the image.
drop policy if exists identity_read on storage.objects;
create policy identity_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'identity'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists identity_write on storage.objects;
create policy identity_write on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'identity'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists identity_update on storage.objects;
create policy identity_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'identity'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'identity'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists identity_delete on storage.objects;
create policy identity_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'identity'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- vehicle: the driver reads his own photo, and a rider reads it only while he
-- holds a confirmed booking on one of that driver's rides. Nobody else can
-- browse car photos.
drop policy if exists vehicle_read on storage.objects;
create policy vehicle_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'vehicle'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (
        select 1
          from public.bookings b
          join public.rides r on r.id = b.ride_id
         where r.driver_id::text = (storage.foldername(name))[1]
           and b.rider_id = auth.uid()
           and b.status in ('confirmed', 'completed')
      )
    )
  );

drop policy if exists vehicle_write on storage.objects;
create policy vehicle_write on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'vehicle'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists vehicle_update on storage.objects;
create policy vehicle_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'vehicle'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'vehicle'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists vehicle_delete on storage.objects;
create policy vehicle_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'vehicle'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- The old bucket keeps its own owner-or-admin policies from schema.sql; the
-- path-substring rule from the earlier draft of this migration goes away.
drop policy if exists licences_read_vehicle on storage.objects;

-- ------------------------------------------- does the file really exist? -----
-- The bucket a document type belongs in.
create or replace function public.document_bucket(p_doc_type text)
returns text
language sql immutable as $$
  select case when p_doc_type = 'vehicle' then 'vehicle' else 'identity' end;
$$;

-- True only when the row exists, the object exists in the right bucket under
-- the driver's own folder, and the row is approved. Not executable by clients:
-- the rides policy and the badge trigger call it as the owner.
create or replace function public.driver_document_present(
  p_driver_id uuid, p_doc_type text)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1
      from public.driver_licences d
      join storage.objects o
        on o.bucket_id = public.document_bucket(d.doc_type)
       and o.name = d.licence_path
     where d.driver_id = p_driver_id
       and d.doc_type = p_doc_type
       and d.status = 'approved'
       and split_part(d.licence_path, '/', 1) = p_driver_id::text
       -- one file may stand for one document only
       and not exists (
         select 1 from public.driver_licences d2
          where d2.driver_id = p_driver_id
            and d2.doc_type <> d.doc_type
            and d2.licence_path = d.licence_path)
  );
$$;

revoke all on function public.driver_document_present(uuid, text) from public, anon, authenticated;

-- The only thing a client may ask: am I, the caller, complete? It answers for
-- auth.uid() alone, so it cannot be used to probe another driver.
create or replace function public.my_documents_complete()
returns boolean
language sql stable security definer set search_path = public as $$
  select public.driver_document_present(auth.uid(), 'licence')
     and public.driver_document_present(auth.uid(), 'national_id')
     and public.driver_document_present(auth.uid(), 'vehicle');
$$;

revoke all on function public.my_documents_complete() from public, anon;
grant execute on function public.my_documents_complete() to authenticated;

-- ------------------------------------------------ guard: client may not ------
-- A client writes the document type, its own path and the fact that it is
-- approved. Review fields and the row's identity are server owned. A rejected
-- document stays rejected until a NEW object is uploaded for it: pointing at
-- another file that already existed does not lift the rejection.
create or replace function public.driver_documents_guard()
returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_doc_type text;
  v_bucket text;
  v_fresh boolean;
begin
  if coalesce(current_setting('seatswap.server', true), '') = 'on' or public.is_admin() then
    return new;
  end if;

  -- The row's identity is the old row's, so nothing can be re-aimed by an
  -- update. The bucket follows the pinned type, never the incoming one.
  if tg_op = 'UPDATE' then
    new.driver_id := old.driver_id;
    new.doc_type := old.doc_type;
    new.reviewed_at := old.reviewed_at;
    new.reviewed_by := old.reviewed_by;
  end if;

  v_doc_type := new.doc_type;
  v_bucket := public.document_bucket(v_doc_type);

  if v_doc_type not in ('licence', 'national_id', 'vehicle') then
    raise exception 'bad_doc_type';
  end if;

  if split_part(new.licence_path, '/', 1) <> new.driver_id::text then
    raise exception 'bad_document_path';
  end if;

  -- The object has to exist, on insert and on update alike.
  if not exists (
    select 1 from storage.objects o
     where o.bucket_id = v_bucket and o.name = new.licence_path
  ) then
    raise exception 'document_object_missing';
  end if;

  -- One file may stand for one document only.
  if exists (
    select 1 from public.driver_licences d
     where d.driver_id = new.driver_id
       and d.doc_type <> v_doc_type
       and d.licence_path = new.licence_path
  ) then
    raise exception 'duplicate_document_object';
  end if;

  if tg_op = 'INSERT' then
    new.status := 'approved';
    new.reviewed_at := null;
    new.reviewed_by := null;
    return new;
  end if;

  if old.status = 'rejected' then
    -- Only an object uploaded after the rejection lifts it.
    select exists (
      select 1 from storage.objects o
       where o.bucket_id = v_bucket
         and o.name = new.licence_path
         and o.created_at > coalesce(old.reviewed_at, to_timestamp(0))
    ) into v_fresh;
    if new.licence_path = old.licence_path or not v_fresh then
      new.status := 'rejected';
    else
      new.status := 'approved';
    end if;
  elsif new.status <> 'approved' then
    new.status := old.status;
  end if;

  return new;
end $$;

drop trigger if exists driver_documents_guard_trg on public.driver_licences;
create trigger driver_documents_guard_trg
  before insert or update on public.driver_licences
  for each row execute function public.driver_documents_guard();

-- --------------------------------------------------------------- policies ----
drop policy if exists driver_licences_insert_own on public.driver_licences;
create policy driver_licences_insert_own on public.driver_licences
  for insert to authenticated
  with check (
    driver_id = auth.uid()
    and doc_type in ('licence', 'national_id', 'vehicle')
    and licence_path like auth.uid()::text || '/%'
  );

drop policy if exists driver_licences_update_own on public.driver_licences;
create policy driver_licences_update_own on public.driver_licences
  for update to authenticated
  using (driver_id = auth.uid())
  with check (
    driver_id = auth.uid()
    and doc_type in ('licence', 'national_id', 'vehicle')
    and licence_path like auth.uid()::text || '/%'
  );

-- Replacement is a new upload, never a delete and recreate, so the freshness
-- check cannot be skipped.
drop policy if exists driver_licences_delete_own on public.driver_licences;

-- A vehicle row is readable by its driver, and by a rider with a confirmed
-- booking on one of that driver's rides, which is what the app asks for to
-- find the photo. The ID and licence rows keep the owner-only policy.
drop policy if exists driver_licences_select_vehicle on public.driver_licences;
create policy driver_licences_select_vehicle on public.driver_licences
  for select to authenticated
  using (
    doc_type = 'vehicle'
    and (
      driver_id = auth.uid()
      or exists (
        select 1
          from public.bookings b
          join public.rides r on r.id = b.ride_id
         where r.driver_id = driver_licences.driver_id
           and b.rider_id = auth.uid()
           and b.status in ('confirmed', 'completed')
      )
    )
  );

-- ------------------------------------------- badge: documents uploaded ------
-- The public badge means "national ID and licence uploaded", not "identity
-- verified". Recomputed from the real files so it cannot drift. The car photo
-- does not affect it.
create or replace function public.sync_driver_verified()
returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_driver uuid := coalesce(new.driver_id, old.driver_id);
begin
  perform set_config('seatswap.server', 'on', true);
  update public.profiles p
     set verified = (
       public.driver_document_present(v_driver, 'licence')
       and public.driver_document_present(v_driver, 'national_id'))
   where p.id = v_driver;
  perform set_config('seatswap.server', 'off', true);
  return null;
end $$;

drop trigger if exists driver_documents_verified on public.driver_licences;
create trigger driver_documents_verified
  after insert or update or delete on public.driver_licences
  for each row execute function public.sync_driver_verified();

-- A removed file must not leave a verified-looking profile behind: the same
-- recomputation runs when an object is deleted from either bucket.
create or replace function public.sync_verified_for_owner()
returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_owner uuid;
begin
  begin
    v_owner := (storage.foldername(coalesce(old.name, new.name)))[1]::uuid;
  exception when others then
    return null;
  end;

  perform set_config('seatswap.server', 'on', true);
  update public.profiles p
     set verified = (
       public.driver_document_present(v_owner, 'licence')
       and public.driver_document_present(v_owner, 'national_id'))
   where p.id = v_owner;
  perform set_config('seatswap.server', 'off', true);
  return null;
end $$;

drop trigger if exists storage_documents_verified on storage.objects;
create trigger storage_documents_verified
  after delete or update on storage.objects
  for each row
  when (old.bucket_id in ('identity', 'vehicle'))
  execute function public.sync_verified_for_owner();

-- ------------------------------------------------------- admin override -----
create or replace function public.admin_set_document_status(
  p_driver_id uuid, p_doc_type text, p_status text)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not_admin'; end if;
  if p_status not in ('pending', 'approved', 'rejected') then raise exception 'bad_status'; end if;
  if p_doc_type not in ('licence', 'national_id', 'vehicle') then raise exception 'bad_doc_type'; end if;

  perform set_config('seatswap.server', 'on', true);

  update public.driver_licences
     set status = p_status, reviewed_at = now(), reviewed_by = auth.uid()
   where driver_id = p_driver_id and doc_type = p_doc_type;
  if not found then raise exception 'no_document'; end if;

  perform set_config('seatswap.server', 'off', true);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.admin_set_document_status(uuid, text, text) from public, anon;
grant execute on function public.admin_set_document_status(uuid, text, text) to authenticated;

-- The old two-argument shim is gone. Nothing that still works depends on it:
-- the build she has cannot write documents after this migration anyway.
drop function if exists public.admin_set_licence_status(uuid, text);

-- ------------------------------------------------------- my own profile -----
-- Exactly one row per user, with the documents read as scalar subqueries rather
-- than joined row by row. Every existing column keeps its name and order; the
-- new document columns are appended.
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
           where d.driver_id = p.id and d.doc_type = 'vehicle') as vehicle_uploaded_at
  from public.profiles p
  where p.id = auth.uid();

-- -------------------------------------------------------- publishing gate ----
-- Publishing needs all three documents on file, judged by the files themselves.
-- The policy asks the caller-scoped helper, so it reveals nothing about anyone
-- else.
drop policy if exists rides_insert_own on public.rides;
create policy rides_insert_own on public.rides
  for insert to authenticated
  with check (
    driver_id = auth.uid()
    and exists (
      select 1 from public.profiles p
       where p.id = auth.uid() and p.role = 'driver'
    )
    and public.my_documents_complete()
  );
