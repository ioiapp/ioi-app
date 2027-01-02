-- A Post whose answer was lost is sent again. If another phone took the day back in between, the
-- repeat showed it to friends again. Each tap on Post now has a random id, and works once per entry.
-- Kept as long as the entry: a phone can be offline for months.
create table private.post_receipts (
  entry uuid not null references public.iois on delete cascade,
  operation uuid not null,
  primary key (entry, operation)
);
alter table private.post_receipts enable row level security;
revoke all on private.post_receipts from public, anon, authenticated, service_role;

-- Returns whether the entry is posted now. Someone else's entry and a missing one answer the same.
create function public.post_entry(entry_id uuid, operation_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  shown boolean;
begin
  -- the row lock makes calls for one entry, and an Unpost or a delete, wait for each other
  select i.posted into shown from public.iois i
    where i.id = entry_id and i.owner = auth.uid() for update;
  if not found then
    raise exception 'no_entry' using errcode = 'PT422';
  end if;
  -- shortcut: 20 taps per entry, so nobody can fill the disk; after that it stays as it is
  if exists (select 1 from private.post_receipts r where r.entry = entry_id and r.operation = operation_id)
     or (select count(*) from private.post_receipts r where r.entry = entry_id) >= 20 then
    return shown;
  end if;
  insert into private.post_receipts (entry, operation) values (entry_id, operation_id);
  update public.iois i set posted = true where i.id = entry_id;
  return true;
end $$;
revoke execute on function public.post_entry(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public.post_entry(uuid, uuid) to authenticated;
