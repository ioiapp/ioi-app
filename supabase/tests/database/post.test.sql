-- One tap on Post works once: sent again after an Unpost, it changes nothing.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select * from no_plan();

insert into auth.users (id, email)
select ('00000000-0000-0000-0000-0000000000c' || x)::uuid, 'c' || x || '@example.test'
from unnest(array['1','2']) x;
create function pg_temp.u(x text) returns uuid language sql immutable as
  $$ select ('00000000-0000-0000-0000-0000000000c' || x)::uuid $$;
create function pg_temp.login(x text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.u(x), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.e(n int) returns uuid language sql immutable as
  $$ select ('80000000-0000-0000-0000-00000000000' || n)::uuid $$;
create function pg_temp.op(n int) returns uuid language sql immutable as
  $$ select ('90000000-0000-0000-0000-00000000000' || n)::uuid $$;
-- what the app sends for an entry: nothing about posted, and asks for it back
create function pg_temp.save(n int) returns boolean language sql as $$
  insert into public.iois (id, owner, occurred_at, logged_at, utc_offset, approached)
  values (pg_temp.e(n), auth.uid(), 8640000, 8640000, 0, true)
  on conflict (id) do update set approached = excluded.approached returning posted
$$;
create function pg_temp.unpost(n int) returns void language sql as $$
  update public.iois set posted = false where owner = auth.uid() and id = pg_temp.e(n)
$$;

insert into public.profiles (id, name) values (pg_temp.u('1'), 'Ana'), (pg_temp.u('2'), 'Ben');
insert into private.birthdates (user_id, birth_date) values
  (pg_temp.u('1'), '2000-01-01'), (pg_temp.u('2'), '2000-01-01');
insert into public.friendships (user_low, user_high, band) values (pg_temp.u('1'), pg_temp.u('2'), '18+');

-- A lost answer --------------------------------------------------------------------
select pg_temp.login('1');
select is(pg_temp.save(1), false, 'a new entry is not posted');
select is(post_entry(pg_temp.e(1), pg_temp.op(1)), true, 'the first tap posts it');
select is(post_entry(pg_temp.e(1), pg_temp.op(1)), true, 'sent again, it is still posted');
select is(pg_temp.save(1), true, 'an edit leaves it posted and says so');
select pg_temp.login('2');
select is((select count(*)::int from iois), 1, 'the friend gets it');
select pg_temp.login('1');
select pg_temp.unpost(1);
select is(post_entry(pg_temp.e(1), pg_temp.op(1)), false, 'sent again after an Unpost, it stays private');
select is(pg_temp.save(1), false, 'and so it does after an edit');
select pg_temp.login('2');
select is((select count(*)::int from iois), 0, 'the friend does not get it back');

-- Two phones -----------------------------------------------------------------------
select pg_temp.login('1');
select is(post_entry(pg_temp.e(1), pg_temp.op(2)), true, 'a new tap posts it again');
select is(post_entry(pg_temp.e(1), pg_temp.op(1)), true, 'the old one reports what is there');
select pg_temp.unpost(1);
select is(post_entry(pg_temp.e(1), pg_temp.op(1)), false, 'the first phone''s tap is still spent');
select is(post_entry(pg_temp.e(1), pg_temp.op(2)), false, 'and the second''s');

-- Other people ---------------------------------------------------------------------
select pg_temp.login('2');
select throws_ok($$ select post_entry(pg_temp.e(1), pg_temp.op(3)) $$, 'PT422', 'no_entry', 'someone else''s entry');
select throws_ok($$ select post_entry(pg_temp.e(9), pg_temp.op(3)) $$, 'PT422', 'no_entry', 'looks like a missing one');
select throws_ok($$ select * from private.post_receipts $$, '42501', null, 'nobody can read the receipts');
reset role;
select is((select count(*)::int from private.post_receipts), 2, 'a refused call leaves none');
select is((select posted from iois where id = pg_temp.e(1)), false, 'and posts nothing');
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select throws_ok($$ select public.post_entry(gen_random_uuid(), gen_random_uuid()) $$, '42501', null, 'signed out');
reset role;

-- The limit ------------------------------------------------------------------------
select pg_temp.login('1');
do $$ begin perform public.post_entry(pg_temp.e(1), gen_random_uuid()) from generate_series(1, 18); end $$;
select is(post_entry(pg_temp.e(1), pg_temp.op(4)), true, 'past 20 taps it says what is there');
select pg_temp.unpost(1);
select is(post_entry(pg_temp.e(1), pg_temp.op(4)), false, 'and changes nothing');
reset role;
select is((select count(*)::int from private.post_receipts), 20, 'nor keeps more');

-- A ban and a disputed age still hide everything -----------------------------------
update auth.users set banned_until = now() + interval '1 day' where id = pg_temp.u('1');
select pg_temp.login('1');
select is(pg_temp.save(2), false, 'another entry');
select is(post_entry(pg_temp.e(2), pg_temp.op(1)), true, 'a tap counts for each entry by itself');
select pg_temp.login('2');
select is((select count(*)::int from iois), 0, 'banned: the friend gets nothing');
reset role;
update auth.users set banned_until = null where id = pg_temp.u('1');
update private.birthdates set age_disputed = true where user_id = pg_temp.u('1');
select pg_temp.login('2');
select is((select count(*)::int from iois), 0, 'disputed age: nothing either');
reset role;
update private.birthdates set age_disputed = false where user_id = pg_temp.u('1');
select pg_temp.login('2');
select is((select count(*)::int from iois), 1, 'only those two hid it');

-- Gone with the entry and the account ----------------------------------------------
select pg_temp.login('1');
delete from iois where id = pg_temp.e(1);
select throws_ok($$ select post_entry(pg_temp.e(1), pg_temp.op(5)) $$, 'PT422', 'no_entry', 'a deleted entry');
reset role;
select results_eq($$ select entry from private.post_receipts $$, array[pg_temp.e(2)], 'its receipts went with it');
delete from auth.users where id = pg_temp.u('1');
select is_empty($$ select * from private.post_receipts $$, 'the rest go with the account');

select * from finish();
rollback;
