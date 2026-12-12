-- 0007_chat_reads.sql
-- Read receipts for the booking thread: one tick when the message is stored,
-- two ticks when the other party in that thread has read it.
--
-- The reader marks the thread; a sender can never mark his own messages read,
-- because the RPC only touches rows whose sender is somebody else.
--
-- Idempotent: safe to run again.

alter table public.ride_messages
  add column if not exists read_at timestamptz;

-- authenticated holds whole-table INSERT on ride_messages, so a sender could
-- otherwise set read_at at insert and fake the second tick. A before-insert
-- trigger pins it to null: only mark_thread_read (as the definer) sets it.
create or replace function public.ride_messages_guard_read_at()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.read_at := null;
  return new;
end $$;

drop trigger if exists ride_messages_read_at on public.ride_messages;
create trigger ride_messages_read_at
  before insert on public.ride_messages
  for each row execute function public.ride_messages_guard_read_at();

create or replace function public.mark_thread_read(p_booking_id uuid)
returns int
language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := auth.uid();
  v_count int := 0;
begin
  if v_me is null then raise exception 'not_authenticated'; end if;

  if not exists (
    select 1
      from public.bookings b
      join public.rides r on r.id = b.ride_id
     where b.id = p_booking_id
       and (b.rider_id = v_me or r.driver_id = v_me)
  ) then
    raise exception 'not_your_thread';
  end if;

  update public.ride_messages
     set read_at = now()
   where booking_id = p_booking_id
     and sender_id <> v_me
     and read_at is null;
  get diagnostics v_count = row_count;

  return v_count;
end $$;

revoke all on function public.mark_thread_read(uuid) from public, anon;
grant execute on function public.mark_thread_read(uuid) to authenticated;
