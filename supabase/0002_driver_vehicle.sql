-- =============================================================================
--  SeatSwap migration 0002 - driver vehicle details
--
--  Run this in the Supabase SQL editor on the existing project. It is
--  idempotent: it only adds columns that are missing, re-grants the same
--  privileges, and replaces the my_profile view with the same columns plus two
--  at the end. Existing rows and her account's data are untouched (both columns
--  are nullable, so nothing needs backfilling).
--
--  What it adds
--    profiles.plate         - the driver's vehicle plate number
--    profiles.vehicle_type  - microbus | bus | minibus | van
--  Riders need to see both on a ride card, so they are added to the column
--  grants for authenticated. The driver maintains his own values; RLS
--  (profiles_update_own) still limits every update to his own row.
-- =============================================================================

alter table public.profiles add column if not exists plate text;
alter table public.profiles add column if not exists vehicle_type text;

grant select (plate, vehicle_type) on public.profiles to authenticated;
grant update (plate, vehicle_type) on public.profiles to authenticated;

-- Same view as before, with the two new columns appended.
create or replace view public.my_profile as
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

grant select on public.my_profile to authenticated;
revoke all on public.my_profile from anon;
