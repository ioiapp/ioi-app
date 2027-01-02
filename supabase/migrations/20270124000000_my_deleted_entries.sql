-- The ids of my own entries deleted on any of my phones, so the others can drop their copies.
-- In id order and read in pages: the API returns at most 1,000 rows at a time.
create function public.my_deleted_entries(from_day integer) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select d.id from private.deleted_iois d
  where d.owner = auth.uid() and d.day >= my_deleted_entries.from_day
  order by d.id
$$;
revoke execute on function public.my_deleted_entries(integer) from public, anon, authenticated, service_role;
grant execute on function public.my_deleted_entries(integer) to authenticated;
