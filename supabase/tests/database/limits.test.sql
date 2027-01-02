-- How much one account can store.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select * from no_plan();

insert into auth.users (id, email)
select ('00000000-0000-0000-0000-0000000000a' || x)::uuid, 'a' || x || '@example.test'
from unnest(array['1','2']) x;
create function pg_temp.u(x text) returns uuid language sql immutable as
  $$ select ('00000000-0000-0000-0000-0000000000a' || x)::uuid $$;
-- Only the owner can rename, from the SQL editor.
create function pg_temp.rename(x text, new_name text) returns void language sql security definer as
  $$ update public.profiles set name = new_name where id = pg_temp.u(x) $$;
create function pg_temp.login(x text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.u(x), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
-- entries `first` to `last`, ten to a day, all long ago
create function pg_temp.log(first int, last int) returns void language sql as $$
  insert into public.iois (id, occurred_at, logged_at, utc_offset)
  select ('40000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, t, t, 0
  from generate_series(first, last) n,
    lateral (select (19000 + (n - 1) / 10) * 86400::bigint + 50000 + n % 10 as t) v
$$;

select pg_temp.login('1');
select create_profile('Ana', '2000-01-01');

-- New entries a day ----------------------------------------------------------------
select lives_ok($$ select pg_temp.log(1, 300) $$, '300 new entries');
select throws_ok($$ select pg_temp.log(301, 301) $$, 'PT429', 'too_many_new_entries', 'not a 301st');
select lives_ok($$ insert into iois (id, occurred_at, logged_at, utc_offset)
  select id, occurred_at, logged_at, utc_offset from iois where id = '40000000-0000-0000-0000-000000000001'
  on conflict (id) do update set approached = true $$, 'a resend is not counted');
delete from iois where id = '40000000-0000-0000-0000-000000000002';
select throws_ok($$ select pg_temp.log(301, 301) $$, 'PT429', 'too_many_new_entries', 'deleting gives nothing back');
reset role;
update private.new_entries set since = now() - interval '25 hours';
select pg_temp.login('1');
select lives_ok($$ select pg_temp.log(301, 301) $$, 'allowed again a day later');

-- One large request -----------------------------------------------------------------
reset role;
select is((select count(*)::int from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()), 1,
  'entries on 31 days hold one lock, not one each');
create sequence public.tried; -- counts rows even when the insert is undone
grant usage on sequence public.tried to authenticated;
select pg_temp.login('1');
select throws_ok($$ insert into iois (id, occurred_at, logged_at, utc_offset)
  select gen_random_uuid(), n * 86400::bigint, n * 86400::bigint, 0
  from generate_series(1, 5000) n where nextval('public.tried') > 0 $$,
  'PT429', 'too_many_new_entries', '5,000 entries in one request are refused');
reset role;
select cmp_ok((select last_value from public.tried), '<=', 300::bigint, 'and it stops at the limit, not after the last');
select is((select n from private.new_entries where user_id = pg_temp.u('1')), 1, 'nothing of it was counted');
-- a person at the limit, and someone else using their name
update private.new_entries set n = 300 where user_id = pg_temp.u('1');
select pg_temp.login('2');
select create_profile('Ben', '2000-01-01');
select throws_ok(format($$ insert into iois (id, owner, occurred_at, logged_at, utc_offset)
  values (gen_random_uuid(), %L, 86400, 86400, 0) $$, pg_temp.u('1')),
  '42501', null, 'a stranger is not told that someone reached the limit');

-- Names ------------------------------------------------------------------------------
select throws_ok($$ select pg_temp.rename('1', 'Ana' || repeat(' ', 100000)) $$,
  '23514', null, 'spaces cannot pad a name');
select throws_ok($$ select pg_temp.rename('1', repeat('fuck ', 100000)) $$,
  '23514', null, 'a long name is refused before the word list reads it');

-- What the auth API stores -------------------------------------------------------------
reset role;
update auth.users set raw_user_meta_data = jsonb_build_object('x', repeat('x', 100000)) where id = pg_temp.u('2');
select is((select raw_user_meta_data from auth.users where id = pg_temp.u('2')), '{}'::jsonb, 'large user data is dropped');
update auth.users set raw_user_meta_data = '{"email_verified": true}' where id = pg_temp.u('2');
select is((select raw_user_meta_data from auth.users where id = pg_temp.u('2')),
  '{"email_verified": true}'::jsonb, 'small user data is kept');
insert into auth.identities (provider_id, user_id, provider, identity_data)
values ('a2', pg_temp.u('2'), 'email', jsonb_build_object('sub', 'a2', 'email', 'a2@example.test', 'x', repeat('x', 100000)));
select is((select identity_data from auth.identities where user_id = pg_temp.u('2')),
  '{"sub": "a2", "email": "a2@example.test"}'::jsonb, 'large identity data keeps only what sign-in needs');

select * from finish();
rollback;
