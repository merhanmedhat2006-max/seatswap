-- Run only against the isolated test database after bootstrap.sql and schema.sql.
begin;
insert into auth.users(id, email, raw_user_meta_data) values
('00000000-0000-4000-8000-000000000001','driver@example.test','{"role":"driver"}'),
('00000000-0000-4000-8000-000000000002','one@example.test','{}'),
('00000000-0000-4000-8000-000000000003','two@example.test','{}');
insert into public.rides(id,driver_id,from_label,to_label,depart_at,price,seats_total)
values ('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001',
        'A','B',now()+interval '2 hours',10,2);

update public.rides set route_line = '[[30,31],[30,32]]'::jsonb;
do $$
begin
  assert (select count(*) from pg_publication_tables
    where pubname='supabase_realtime' and schemaname='public'
    and tablename in ('rides','ride_messages','ride_locations')) = 3, 'realtime tables';
end $$;

set local role authenticated;
do $$
declare
  ride uuid := '00000000-0000-4000-8000-000000000004';
  first_rider text := '00000000-0000-4000-8000-000000000002';
  second_rider text := '00000000-0000-4000-8000-000000000003';
  response jsonb;
  reservation uuid;
begin
  perform set_config('request.jwt.claim.sub', first_rider, true);
  response := public.quote_seats(ride,30.01,31.5,2);
  assert (response->>'total')::numeric = 26.10, 'off-route group total';
  response := public.quote_seats(ride,null,null,2);
  assert (response->>'total')::numeric = 20, 'wrong group quote';
  begin
    perform public.book_seats(ride,2,null,null,null,18);
    raise exception 'changed fare accepted';
  exception when raise_exception then
    if sqlerrm <> 'fare_changed' then raise; end if;
  end;
  response := public.book_seats(ride,2,null,null,null,20);
  assert response->>'status' = 'confirmed' and response->'seat_numbers' = '[1,2]'::jsonb, 'group seats';
  assert (response->>'amount')::numeric = 20, 'wrong charged amount';
  response := public.create_ride_share(ride,true);
  assert public.my_ride_share(ride)->>'share_id'=response->>'share_id', 'share lookup';
  assert public.revoke_ride_share((response->>'share_id')::uuid), 'share revocation';
  assert public.my_ride_share(ride) is null, 'link still active';
  assert public.book_seats(ride,2,null,null,null,20)->>'already' = 'true', 'duplicate booking';
  select id into strict reservation from public.bookings where ride_id=ride;
  perform set_config('request.jwt.claim.sub', second_rider, true);
  response := public.book_seats(ride,1,null,null,null,10);
  assert response->>'status'='waitlisted', 'full ride should queue';
  perform set_config('request.jwt.claim.sub', first_rider, true);
  response := public.cancel_booking(reservation);
  assert response->>'promoted'='true', 'expected queue promotion';
  perform set_config('request.jwt.claim.sub', second_rider, true);
  assert (select status='confirmed' and seat_count=1 from public.bookings where ride_id=ride), 'queue seat';
  assert (select seats_taken=1 from public.rides where id=ride), 'capacity mismatch';
end $$;
rollback;
