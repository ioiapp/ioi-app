-- The app reads "no age group" as an iPhone whose age range disagrees with the birth date, and says so.
-- A ban also gives a band of its own, so it now fails the call instead, and the app keeps its last answer.
create or replace function public.my_band() returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from auth.users where id = auth.uid() and banned_until > now()) then
    raise exception 'banned';
  end if;
  return nullif(private.band_of(auth.uid()), auth.uid()::text);
end $$;

-- A friend who was just banned can still be on the blocker's screen, and was then filed as "Someone".
create or replace function private.name_block() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.name := (
    select p.name from public.profiles p
    where p.id = new.blocked
      and (p.id in (select private.readable_ids())
        or exists (select 1 from public.friendships f
          where f.user_low = least(p.id, new.blocker) and f.user_high = greatest(p.id, new.blocker))
        or (private.band_of(p.id) = private.band_of(new.blocker)
          and exists (select 1 from public.friend_requests r
            where r.from_user = p.id and r.to_user = new.blocker))));
  return new;
end $$;
