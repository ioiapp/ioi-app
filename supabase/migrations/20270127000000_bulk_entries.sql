-- One request can hold any number of entries. Two costs grew with them and are now bounded.

-- Each day took a lock of its own, held until the request ended. All connections share one lock table, so
-- entries on thousands of days could fill it, and then everyone's requests failed. Now one lock per person.
create or replace function private.check_ioi() returns trigger
language plpgsql set search_path = '' as $$
declare
  latest bigint := extract(epoch from now())::bigint + 600; -- 10 min of clock skew, no past limit
  new_day integer := ((new.occurred_at + new.utc_offset - 14400) / 86400)::integer;
begin
  if tg_op = 'UPDATE' then
    if new.id <> old.id or new.owner <> old.owner then
      raise exception 'immutable_column' using errcode = 'PT422';
    end if;
    new.occurred_at := old.occurred_at;
    new.logged_at := old.logged_at;
    new.utc_offset := old.utc_offset;
    return new;
  end if;
  -- one request with new entries at a time per user, so parallel inserts cannot pass the cap
  perform pg_advisory_xact_lock(hashtextextended(new.owner::text, 1));
  perform 1 from public.iois where id = new.id and owner = new.owner for update;
  if found then
    return new; -- an upsert of my own row: continues as an update
  end if;
  if new.occurred_at > latest or new.logged_at > latest then
    raise exception 'future_time' using errcode = 'PT425';
  end if;
  if new.utc_offset not between -43200 and 50400 then
    raise exception 'bad_offset' using errcode = 'PT422';
  end if;
  if (select count(*) from public.iois where owner = new.owner and day = new_day) >= 10 then
    raise exception 'day_full' using errcode = 'PT422';
  end if;
  return new;
end $$;

-- The limit of 300 was read only after every row of the request had been written. Refusing them all
-- still grew the file on disk. It is now read before each row, so the 301st ends the request.
create or replace function private.count_new_entry() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  total integer;
begin
  -- A resend is not new. Someone else's name on it is refused by row level security, and must not
  -- be told here whether that person has reached the limit.
  if new.owner is distinct from auth.uid()
     or exists (select 1 from public.iois where id = new.id and owner = new.owner) then
    return new;
  end if;
  insert into private.new_entries as c (user_id) values (new.owner)
  on conflict (user_id) do update set
    n = case when c.since > now() - interval '24 hours' then c.n + 1 else 1 end,
    since = case when c.since > now() - interval '24 hours' then c.since else now() end
  returning n into total;
  if total > 300 then
    raise exception 'too_many_new_entries' using errcode = 'PT429';
  end if;
  return new;
end $$;

-- Triggers fire in name order: after check_ioi and refuse_deleted, whose refusals are final.
drop trigger count_new_entry on public.iois;
create trigger tally_new_entry before insert on public.iois
  for each row execute function private.count_new_entry();
