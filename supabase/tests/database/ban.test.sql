-- A ban cuts the account off at once, while its token still works.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select * from no_plan();

insert into auth.users (id, email)
select ('00000000-0000-0000-0000-0000000000a' || x)::uuid, 'ban' || x || '@example.test'
from unnest(array['7','8','9']) x;

create function pg_temp.u(x text) returns uuid language sql immutable as
  $$ select ('00000000-0000-0000-0000-0000000000a' || x)::uuid $$;
create function pg_temp.login(x text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.u(x), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

-- 7 and 8 are adult friends who both posted; 9 is an adult with a code out
insert into public.profiles (id, name) values
  (pg_temp.u('7'), 'Ana'), (pg_temp.u('8'), 'Ben'), (pg_temp.u('9'), 'Cam');
insert into private.birthdates (user_id, birth_date) values
  (pg_temp.u('7'), '2000-01-01'), (pg_temp.u('8'), '2000-01-01'), (pg_temp.u('9'), '2000-01-01');
insert into public.friendships (user_low, user_high, band) values (pg_temp.u('7'), pg_temp.u('8'), '18+');
insert into public.iois (id, owner, occurred_at, logged_at, utc_offset, posted) values
  ('60000000-0000-0000-0000-000000000007', pg_temp.u('7'), 8640000, 8640000, 0, true),
  ('60000000-0000-0000-0000-000000000008', pg_temp.u('8'), 8640000, 8640000, 0, true);
create temp table codes (code text);
create temp table banned_codes (code text);
grant all on codes, banned_codes to authenticated;
select pg_temp.login('9'); insert into codes values (create_invite());
select pg_temp.login('7'); insert into banned_codes values (create_invite());

reset role;
insert into public.friend_requests (from_user, to_user) values
  (pg_temp.u('7'), pg_temp.u('9')), (pg_temp.u('9'), pg_temp.u('7'));
insert into public.card_ticks (user_low, user_high, week, from_user, card)
  select pg_temp.u('7'), pg_temp.u('8'), 95, pg_temp.u(x), 3 from unnest(array['7','8']) x;
insert into public.reactions (owner, day, from_user, kind)
  select owner, day, pg_temp.u('8'), 'fire' from public.iois where owner = pg_temp.u('7');
insert into private.deleted_iois (owner, id, day)
  select pg_temp.u(x), ('60000000-0000-0000-0001-00000000000' || x)::uuid, 99 from unnest(array['7','8']) x;
update auth.users set banned_until = now() + interval '100 years' where id = pg_temp.u('7');

select pg_temp.login('7');
select is((select count(*)::int from profiles), 1, 'banned: only their own profile');
select is((select count(*)::int from iois where owner = pg_temp.u('8')), 0, 'banned: no friend''s entries');
select throws_ok($$ insert into reactions (owner, day, kind) select pg_temp.u('8'), day, 'fire' from iois limit 1 $$,
  '42501', null, 'banned: no reaction');
select ok(not redeem_invite((select code from codes)), 'banned: no new connections');
select throws_ok('select my_band()', 'P0001', 'banned', 'banned: not taken for an age that does not match');
select is((select count(*)::int from stats(0, 100000)), 1, 'banned: only their own counts');
select is_empty('select * from friendships', 'banned: no friendships');
select is_empty('select * from card_ticks', 'banned: no ticks');
select is_empty('select * from reactions', 'banned: no reactions, not even on their own day');
select is_empty('select * from requests()', 'banned: no requests');
select results_eq('select my_deleted_entries(0)', $$ values ('60000000-0000-0000-0001-000000000007'::uuid) $$,
  'banned: only their own deleted entries');
select pg_temp.login('9');
select is_empty('select * from requests()', 'a request from the banned one is gone');
select throws_ok('select * from friend_requests', '42501', null, 'and their id cannot be read from the table');
select ok(not redeem_invite((select code from banned_codes)), 'and their code is dead');
select ok(not answer_request(pg_temp.u('7'), true), 'and they cannot be accepted');
select pg_temp.login('8');
select is((select count(*)::int from profiles), 1, 'friend: the banned one is gone');
select is((select count(*)::int from iois where owner = pg_temp.u('7')), 0, 'friend: and their entries');
select is((select count(*)::int from stats(0, 100000)), 1, 'friend: and their counts');
select is_empty('select * from card_ticks', 'friend: and their ticks');
select is_empty('select * from reactions', 'friend: and what was left on their days');
select is_empty('select * from friendships', 'friend: and the friendship');

-- "Remove friend" from a list that still shows them. The API sets the method; api.test.mjs sends the request.
select set_config('request.method', 'DELETE', true);
select is((select count(*)::int from friendships), 1, 'friend: a removal reaches the hidden friendship');
select pg_temp.login('9');
select is_empty('select * from friendships', 'and nobody else''s does');
select set_config('request.method', 'GET', true);
select pg_temp.login('8');

-- their list may still show the banned one
insert into blocks (blocked) values (pg_temp.u('7'));
select is((select name from blocked_profiles()), 'Ana', 'friend: a block still keeps the name');
delete from blocks where blocked = pg_temp.u('7');
reset role;
insert into public.friendships (user_low, user_high, band) values (pg_temp.u('7'), pg_temp.u('8'), '18+');

reset role;
update auth.users set banned_until = null where id = pg_temp.u('7');
select pg_temp.login('8');
select is((select count(*)::int from iois where owner = pg_temp.u('7')), 1, 'lifting the ban restores the friendship');

select * from finish();
rollback;
