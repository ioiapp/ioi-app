# Server

Out of the box the app runs on demo data. This page takes you from no accounts at all to a real
sign-up with a real email. **Do the steps in order**, because some only unlock after earlier ones.

What's in here: database rules in `migrations/`, one function (`functions/delete-account`) and
the sign-in email (`templates/code.html`). Users have no passwords: they sign in with a 6-digit
code sent by email (the one exception is the [App Review account](#app-review-account)).

Steps 1 to 7 work on any Mac. Step 8 needs Xcode ([device guide, sections 0 and 1](../docs/device-testing.md)).
Checked against Supabase's and Resend's docs on 3 January 2027. Nobody has run it on a real
hosted project yet, so if a screen differs, fix this page.

## Before you start

**What it costs.** Supabase and Resend (which sends the emails) both have free plans. The one
thing you pay for is a **domain name** (roughly 10 to 20 dollars a year) so that codes can reach
other people. If you own one already, use it. [Resend is for people 18 and over](https://resend.com/legal/terms-of-service):
if you are under 18, a parent creates that account.

**The free limits:**

| | Free plan |
|---|---|
| [Supabase](https://supabase.com/pricing) | 2 active projects, 500 MB database, 50,000 monthly users, 5 GB traffic, **no automatic backups** |
| [Pausing](https://supabase.com/docs/guides/platform/free-project-pausing) | A project with very little use for 7 days is paused. You get a warning email first. Open the project and press **Resume project** (you have a year) |
| Built-in Supabase email | **Useless for this app**: 2 an hour, only to your own team, and on new free projects you [can't edit the template](https://supabase.com/docs/guides/auth/auth-email-templates), so it can't send a code |
| [Resend](https://resend.com/pricing) | 100 emails a day, 3,000 a month |
| Supabase, with your own sender | 30 emails an hour until you raise it (step 6), one code per address per minute |

While a project is paused, the app can't sign anyone in or sync.

**Secrets.** Only two values ever go into the app: the **project URL** and the **publishable key**
(`sb_publishable_...`). Both are public by design.

Never put any of these in the app, this repository, an issue, a chat or a screenshot:

- a **secret** key (`sb_secret_...`) or the old `service_role` key: it skips every access rule
- the **database password**
- your Supabase **access token**
- the **Resend API key**

Keep them in a password manager. If one leaks, replace it in that dashboard straight away.

## 1. Create the project

1. Sign up at [supabase.com](https://supabase.com/dashboard) and stay on the Free plan.
2. [Create a new project](https://supabase.com/dashboard/new). Pick the region closest to your
   users. Press the button to generate a database password and save it. Leave the Data API on.
3. When it has finished setting up, look at the address bar: `.../project/abcdefgh...`. That last
   part is your **reference ID**.

## 2. Put the database and function on it

You need [Node.js](https://nodejs.org) 20 or later (`node -v` prints the version). From the
repository folder, with your reference ID in the first line:

```sh
REF=paste-your-reference-id
npx --yes supabase@3.8.0 login
npx --yes supabase@3.8.0 link --project-ref "$REF"
npx --yes supabase@3.8.0 db push --remote
npx --yes supabase@3.8.0 functions deploy delete-account --use-api
```

What you should see: `login` opens your browser and confirms you're logged in. `link` may ask
for the database password. `db push` lists the files in `migrations/` and asks before doing
anything: type `y` (just pressing Enter means no), and it ends with `Finished supabase db push.`
The last command may ask the same way. It ends with `Deployed Functions`, and `delete-account`
appears under Edge Functions in the dashboard.

`--remote` matters: without it, `db push` aims at a database on your own computer. Never run
`supabase config push`, because `config.toml` holds local test addresses.

The migrations also set up the daily and 10-minute jobs. Check they are there, in the
[SQL editor](https://supabase.com/dashboard/project/_/sql/new):

```sql
select jobname, schedule, active from cron.job order by jobname;
```

You should see six, all active: `alert-reports`, `purge-cron-history`, `purge-deleted-entries`,
`purge-old-reports`, `purge-redeemed-codes` and `purge-unfinished-signups`. A day later,
`select status, return_message, start_time from cron.job_run_details order by start_time desc limit 20;`
should show no failures.

**Later updates:** back up first, then run the `db push` and `functions deploy` lines again
**before** you send out an app that needs them.

## 3. Set up the email sender

1. Sign up at [resend.com](https://resend.com).
2. Under **Domains**, add your domain. Resend shows some DNS records: copy them into the DNS page
   of wherever you bought the domain. Wait until Resend says **Verified** (minutes, sometimes hours).
3. Under **API Keys**, create a key that can only send. Copy it now: it is shown once.

Leave open and click tracking off for the domain (it is off unless you turn it on): the privacy
policy says there is no tracking.

No domain yet? You can skip 2 and use `onboarding@resend.dev` as the sender in step 4. It
[only delivers to your own Resend account's email](https://resend.com/docs/knowledge-base/403-error-resend-dev-domain),
which is enough to try things, and nobody else can sign up.

## 4. Point Supabase at the sender

Open [Authentication > SMTP settings](https://supabase.com/dashboard/project/_/auth/smtp), pick
your project, turn on custom SMTP and fill in:

| Field | Value |
|---|---|
| Sender email | `codes@yourdomain.com` (your verified domain) |
| Sender name | `IOI` |
| Host | `smtp.resend.com` |
| Port | `465` |
| Username | `resend` |
| Password | the Resend API key |

Save. The settings stay filled in when you reload.

## 5. Make the email send a code

Do this after step 4, or the templates are locked. Copy the body:

```sh
pbcopy < supabase/templates/code.html
```

Under [Authentication > Email Templates](https://supabase.com/dashboard/project/_/auth/templates),
open **Confirm sign up**, set the subject to `Your IOI sign-in code`, replace the whole body
with what you copied, and save. Then do exactly the same for **Magic link or OTP**.

Both must still contain `{{ .Token }}`. That's the code; the app has no link to follow.

## 6. Sign-in settings

Under [Authentication > Sign In / Providers](https://supabase.com/dashboard/project/_/auth/providers):

- **Allow new users to sign up**: on
- **Allow anonymous sign-ins**: off
- In the **Email** provider: enabled, **Confirm email** on, **Email OTP length** `6`,
  **Email OTP expiration** `600` seconds

Under [Authentication > Rate Limits](https://supabase.com/dashboard/project/_/auth/rate-limits)
you can raise emails per hour before a launch. Resend's 100 a day still applies.

Before the first real sign-up: under **Authentication > Audit Logs**, turn off
[writing audit logs to the database](https://supabase.com/docs/guides/auth/audit-logs), then run
`delete from auth.audit_log_entries;` in the SQL editor. Otherwise a deleted account's email stays
in that table, and the policy says it is gone. After step 9, delete a test account and check the table.

## 7. Send yourself a test code

Get the publishable key from
[Settings > API Keys](https://supabase.com/dashboard/project/_/settings/api-keys). Then, with
your own values in the first three lines (no domain: use your Resend account's email):

```sh
REF=paste-your-reference-id
KEY=paste-your-publishable-key
EMAIL=you@yourdomain.com
curl -i "https://$REF.supabase.co/auth/v1/otp" -H "apikey: $KEY" -H "Content-Type: application/json" -d "{\"email\":\"$EMAIL\",\"create_user\":true}"
```

You should see `HTTP/2 200`, then an email with a 6-digit code within a minute (check spam).
No email? Look at **Logs** in Resend, then the Auth logs in Supabase. Don't go on until it arrives.

## 8. Point the app at it

The values live in `project.yml`, but don't commit them yet: everyone else's copy should keep
running on demo data. So put them in, generate, and take them straight out again. The generated
project keeps them, and Git ignores it. In the same Terminal window as step 7:

```sh
URL="https://$REF.supabase.co"
sed -i '' -e "s|SERVER_URL: \"\"|SERVER_URL: \"$URL\"|" -e "s|SERVER_KEY: \"\"|SERVER_KEY: \"$KEY\"|" -e "s|BUNDLE_ID: com.example.ioi|BUNDLE_ID: ${MYID:-com.example.ioi}|" project.yml
~/ioi-tools/xcodegen/bin/xcodegen generate
sed -i '' -e "s|SERVER_URL: \"$URL\"|SERVER_URL: \"\"|" -e "s|SERVER_KEY: \"$KEY\"|SERVER_KEY: \"\"|" -e "s|BUNDLE_ID: ${MYID:-com.example.ioi}|BUNDLE_ID: com.example.ioi|" project.yml
git diff project.yml
open IOI.xcodeproj
```

`~/ioi-tools` is where [the device guide](../docs/device-testing.md) puts XcodeGen. If you used
Homebrew, type `xcodegen generate` instead. `git diff` should print nothing. Every time you
generate again, repeat this.

For a real iPhone, first type `MYID=com.yourname123.ioi` (your own, see the device guide) in the
same window, then run the block above.

## 9. Sign up in the app

Run the `IOIApp` scheme, tap **Set up IOI** and use a real address. The code screen must
**not** say "This is a demo". If it does, redo step 8. Enter the emailed code and pick a name.
Then check all of these:

1. In [Authentication > Users](https://supabase.com/dashboard/project/_/auth/users), your address is there.
2. Sign out in the app (You tab), then **I have an account** gets you back in with a new code.
3. **Delete account** (You tab) removes you from that Users list.

Automated tests only ever run against a local copy of the server, so this is the only check of
your project and your sender.

## How far the free plan goes

Read this before launch. Sizes are estimates from the table layout, not measurements of a real
project (the `scale` database test prints bytes per row). Limits from
[pricing](https://supabase.com/pricing),
[database size](https://supabase.com/docs/guides/platform/database-size),
[pausing](https://supabase.com/docs/guides/platform/free-project-pausing) and
[auth rate limits](https://supabase.com/docs/guides/auth/rate-limits), 25 December 2026.

| Limit | What it means for us | Roughly |
|---|---|---|
| Resend: 100 emails a day, 3,000 a month | Runs out first at launch: every sign-up and sign-in is an email | Under 100 new people a day |
| 5 GB traffic a month | One refresh of the app is about 0.1 MB with 10 friends, 0.4 MB with 50 who each post and get two reactions a day (before compression), however many years they have logged | 50,000 refreshes a month (a few hundred daily users), or 12,000 for the heaviest |
| 500 MB database, about 50 MB used when empty | One person logging, posting and reacting once a day adds about 0.17 MB a year | 2,600 people for one year, 850 for three |
| 50,000 monthly users, 500,000 function calls | Not what stops us | |

- **10,000 people with three years of entries needs about 5 GB**, so a paid plan.
- Check the size now and then: `select pg_size_pretty(pg_database_size(current_database()));`
  in the SQL editor. Over 500 MB, Supabase can start refusing requests (HTTP 402).
- One account can add at most 300 entries in 24 hours. The app keeps the rest and sends them later.
- A quiet week pauses the project, so look in before a demo.

## Backups and losing data

**The free plan has no backups, and deleting a project removes everything for good**
([Supabase](https://supabase.com/docs/guides/platform/backups)). Give your co-founder their own
login to the organisation, so one lost account doesn't lose the project.

**If `db push` fails halfway:** each file in `migrations/` is applied completely or not at all.
Files before the failed one stay applied. Fix the failed file and push again;
`npx --yes supabase@3.8.0 migration list --remote` shows which are on the server. Never edit a file
that is already there: add a new one.

**Every week, and before every `db push`** (nobody has tried this on a real project yet: do one
backup and one restore into a spare project before launch). Once: `brew install libpq`. Get the
**Session pooler** string from the [Connect](https://supabase.com/dashboard/project/_?showConnect=true)
button and remove `:[YOUR-PASSWORD]`, so that you are asked for it instead.

```sh
PG="$(brew --prefix libpq)/bin"
DB='paste-the-connection-string'
mkdir -p ~/ioi-backups && cd ~/ioi-backups
"$PG/pg_dump" "$DB" --data-only -t auth.users -t auth.identities -t 'public.*' -t 'private.*' -f backup.sql &&
  openssl enc -aes-256-cbc -pbkdf2 -in backup.sql -out "$(date +%F).enc"
rm -f backup.sql
```

`openssl` asks for a password twice. If it says they didn't match, run the block again. The file holds
email addresses and birth dates. Keep it encrypted, never in this repository, and
delete copies older than four weeks (they still contain people who have since deleted their account).

**To restore:** do steps 1 to 6 on a new project, set up the report alert again, then:

```sh
openssl enc -d -aes-256-cbc -pbkdf2 -in 2027-01-31.enc -out backup.sql
"$PG/psql" "$DB" -v ON_ERROR_STOP=1 --single-transaction -c 'set session_replication_role = replica' \
  -c 'truncate private.blocked_words, private.report_alert' -f backup.sql
rm -f backup.sql
```

`DB` is now the new project's string. A new project has a new address and key, so **the app has to
be rebuilt and updated on people's phones**, and everyone signs in again. A paused project is
different: press **Resume project** and nothing is lost.

## Safety reports

The terms promise that reports are looked at within 24 hours. Once you have done the alert
setup below, the database emails you while any report is open: within 10 minutes of a new one,
at most one email an hour, and again every 6 hours until you close it. The email only says how
many are open and since when. **Until you set it up, nothing tells you about a report.**

### Set up the alert (once, after step 5)

In Resend, under **API Keys**, make a second key that can only send, for the alert. Then open the
[SQL editor](https://supabase.com/dashboard/project/_/sql/new) and run this with your own
three values: that key, a sender on your verified domain such as `reports@yourdomain.com`, and
the inbox you read every day.

The alert shares the day's 100 emails with sign-in codes, so a flood of sign-ins can stop it.
[Resend forbids](https://resend.com/legal/acceptable-use) a second account to get around that.
So also run the "list what is open" query below once a day.

```sql
select vault.create_secret('paste-the-resend-key', 'report_alert_key');
select vault.create_secret('reports@yourdomain.com', 'report_alert_from');
select vault.create_secret('you@example.com', 'report_alert_to');
```

Delete that query from the editor's saved list afterwards: it holds the key. To change a value
later, use [Vault](https://supabase.com/dashboard/project/_/integrations/vault/overview).

**Test it** once you have the app on your server (step 9, or a TestFlight build). Make two test
accounts, add one as the other's friend, report it, and wait 10 minutes. No email? Run
`select status_code, content, error_msg from net._http_response order by created desc limit 5;`
and look at Logs in Resend. `select * from private.report_alert;` shows the last attempt
(`tried_at`) and the last one Resend accepted (`told_at`). A paused project sends nothing.

### When the email arrives

1. List what is open:

```sql
select id, created_at, reason, reporter, target, target_name, target_email, ioi_id,
       (select name from profiles where id = target) as name_now
from reports where resolved_at is null order by created_at;
```

   Then look at who it is about. Put the report's `target` in place of `TARGET`:

```sql
select birth_date, age_disputed from private.birthdates where user_id = 'TARGET';
select p.id, p.name, u.email from friendships f
  join profiles p on p.id in (f.user_low, f.user_high) and p.id <> 'TARGET'
  join auth.users u on u.id = p.id
  where 'TARGET' in (f.user_low, f.user_high);
```

   `age_disputed` means their iPhone's age range didn't match their birth date. Removing someone
   erases their friend list, so if anyone may be in danger, save the second answer first.

2. Decide, and do what fits.

| Problem | Run |
|---|---|
| Offensive name | `update profiles set name = 'Someone' where id = 'TARGET';` They can't rename themselves, so ask them by email for a new one. To refuse that word from now on: `insert into private.blocked_words values ('word', false);` (`true` also refuses it inside longer words). |
| One entry (the report has an `ioi_id`) | `delete from iois where id = 'IOI_ID' and owner = 'TARGET';` |
| Everything they posted | `update iois set posted = false where owner = 'TARGET';` |
| Wrong age, such as an adult among teens | Save the friend list above, then remove the person for good. Changing the date doesn't hold: a dishonest app can clear the flag. |
| Remove the person for good | `update auth.users set banned_until = now() + interval '100 years' where id = 'TARGET';` then `delete from profiles where id = 'TARGET';` |

A report is one person's word: anyone can send one, true or not. Look for evidence before removing
anyone, and count different `reporter` values, not rows: one person can report ten entries.

**Not sure? Close it in a way you can undo.** Unless someone may be in danger, do this first:

```sql
update auth.users set banned_until = now() + interval '100 years' where id = 'TARGET';
update iois set posted = false where owner = 'TARGET';
```

Email them the reason at `target_email`. Delete the profile only after 14 days without a good answer,
and put that date in your calendar: a closed report sends no reminder. A ban works at once: they see nobody and nobody sees them, though their friendships stay in the
database and come back if you lift it.

**The ban was wrong.** Let them back in, then tell them:

```sql
update auth.users set banned_until = null where id = 'TARGET';
update profiles set name = 'OLD NAME' where id = 'TARGET';  -- only if you renamed them
```

Their entries stay unposted: you can't tell which were posted before. If you already deleted
their profile, that can't be undone (a backup is the only copy). Lift the ban by their address,
`update auth.users set banned_until = null where email = lower('ADDRESS');`, and they sign in and
start again.

**Under 14, or 14 to 17.** A 14 to 17 year old is allowed here: use the same steps, and don't ask
for ID. A `fakeAge` report alone is not proof that someone is under 14: use the undoable close
above and ask them. If they or a parent say they are under 14, or it is plain, delete the user
under **Authentication > Users**. Don't ban them, and don't use "They deleted the account first"
below on them.

**They deleted the account first** (`name_now` is empty): under
[Authentication > Users](https://supabase.com/dashboard/project/_/auth/users), **Add user** with the
report's `target_email`, then run the `banned_until` line above with that new user's id. If they
have already signed up again with that address, use that account's id for the whole last row.

The first three don't stop them doing it again. The last removes their entries, friendships,
reactions and card ticks, and that email address can't sign in again (a different address still can). If a
child or anyone else may be in danger, contact the police first and keep the data.

**Someone writes to you instead** (a parent, or a person who already blocked or removed them). The same
24 hours apply, and nothing alerts you, so read the support inbox every day. Find the account, then
do the same as above with its `id` as `TARGET`:

```sql
select u.id, p.name, u.email from auth.users u left join profiles p on p.id = u.id
  where u.email = lower('ADDRESS') or p.name ilike 'NAME';
```

Names aren't unique, so make sure it is the right person before you act. If the child is **under 14**,
delete the user under **Authentication > Users** and don't ban them: they can join when they are 14.

**They ask you to block someone they removed.** Find both ids as above, then
`insert into blocks (blocker, blocked) values ('THEIR-ID', 'OTHER-ID');`

3. Close the report, even when you did nothing: `update reports set resolved_at = now() where id = 123;`

Reports are deleted after 12 months. Sign-ups that never got a name are deleted after 30 days.

## Other things people write about

Act only for the address on the account. If someone writes from another address, answer by
emailing the account's address and wait for a yes from it. Answer within a few days, and finish
within 30 (ask the lawyer what your legal limit is).

**"I can't delete my account."** First check for an open report about them, and deal with it:

```sql
select id, reason, created_at from reports
where resolved_at is null and target = (select id from auth.users where email = lower('ADDRESS'));
```

Then delete the user under [Authentication > Users](https://supabase.com/dashboard/project/_/auth/users).
That removes their server data. **If they are banned**, don't: run this instead, so the address
stays banned.

```sql
delete from profiles where id = (select id from auth.users where email = lower('ADDRESS'));
```

Reply that it is done, and that they should delete the app from their iPhone and Watch to clear
what is saved there. If the app showed an error, look under Edge Functions > `delete-account` >
**Logs**. If others can't delete either, deploy the function again (step 2).

**"What do you have about me?"** Run this, copy the result into a file, and send it only to the
account's address:

```sql
with me as (select id from auth.users where email = lower('ADDRESS'))
select jsonb_pretty(jsonb_build_object(
  'account', (select jsonb_build_object('email', email, 'created', created_at, 'last_sign_in', last_sign_in_at)
    from auth.users where id = me.id),
  'sign_ins', (select jsonb_agg(jsonb_build_object('created', created_at, 'updated', updated_at,
    'ip', ip, 'device', user_agent)) from auth.sessions where user_id = me.id),
  'name', (select name from profiles where id = me.id),
  'birth_date', (select to_jsonb(b) from private.birthdates b where user_id = me.id),
  'entries', (select jsonb_agg(to_jsonb(i)) from iois i where owner = me.id),
  'post_taps', (select jsonb_agg(to_jsonb(r)) from private.post_receipts r join iois i on i.id = r.entry where i.owner = me.id),
  'deleted_entry_ids', (select jsonb_agg(to_jsonb(d)) from private.deleted_iois d where owner = me.id),
  'upload_count', (select to_jsonb(n) from private.new_entries n where user_id = me.id),
  'invites', (select jsonb_agg(to_jsonb(v)) from invites v where owner = me.id),
  'used_codes', (select jsonb_agg(jsonb_build_object('code', code, 'until', expires_at))
    from private.redeemed_codes where user_id = me.id),
  'wrong_codes_at', (select jsonb_agg(at) from private.redeem_failures where user_id = me.id),
  'requests', (select jsonb_agg(to_jsonb(q)) from friend_requests q where me.id in (from_user, to_user)),
  'friends', (select jsonb_agg(p.name) from friendships f join profiles p
    on p.id in (f.user_low, f.user_high) and p.id <> me.id where me.id in (f.user_low, f.user_high)),
  'blocked', (select jsonb_agg(name) from blocks where blocker = me.id),
  'reactions', (select jsonb_agg(to_jsonb(x)) from reactions x where me.id in (owner, from_user)),
  'card_ticks', (select jsonb_agg(to_jsonb(c)) from card_ticks c where from_user = me.id),
  'reports_you_sent', (select jsonb_agg(jsonb_build_object('when', created_at, 'about', target_name,
    'reason', reason, 'entry', ioi_id, 'closed', resolved_at)) from reports where reporter = me.id)
)) from me;
```

No row means no account with that address. It leaves out who blocked or reported them, which we
promise not to tell. Add that our host keeps server logs for 7 days and Resend keeps emails for
30. If they ask about reports made about them, ask the lawyer first.

**New display name:** `update profiles set name = 'NEW NAME' where id = 'TARGET';`

**Wrong birth date:** make sure you believe them, because it decides who they can be friends with.
Then `update private.birthdates set birth_date = '2008-01-31' where user_id = 'TARGET';`. Under 14:
delete the user instead.

## When something breaks

**Nobody can sign in or sync.** Check [status.supabase.com](https://status.supabase.com), then your
project page. **Paused:** press **Resume project**. **No codes arriving:** look at Logs in Resend
(100 a day) and the Auth logs in Supabase. If Supabase is down, wait: the app keeps new entries and
sends them later. Reports can't be sent meanwhile.

**The free plan is full.** Over 500 MB of database or 5 GB of traffic, Supabase can refuse requests
(error 402), and deleting data may not help until the next billing month
([Supabase](https://supabase.com/docs/guides/platform/database-size)). Upgrading to Pro lifts it at
once. Don't delete people's entries to make room. Then update the privacy policy's log time (7 days
is right for Pro). Out of emails: wait for tomorrow or upgrade Resend.

**A secret leaked.** Replace it first, then look for damage. Deleting it from a file or a chat is
not enough.

| Leaked | Do |
|---|---|
| Secret key (`sb_secret_...`) | Settings > API Keys: make a new one, then delete the old. `delete-account` reads the key named `default`: if the new one has another name, put that name in place of `.default` in `functions/delete-account/index.ts` and deploy it again. Then delete a test account to check. |
| Old `service_role` key | Settings > API Keys: disable the legacy keys, and [revoke the old JWT secret](https://supabase.com/docs/guides/security/rotate-leaked-api-keys) |
| Database password | Settings > Database: reset it |
| Supabase access token | [Account > Access Tokens](https://supabase.com/dashboard/account/tokens): revoke it |
| Resend key | Resend: delete it and make a new one. Put it in the SMTP settings (step 4) or in Vault (the alert key) |
| Apple `.p8` file | [Users and Access > Integrations](https://appstoreconnect.apple.com/access/integrations/api): revoke it, make a new one, replace the three GitHub secrets |
| Review sign-in number | Run `private.set_review_login` again with a new one |

The publishable key and project URL are public, so nothing to do. If someone could have read
people's data, tell the lawyer the same day: you may have to tell users.

**A broken version is in the store.** See [the TestFlight guide](../docs/testflight.md#a-broken-version).
If a server change broke it, fix it with a new file in `migrations/`, never by editing an old one.

## App Review account

Apple's reviewer can't read your email, so one account, and only that one, can sign in with a
long number instead of the emailed code. Do this on the real project before you submit.

1. Make up the number: `LC_ALL=C tr -dc 0-9 </dev/urandom | head -c 24; echo`. Keep it in your
   password manager. It is a password: never put it in the repository or a chat.
2. Under [Authentication > Users](https://supabase.com/dashboard/project/_/auth/users), **Add user**
   > **Create new user**: an address on your own domain that doesn't bounce, **Auto Confirm User** on.
   Any password will do; it is thrown away.
3. In the SQL editor, then delete the query from the saved list:

```sql
select private.set_review_login('review@yourdomain.com', 'paste-the-24-digits');
```

4. In the release build: **I have an account**, the review address, **Send code**, and type the
   24 digits as the code. Choose an adult birth date and a name.
5. From a second adult account of yours, add it as a friend and post a day. Post again if review
   drags on, so there is something to see.
6. Put the address and the number in App Store Connect's sign-in fields (see
   [review notes](../store/review-notes.md)).

The reviewer may delete the account. If so, repeat steps 2 to 5 with the same number before you
resubmit. After approval you can delete the user; do this again for the next version.

## Tests

`.github/workflows/db.yml` starts a local copy of the server and runs the database tests, the
HTTP tests and the app's own backend code (`LocalStackTests`) against it.
