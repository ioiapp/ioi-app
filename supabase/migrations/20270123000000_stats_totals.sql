-- The app asks for all-time totals each time it opens, and every answer also listed every day of every
-- friend, twice. The app never read the lists. With 500 friends and five years they are about 10 MB
-- and a sort of every entry. The totals, and who may see them, are unchanged.
drop function public.stats(integer, integer);
create function public.stats(from_day integer, to_day integer)
returns table (user_id uuid, name text, iois integer, approaches integer)
language sql stable security definer set search_path = '' as $$
  select p.id, p.name,
    count(i.id)::integer,
    (count(i.id) filter (where i.approached))::integer
  from public.profiles p
  left join public.iois i on i.owner = p.id and i.day between stats.from_day and stats.to_day
  where p.id = any (array(select private.readable_ids()))
    and p.id not in (select private.reported_users())
  group by p.id
$$;
revoke execute on function public.stats(integer, integer) from public, anon, authenticated, service_role;
grant execute on function public.stats(integer, integer) to authenticated;
