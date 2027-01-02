// Runs against the local stack only: things one database session cannot show
// (real HTTP upserts, concurrent requests, account deletion through the edge function).
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { test } from "node:test";

const { API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL } = process.env;
assert(API_URL && ANON_KEY && SERVICE_ROLE_KEY && DB_URL, "run `supabase status -o env` first");
assert(["127.0.0.1", "localhost"].includes(new URL(API_URL).hostname), "local stack only");
assert(["127.0.0.1", "localhost"].includes(new URL(DB_URL).hostname), "local database only");

const sql = (q) => execFileSync("psql", [DB_URL, "-tAc", q], { encoding: "utf8" }).trim();

async function call(path, { token = ANON_KEY, key = ANON_KEY, method = "POST", body, prefer } = {}) {
  const res = await fetch(API_URL + path, {
    method,
    headers: {
      apikey: key,
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
      ...(prefer && { Prefer: prefer }),
    },
    body: body && JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, data: text ? JSON.parse(text) : null };
}

const admin = (path, body) => call(`/auth/v1/admin/${path}`, { token: SERVICE_ROLE_KEY, key: SERVICE_ROLE_KEY, body });

// What reading the emailed code does, without the email.
async function emailSignIn(email) {
  const link = await admin("generate_link", { type: "magiclink", email });
  assert.equal(link.status, 200);
  const session = await call("/auth/v1/verify", { body: { type: "magiclink", token_hash: link.data.hashed_token } });
  assert.equal(session.status, 200);
  return { id: session.data.user.id, token: session.data.access_token };
}

async function newUser(name) {
  const email = `${randomUUID()}@example.test`;
  assert.equal((await admin("users", { email, email_confirm: true })).status, 200);
  const user = await emailSignIn(email);
  const born = `${new Date().getUTCFullYear() - 16}-01-01`;
  const profile = await rpc(user, "create_profile", { p_name: name, p_birth_date: born });
  assert.equal(profile.status, 204);
  return user;
}

const rpc = (user, fn, body = {}) => call(`/rest/v1/rpc/${fn}`, { token: user.token, body });
const entry = (over = {}) => {
  const at = Math.floor(Date.now() / 1000) - 60;
  return { id: randomUUID(), occurred_at: at, logged_at: at, utc_offset: 0, approached: false, posted: true, ...over };
};
const upsert = (user, row) =>
  call("/rest/v1/iois", { token: user.token, body: row, prefer: "resolution=merge-duplicates" });
// what the app sends for an entry: nothing about posted, and asks for it back
const save = (user, { posted, ...row }) =>
  call("/rest/v1/iois?on_conflict=id&select=posted",
    { token: user.token, body: row, prefer: "resolution=merge-duplicates,return=representation" });
const post = (user, id, operation) => rpc(user, "post_entry", { entry_id: id, operation_id: operation });
const unpost = (user, id, owner = user) =>
  call(`/rest/v1/iois?owner=eq.${owner.id}&id=eq.${id}`,
    { token: user.token, method: "PATCH", body: { posted: false }, prefer: "return=minimal" });
const count = async (user, path) => (await call(path, { token: user.token, method: "GET" })).data.length;
const invite = async (user) => (await rpc(user, "create_invite")).data;
const redeem = async (user, code) => (await rpc(user, "redeem_invite", { p_code: code })).data;
const accept = async (user, from) => (await rpc(user, "answer_request", { p_from: from.id, p_accept: true })).data;
const block = (user, other) => call("/rest/v1/blocks", { token: user.token, body: { blocked: other.id } });
const unblock = (user, other) =>
  call(`/rest/v1/blocks?blocked=eq.${other.id}`, { token: user.token, method: "DELETE" });
const friendships = (a, b) =>
  sql(`select count(*) from friendships where user_low in ('${a.id}','${b.id}') and user_high in ('${a.id}','${b.id}')`);

test("a password never signs anyone in", async () => {
  const email = `${randomUUID()}@example.test`;
  const password = randomUUID();
  // oversized profile data rides along: it must not be stored
  const data = { junk: "x".repeat(100_000) };
  const signUp = await call("/auth/v1/signup", { body: { email, password, data } });
  assert.equal(signUp.status, 200);
  assert.equal(signUp.data.access_token, undefined, "sign-up gives no session");
  const signIn = () => call("/auth/v1/token?grant_type=password", { body: { email, password } });
  assert.equal((await signIn()).status, 400);

  // the address's real owner signs in by code: the squatter's password must not work now
  const owner = await emailSignIn(email);
  const after = await signIn();
  assert.equal(after.status, 400);
  assert.equal(after.data.access_token, undefined);
  // nor can a signed-in user add one
  const put = await call("/auth/v1/user", { token: owner.token, method: "PUT", body: { password } });
  assert.equal(put.status, 200);
  assert.equal((await signIn()).status, 400);
  assert.equal(sql(`select encrypted_password from auth.users where id = '${owner.id}'`), "");

  assert.equal((await call("/auth/v1/user", { token: owner.token, method: "PUT", body: { data } })).status, 200);
  assert.equal(sql(`select octet_length(raw_user_meta_data::text) <= 2048 from auth.users where id = '${owner.id}'`), "t");
  assert.equal(sql(`select bool_and(octet_length(identity_data::text) <= 2048) from auth.identities where user_id = '${owner.id}'`), "t");
});

test("only the account named for App Review can use a password", async () => {
  const email = `${randomUUID()}@example.test`;
  const password = "4".repeat(24);
  assert.equal((await admin("users", { email, email_confirm: true })).status, 200);
  sql(`select private.set_review_login('${email}', '${password}')`);
  const signIn = () => call("/auth/v1/token?grant_type=password", { body: { email, password } });
  const ok = await signIn();
  assert.equal(ok.status, 200);
  assert(ok.data.access_token);
  sql("delete from private.review_account; update auth.users set encrypted_password = '' where encrypted_password <> ''");
  assert.equal((await signIn()).status, 400);
});

test("asking for a code without creating makes no account", async () => {
  const email = `${randomUUID()}@example.test`;
  const res = await call("/auth/v1/otp", { body: { email, create_user: false } });
  assert.equal(res.status, 422);
  assert.equal(res.data.error_code ?? res.data.code, "otp_disabled");
  assert.equal(sql(`select count(*) from auth.users where email = '${email}'`), "0");
});

test("a report keeps the name, and a day's reports are limited even in parallel", async () => {
  const [a, b] = [await newUser("Nia"), await newUser("Oz")];
  const report = () => call("/rest/v1/reports", { token: a.token, body: { target: b.id, reason: "spam" } });
  const results = await Promise.all(Array.from({ length: 60 }, report));
  assert.equal(results.filter((r) => r.status === 201).length, 50);
  assert(results.filter((r) => r.status !== 201).every((r) => r.data.message === "too_many_reports"));
  assert.equal(sql(`select count(*) from reports where target = '${b.id}' and target_name = 'Oz'`), "50");
});

test("upsert resends are safe and cannot take another user's row", async () => {
  const [a, b] = [await newUser("Ana"), await newUser("Ben")];
  const row = entry();
  assert.equal((await upsert(a, row)).status, 201);
  assert((await upsert(a, { ...row, approached: true })).status < 300);
  assert.equal((await upsert(b, { ...row, approached: false })).status, 403);
  assert.equal((await upsert(b, entry({ owner: a.id }))).status, 403);
  assert.equal(sql(`select count(*), bool_and(approached) from iois where owner = '${a.id}'`), "1|t");
});

test("ten per day holds under parallel inserts, and resends still work", async () => {
  const a = await newUser("Cam");
  const rows = Array.from({ length: 25 }, () => entry());
  const results = await Promise.all(rows.map((row) => upsert(a, row)));
  assert.equal(results.filter((r) => r.status === 201).length, 10);
  const refused = results.filter((r) => r.status !== 201);
  assert(refused.every((r) => r.status === 422 && r.data.code === "PT422" && r.data.message === "day_full"));
  assert.equal(sql(`select count(*) from iois where owner = '${a.id}'`), "10");

  const stored = rows.filter((_, i) => results[i].status === 201);
  const resent = await Promise.all(stored.map((row) => upsert(a, { ...row, approached: true })));
  assert(resent.every((r) => r.status < 300));
});

test("a resend racing a delete never writes new times", async () => {
  const a = await newUser("Nell");
  const later = Math.floor(Date.now() / 1000) + 86400;
  for (let round = 0; round < 20; round++) {
    const row = entry();
    assert.equal((await upsert(a, row)).status, 201);
    await Promise.all([
      call(`/rest/v1/iois?id=eq.${row.id}`, { token: a.token, method: "DELETE" }),
      upsert(a, { ...row, occurred_at: later, logged_at: later }),
    ]);
    assert.equal(sql(`select count(*) from iois where owner = '${a.id}' and occurred_at = ${later}`), "0", `round ${round}`);
  }
});

test("deleted entries are listed in order, page by page", async () => {
  const [a, b] = [await newUser("Vic"), await newUser("Wes")];
  const row = entry();
  assert.equal((await upsert(a, row)).status, 201);
  assert.equal((await call(`/rest/v1/iois?id=eq.${row.id}`, { token: a.token, method: "DELETE" })).status, 204);
  const list = async (user, query = "") =>
    (await call(`/rest/v1/rpc/my_deleted_entries${query}`, { token: user.token, body: { from_day: 0 } })).data;
  assert.deepEqual(await list(a), [row.id]);
  sql(`insert into private.deleted_iois (owner, id, day) select '${a.id}', gen_random_uuid(), 20000 from generate_series(1, 1500)`);

  const first = await list(a, "?offset=0&limit=1000");
  const second = await list(a, "?offset=1000&limit=1000");
  assert.deepEqual([first.length, second.length], [1000, 501]);
  const all = [...first, ...second];
  assert.equal(new Set(all).size, 1501, "none twice, none missing");
  assert.deepEqual(all, [...all].sort());
  assert(all.includes(row.id));
  assert.deepEqual(await list(b), []);
  const signedOut = await call("/rest/v1/rpc/my_deleted_entries", { body: { from_day: 0 } });
  assert.equal(signedOut.data.code, "42501");
});

test("one tap on Post works once, whatever is lost or sent twice", async () => {
  const [a, b] = [await newUser("Xan"), await newUser("Yas")];
  const row = entry({ owner: a.id });
  const posted = () => sql(`select posted from iois where id = '${row.id}'`);
  const first = await save(a, row);
  assert.deepEqual([first.status, first.data], [201, [{ posted: false }]]);

  const tap = randomUUID();
  const same = await Promise.all(Array.from({ length: 10 }, () => post(a, row.id, tap)));
  assert(same.every((r) => r.status === 200 && r.data === true));
  assert.equal(sql(`select count(*) from private.post_receipts where entry = '${row.id}'`), "1");
  const edited = await save(a, { ...row, approached: true });
  assert(edited.status < 300);
  assert.deepEqual(edited.data, [{ posted: true }], "an edit leaves it posted");

  // someone else: a missing entry and this one look the same, and nothing changes
  const [theirs, missing] = [await post(b, row.id, randomUUID()), await post(b, randomUUID(), randomUUID())];
  assert.equal(theirs.status, 422);
  assert.equal(theirs.data.code, "PT422");
  assert.deepEqual(theirs, missing);
  for (const owner of [a, b]) assert.equal((await unpost(b, row.id, owner)).status, 204);
  assert.equal((await save(b, { ...row, owner: b.id })).status, 403);
  assert.equal(posted(), "t");

  // the other phone takes it back, then the first one sends its tap again
  const back = await unpost(a, row.id);
  assert.deepEqual([back.status, back.data], [204, null]);
  assert.equal((await post(a, row.id, tap)).data, false);
  assert.deepEqual((await save(a, { ...row, approached: true })).data, [{ posted: false }]);
  assert.equal(sql(`select approached from iois where id = '${row.id}'`), "t", "only posted changed");

  // new taps work, and a repeat racing an Unpost never wins
  for (let round = 0; round < 8; round++) {
    const next = randomUUID();
    assert.equal((await post(a, row.id, next)).data, true);
    await Promise.all([unpost(a, row.id), post(a, row.id, next), post(a, row.id, tap)]);
    assert.equal(posted(), "f", `round ${round}`);
  }

  await call(`/rest/v1/iois?id=eq.${row.id}`, { token: a.token, method: "DELETE" });
  assert.deepEqual(await post(a, row.id, randomUUID()), missing, "deleted");
  assert.equal((await save(a, row)).data.code, "PT422");
  assert.equal((await unpost(a, row.id)).status, 204);
  assert.equal(sql(`select count(*) from private.post_receipts where entry = '${row.id}'`), "0");
});

test("an entry from a fast clock is refused as too early, then accepted", async () => {
  const a = await newUser("Quin");
  const at = Math.floor(Date.now() / 1000) + 660;
  const row = entry({ occurred_at: at, logged_at: at });
  const early = await upsert(a, row);
  assert.equal(early.status, 425);
  assert.equal(early.data.code, "PT425");
  await new Promise((done) => setTimeout(done, 62_000)); // until it is under 10 minutes ahead
  assert.equal((await upsert(a, row)).status, 201);
});

test("nobody signed in can rename a profile", async () => {
  const [a, b] = [await newUser("Rae"), await newUser("Sol")];
  for (const target of [a, b]) {
    const res = await call(`/rest/v1/profiles?id=eq.${target.id}`, { token: a.token, method: "PATCH", body: { name: "Else" } });
    assert.equal(res.status, 403);
    assert.equal(res.data.code, "42501");
  }
  assert.equal(sql(`select string_agg(name, ',' order by name) from profiles where id in ('${a.id}','${b.id}')`), "Rae,Sol");
});

test("twenty live codes at most, even asked for at once", async () => {
  const a = await newUser("Pia");
  const results = await Promise.all(Array.from({ length: 40 }, () => rpc(a, "create_invite")));
  assert.equal(results.filter((r) => r.status === 200).length, 20);
  assert.equal(sql(`select count(*) from invites where owner = '${a.id}'`), "20");
});

test("one code redeemed by two people at once makes one request", async () => {
  const [a, b, c] = [await newUser("Dru"), await newUser("Eli"), await newUser("Flo")];
  const code = await invite(a);
  const results = await Promise.all([redeem(b, code), redeem(c, code)]);
  assert.deepEqual(results.sort(), [false, true]);
});

test("the redeem limit survives between requests", async () => {
  const [a, b] = [await newUser("Gio"), await newUser("Hal")];
  const code = await invite(a);
  const guesses = await Promise.all(Array.from({ length: 20 }, (_, i) => redeem(b, `WRONG${i}`)));
  assert(guesses.every((ok) => ok === false));
  assert.equal(sql(`select count(*) from private.redeem_failures where user_id = '${b.id}'`), "10");
  assert.equal(await redeem(b, code), false);
});

test("a block racing an accept never leaves a friendship, and unblock restores none", async () => {
  const [a, b] = [await newUser("Ivy"), await newUser("Jo")];
  for (let round = 0; round < 8; round++) {
    assert.equal(await redeem(b, await invite(a)), true);
    const steps = [() => accept(a, b), () => block(b, a)];
    if (round % 2) steps.reverse();
    await Promise.all(steps.map((step) => step()));
    assert.equal(friendships(a, b), "0", `round ${round}`);
    await unblock(b, a);
    assert.equal(friendships(a, b), "0", `round ${round} after unblock`);
  }
});

test("removing a friend who was just banned really removes them", async () => {
  const [a, b] = [await newUser("Tia"), await newUser("Uma")];
  assert.equal(await redeem(b, await invite(a)), true);
  assert.equal(await accept(a, b), true);
  sql(`update auth.users set banned_until = now() + interval '1 day' where id = '${b.id}'`);
  assert.equal(await count(a, "/rest/v1/friendships"), 0, "hidden");
  const [low, high] = [a.id, b.id].sort();
  const path = `/rest/v1/friendships?user_low=eq.${low}&user_high=eq.${high}`;
  assert.equal((await call(path, { token: a.token, method: "DELETE" })).status, 204);
  assert.equal(friendships(a, b), "0");
});

// Our tables with this text anywhere in a row. Left out: the two about nobody, and the one naming
// the App Review account, which review_login.test.sql covers.
const tables = () =>
  sql(`select schemaname || '.' || tablename from pg_tables where schemaname in ('public', 'private')
       and tablename not in ('blocked_words', 'report_alert', 'review_account') order by 1`).split("\n");
const holding = (text) =>
  tables().filter((table) => sql(`select exists (select 1 from ${table} x where x::text like '%${text}%')`) === "t");

test("account deletion removes everything, keeps reports, and can be retried", async () => {
  const [a, b, c, d] = [await newUser("Kit"), await newUser("Lou"), await newUser("Moe"), await newUser("Ned")];
  const email = sql(`select email from auth.users where id = '${a.id}'`);
  assert.equal(await redeem(b, await invite(a)), true);
  assert.equal(await accept(a, b), true);
  const kept = entry();
  assert.equal((await upsert(a, kept)).status, 201);
  assert.equal((await upsert(b, entry())).status, 201);
  assert.equal((await post(a, kept.id, randomUUID())).data, true);
  assert.equal(await count(b, `/rest/v1/iois?owner=eq.${a.id}`), 1);
  const gone = entry();
  assert.equal((await upsert(a, gone)).status, 201);
  await call(`/rest/v1/iois?id=eq.${gone.id}`, { token: a.token, method: "DELETE" });
  assert.equal((await upsert(a, gone)).data.code, "PT422", "a deleted entry stays deleted");
  // both ways: reactions, ticks, blocks, a request and the code it used
  const day = sql(`select day from iois where owner = '${a.id}'`);
  const week = Math.floor((Math.floor((Date.now() / 1000 - 14400) / 86400) + 3) / 7) * 7 - 3;
  const [low, high] = [a.id, b.id].sort();
  for (const [user, other] of [[a, b], [b, a]]) {
    const reaction = { owner: other.id, day: Number(day), kind: "fire" };
    assert.equal((await call("/rest/v1/reactions", { token: user.token, body: reaction })).status, 201);
    const tick = { user_low: low, user_high: high, week, card: 3 };
    assert.equal((await call("/rest/v1/card_ticks", { token: user.token, body: tick })).status, 201);
  }
  assert.equal((await block(a, c)).status, 201);
  assert.equal((await block(c, a)).status, 201);
  assert.equal(await redeem(a, await invite(d)), true);
  assert.equal(await redeem(d, await invite(a)), true);
  assert.equal(await redeem(a, "WRONG"), false);
  await invite(a);
  assert.equal((await call("/rest/v1/reports", { token: a.token, body: { target: c.id, reason: "spam" } })).status, 201);
  assert.equal((await call("/rest/v1/reports", { token: b.token, body: { target: a.id, reason: "spam" } })).status, 201);
  // Or the check after deletion proves nothing. A new table fails here until this test fills it.
  // A receipt names only the entry.
  assert.deepEqual(holding(a.id), tables().filter((table) => table !== "private.post_receipts"));
  assert.deepEqual(holding(kept.id), ["private.post_receipts", "public.iois"]);

  assert.equal((await call("/functions/v1/delete-account")).status, 401, "the public key is not a user");
  assert.equal((await call("/functions/v1/delete-account", { token: a.token })).status, 204);

  // the privacy policy keeps safety reports, with the name and address of who they are about
  assert.deepEqual(holding(a.id), ["public.reports"]);
  assert.deepEqual(holding(email), ["public.reports"]);
  assert.deepEqual(holding(kept.id), []);
  assert.equal(sql(`select count(*) from reports where reporter = '${a.id}' and (reports::text like '%Kit%' or reports::text like '%${email}%')`),
    "0", "one they sent has only their id");
  for (const [table, column] of [["users", "id"], ["identities", "user_id"], ["sessions", "user_id"]]) {
    assert.equal(sql(`select count(*) from auth.${table} where ${column} = '${a.id}'`), "0", `auth.${table}`);
  }
  assert.equal(sql(`select count(*) from reports where target = '${a.id}'`), "1");
  assert.equal(sql(`select count(*) from profiles where id = '${b.id}'`), "1", "the friend is untouched");
  assert.equal(sql(`select count(*) from iois where owner = '${b.id}'`), "1", "and their entry");

  // the old token is still signed and unexpired: it must be useless
  assert.equal(await count(a, "/rest/v1/profiles"), 0);
  assert((await upsert(a, entry())).status >= 400);
  assert((await rpc(a, "create_profile", { p_name: "Kit", p_birth_date: "2000-01-01" })).status >= 400);
  assert.equal((await call("/functions/v1/delete-account", { token: a.token })).status, 204, "retry");
});

test("deletion resumes after stopping halfway", async () => {
  const a = await newUser("Max");
  sql(`delete from profiles where id = '${a.id}'`); // the profile step ran, the account step did not
  assert.equal((await call("/functions/v1/delete-account", { token: a.token })).status, 204);
  assert.equal(sql(`select count(*) from auth.users where id = '${a.id}'`), "0");
});
