-- Minimal emulation for an empty, disposable PostgreSQL test database only.
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create table auth.users(id uuid primary key, email text, raw_user_meta_data jsonb);
create function auth.uid() returns uuid language sql stable as
$$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated, anon;
create schema storage;
create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text, created_at timestamptz default now(), updated_at timestamptz default now(), metadata jsonb);
create function storage.foldername(text) returns text[] language sql immutable as
$$ select string_to_array($1, '/') $$;
create publication supabase_realtime;
