# Launch checklist, in order

Any open box means do not submit. (lawyer) marks items for a lawyer. Nothing here is legal advice. Apple pages checked 2026-12-25, the age pages 2027-01-02.

## What only you can do, in order

Times are rough guesses for your own work, not waiting. "Phone" means it ends with the app on your iPhone, "Review" with it sent to Apple.

**Under 18** (or under the age of majority where you live): a parent or guardian is the seller, pays Apple and accepts its agreements, and creates the Resend account for the sign-in emails ([Resend is 18+](https://resend.com/legal/terms-of-service)). Ask them before step 1.

- [ ] 1. Decide who is the seller. A company is recommended: it needs to be a legal entity with a [D-U-N-S number](https://developer.apple.com/help/account/membership/program-enrollment/) (free in most places, allow days). An individual's legal name is shown on the store. 30 minutes, more to set up a company (fees vary).
- [ ] 2. Confirm: the name "IOI" (no app has exactly this name in the US or Canadian store on 25 Dec 2026, but IOI Properties Group and IOI Corporation publish many "IOI ..." apps, and I.O.I is a music group: search the USPTO and CIPO trademark databases first), US only, rating 16+ with a 14+ floor in the app, selfies stay on the phone. 1 hour, free.
- [ ] 3. Join the Apple Developer Program, accept the agreements ([guide, step 1](../docs/testflight.md#1-pay-apple)). 30 minutes, **99 USD a year**. Apple gives no fixed wait.
- [ ] 4. **Phone.** Follow [the TestFlight guide, steps 2 to 7](../docs/testflight.md#2-pick-your-bundle-id-and-register-it). You get the demo build on your iPhone. 1 to 2 hours, free. Apple may take a while to grant the key and process the build.
- [ ] 5. Buy a domain and set up a support email that you read daily. 1 hour, **about 10 to 20 USD a year** for the domain.
- [ ] 6. Create the Supabase project and email sender: [server guide, steps 1 to 7](../supabase/README.md#1-create-the-project), then [the report alert](../supabase/README.md#set-up-the-alert-once-after-step-2) (the terms promise a look within 24 hours) and check that all six scheduled jobs are there (step 2 of that guide). The alert's test needs an app on your server, so do that part after step 10. In Supabase, Authentication > Audit Logs, turn off "Write audit logs to the database", then run `delete from auth.audit_log_entries;`, or a deleted account's email stays there although the policy says it is gone. 2 to 3 hours plus DNS waiting. Free plans, which pause when idle and have no backups.
- [ ] 7. Fill in every placeholder in the [table below](#placeholders-all-of-them), except the two review ones (step 10) and the two page addresses (step 9). 30 minutes, free.
- [ ] 8. Have a lawyer read the privacy policy, terms, teen consent, the "Age laws" list below, and whether entries are sensitive data (lawyer). Ask for a quote and a date first.
- [ ] 9. Publish `store/site/`. GitHub Pages can't serve that folder from this repository, so make a new public repository, **Add file > Upload files** with everything inside `store/site/`, then **Settings > Pages > Deploy from a branch**, `main`, `/ (root)`, **Save** ([GitHub's steps](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site)). First remove "Not on the App Store yet" from `index.html` (the notice and both description tags). Put the privacy and support addresses in `listing.md`. Afterwards, set `INVITE_PAGE` in `project.yml` to `https://…/invite.html`, and once there is a TestFlight or App Store link, put it in the "Get IOI" button in `store/site/invite.html` and upload that file again. 1 hour, free.
- [ ] 10. Add the `SERVER_URL` and `SERVER_KEY` variables and [switch on the age range](#switch-on-the-age-range). Run a build with **For the App Store** ticked ([guide, steps 6 and 7](../docs/testflight.md#6-press-the-button)) and install it. Then finish that list, including the [review sign-in](../supabase/README.md#app-review-account), which needs this build. Half a day, free.
- [ ] 11. Test that build on a real iPhone and Apple Watch: sign up, [age range](#switch-on-the-age-range), log, camera, invite link, video export, report, block, delete account, review sign-in ([device checks](../docs/device-testing.md#4-test-what-simulators-cant-prove)). Deleting the test account, check it is gone from `auth.audit_log_entries`. Half a day.
- [ ] 12. **Review.** In [App Store Connect](https://appstoreconnect.apple.com): under **Business** declare [trader status](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/) (required even for US only). Paste `listing.md`, answer the privacy and age rating questions from `privacy-labels.md`, paste `review-notes.md` with the real review sign-in and your contact details, upload the images, set the price to free and the storefront to the US, set the page's version number to the same as `MARKETING_VERSION` in `project.yml`, pick your build under **Build**, then **Add for Review** and **Submit for Review** ([Apple's steps](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/)). 2 hours. Apple says [90% are reviewed within 48 hours](https://developer.apple.com/distribute/app-review/). A rejection means fixing and waiting again.
- [ ] 13. Every day after launch: run the [open reports query](../supabase/README.md#when-the-email-arrives), read the support inbox, and act within 24 hours. Every week: [back up](../supabase/README.md#backups-and-losing-data) and check the database size. On updates, choose [phased release](https://developer.apple.com/help/app-store-connect/update-your-app/release-a-version-update-in-phases). Read once, before you need it: [when something breaks](../supabase/README.md#when-something-breaks).
- [ ] 14. Later: before the first significant update, age rating change, or change to the terms or privacy policy, ask the lawyer whether parents must agree again. That needs new code. Read [Apple's age page](https://developer.apple.com/support/age-assurance/) again in April 2027: Utah starts on 6 May and Louisiana on 1 July. From April 2027 an app built with the iOS 27.1 SDK also needs [iPhone Duo screenshots](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications).

## Done in the repository (not yet tried on a real device or hosted server)

- Listing text, privacy answers, review notes, privacy policy, terms and support text (`store/`), with placeholders.
- Web pages for privacy, terms, support, account deletion and invites (`store/site/`), not published.
- App Store images (`store/screenshots/`): iPhone 1206x2622 and 1320x2868, Apple Watch 416x496, made from simulator captures. Rebuild with `node store/screenshots/make.mjs`. All are [accepted sizes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications).
- App preview video: the `preview` job makes 886x1920, 30 fps, H.264 with a silent stereo track, 15 to 30 seconds, which fits Apple's [preview rules](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/) for 6.3" and 6.9". Watch it before uploading.
- In the app: age screen, consent, privacy, rules and contact, report, block, account deletion, privacy manifests.
- Daily job that deletes reports older than 12 months, and an email alert for new reports (needs setting up).

## Still to build before submission

- [ ] Retake every file in `store/screenshots/captures/` from the code you submit. On GitHub: **Actions > App > Run workflow**, tick **Also take the store pictures**. The `store-*.png` files are in the `screenshots-store` download and the two `watch-*.png` files in `screenshots-watch`. Then run `node store/screenshots/make.mjs` (needs Node 22 or later and Brave, or set `BROWSER` to the path of Chrome).
- [ ] Switch on the age range, next section. The code that asks is done. Until the switch is on, Apple never answers and the typed birth date decides.
- [ ] Demo world out of the store build (2.1(a), 2.5.19). In place: a build with a server compiles out `App/Screens/Demo.swift`, CI looks for demo people in one, and a TestFlight run ticked **For the App Store** stops without a real server address and publishable key. Left: the fake server's code in `Packages/IOIBackend` may still be compiled in, unreachable.
- [ ] Set up the review sign-in: "App Review account" in `supabase/README.md`. Apple [requires demo account details](https://developer.apple.com/app-store/review/guidelines/#app-completeness) (2.1(a)). Then fill the account, so the reviewer can try everything:
  1. Signed in as the review account, log 3 or 4 entries over two days (yesterday's through "Add an earlier one"), answer "Did you approach?" with yes on at least one, and post a day.
  2. Add two adult test accounts as its friends, each with a posted day.
  3. From a third adult account, enter the review account's invite code and leave the request waiting.
  4. While in review, post again from all three every week. Friends shows only the last two weeks. After each round of review, put back anything the reviewer blocked, reported or deleted.
- [ ] iPad: iPhone apps must also run there ([2.4.1](https://developer.apple.com/app-store/review/guidelines/#hardware-compatibility)). Once in iPad compatibility mode, try onboarding, the camera, the share sheet and the recap.

## Switch on the age range

Needed before release: California (since 1 January 2027) and Texas require the app to ask. It needs the paid Apple account, so not before step 3. About 1 hour.

- [ ] At [Identifiers](https://developer.apple.com/account/resources/identifiers/list), open the app's ID (not the widget's or the watch's), tick **Declared Age Range**, save.
- [ ] In `project.yml`, take the `# ` away before `com.apple.developer.declared-age-range: true`. Do this only after the tick, or signing may fail.
- [ ] In `review-notes.md`, replace "This build has no Declared Age Range entitlement." with "On iOS 26 and later the app also asks for the Declared Age Range."
- [ ] Run the build and check that it carries the entitlement ([guide](../docs/testflight.md#apples-age-range-before-the-app-store-needs-the-paid-account)).
- [ ] On an iPhone with iOS 26.5 or later, pick each case under **Settings > Developer > Sandbox Apple Account > Manage > Age Assurance** ([Apple's steps](https://developer.apple.com/documentation/storekit/testing-age-assurance-in-sandbox)) and delete and reinstall the app in between:
  - Under 13: "Not yet." If that came right at first launch, pick 18+ and open the app again: it lets you in. If it came at the end of sign-up, it stays until you reinstall.
  - 16 - 17 with an adult birth date: sign-up is refused. With a birth date that makes you 16: it works.
  - 18+ with a birth date that makes you 16: sign-up is refused.
  - 18+ with an adult birth date: it works. Then pick 16 - 17 and reopen the app: "Friends are off".

## How a reviewer may read the app

The biggest risk. "IOI" and "indicator of interest" are also pick-up artist words, and an app that counts looks from strangers and awards points for walking over can read as a pick-up or dating game ([1.1](https://developer.apple.com/app-store/review/guidelines/#objectionable-content), [1.2](https://developer.apple.com/app-store/review/guidelines/#user-generated-content) on objectifying real people, [4.3(b)](https://developer.apple.com/app-store/review/guidelines/#spam) on dating apps), with teenagers in it. What lowers it: nobody else is named, rated, photographed or located. No lines or techniques. "a no ends it" and who not to approach in the consent screen and rules. Points count only the user's own actions. Teens and adults kept apart. The listing and notes say so. None of this guarantees approval. If it is rejected on this, the first things to offer are no points for noticing, or no leaderboard for 14 to 17.

Also possible: [5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage) if the reviewer thinks a personal log should work without an account. The notes give the reason (friends and keeping ages apart).

## Age laws where the store sells it (United States)

Read 2 January 2027. Nothing here is legal advice.

| State | Since | What the app must do |
|---|---|---|
| [California](https://leginfo.legislature.ca.gov/faces/billTextClient.xhtml?bill_id=202520260AB1856) | 1 January 2027 | ask for the age range when downloaded and opened, treat it as the main sign of age, never ask people to change it |
| [Texas](https://capitol.texas.gov/tlodocs/89R/billtext/html/SB02420F.htm) | 4 June 2026, appeal running | check the age group and a parent's consent through the store, use the answer only for that, then delete it |
| [Alabama](https://alison.legislature.state.al.us/files/pdf/SearchableInstruments/2026RS/HB161-enr.pdf) | 1 January 2027, challenged in court | the same kind of check, using the lowest age known. Apple has paused its part, so there is nothing to ask yet |
| Utah | 6 May 2027 | similar |
| Louisiana | 1 July 2027 | similar |

Apple sends the age group by itself only for accounts made since those dates, on iOS 27.3 (California) or 27.4 (Texas) and later ([Apple](https://developer.apple.com/support/age-assurance/)). Everyone else may say no, and then the birth date decides.

Ask the lawyer (step 8):

- California's official page could not be opened, only a copy of the final text. Check the wording.
- Is the birth date enough when Apple gives no answer, or the iPhone is too old to?
- Is it right to refuse a sign-up when the birth date and Apple's answer disagree?
- Texas says to delete the answer after the check. The iPhone keeps a note of "under 14" or "under 18", also after the account is deleted, and the server keeps "doesn't match". Is that allowed? May the age group go to our host at all?
- Is a parent's approval of the download in the App Store enough consent? Must we receive Apple's notice when a parent withdraws it? Apple already stops the app from opening. Receiving the notice needs new server code.
- Can our terms be used against someone under 18 in Texas or Alabama?
- Does this app count as social media under any state's law?

## Later: invite links that open the app directly

Today the invite page's button uses `ioi://`, which shows an error in Safari when the app isn't installed and may do nothing inside other apps' browsers. A universal link (a normal `https` address that opens the app when installed and the page when not) needs all of these, none of which exists yet. Apple pages read 25 December 2026: [associated domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains), [universal links](https://developer.apple.com/documentation/xcode/allowing-apps-and-websites-to-link-to-your-content), [debugging them](https://developer.apple.com/documentation/technotes/tn3155-debugging-universal-links).

1. A domain you control, served over `https` with a valid certificate. The file below must sit at the root of the host, so a site in a subfolder of someone else's host (such as a GitHub project page) cannot do it.
2. The paid Apple Developer Program, the real bundle ID and your team ID, with the Associated Domains capability on the App ID.
3. A file at `https://YOUR-DOMAIN/.well-known/apple-app-site-association`, with no file extension and no redirect. Apple fetches it through its own cache, within about a day:

   ```json
   {"applinks": {"details": [{"appIDs": ["TEAMID.your.bundle.id"],
                              "components": [{"/": "/invite.html"}]}]}}
   ```

4. In `project.yml`, under the `IOIApp` target's entitlement properties: `com.apple.developer.associated-domains: [applinks:YOUR-DOMAIN]`.

The app already reads `https://…/invite.html#CODE` when iOS hands it one. This has never run. Tapping a link while already browsing that same site in Safari stays in Safari, so the page keeps its button.

## Placeholders, all of them

| Placeholder | What goes there | Who supplies it | Where |
|---|---|---|---|
| [COMPANY NAME] | legal name of the seller | you, after step 1 | Legal.swift, privacy, terms, listing, site |
| [SUPPORT EMAIL] | monitored inbox | you, step 5 | Legal.swift, privacy, terms, support, site |
| [DATE] | date the policy and terms take effect | you, at publishing | Legal.swift, privacy, terms, site |
| [SERVER COUNTRY] | country of the Supabase region you pick | you, step 6 | Legal.swift, privacy, site |
| [YEAR] | copyright year | you | listing |
| [PRIVACY URL], [SUPPORT URL] | published page addresses | you, step 9 | listing |
| [REVIEW EMAIL], [REVIEW CODE] | review sign-in | you, "App Review account" in `supabase/README.md` | review notes |

The policy says backups expire within 30 days. Check that against the Supabase plan you choose, and that the plan makes backups at all. It also says host logs last up to 7 days ([Supabase](https://supabase.com/pricing): 1 day Free, 7 Pro) and Resend keeps emails 30 days ([Resend](https://resend.com/pricing)). If you pick another plan or email sender, change those lines.
