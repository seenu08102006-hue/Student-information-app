# Realtime opportunity engine: setup and status

Branch `feat/realtime-opportunity-engine`. Deployed to **staging only**
(project `kgnbwbhbzekguccyerdl`). Production keeps running the released app
(build 120) and the hourly collector from `main`; nothing here has been
deployed to production or released to students.

## Status by phase

| Phase | Status | Evidence |
|---|---|---|
| 1. Empty categories | Fixed | Causes: the app hard-coded "not connected"; the staging database had never received collected data (0 in every category, no collector run ever); five categories had no permitted source. Empty states now come from `sp_category_status` |
| 2. Source registry, health | Done | `sp_sources` (42 coded sources + 18 candidates), health from `collector_runs`, admin on/off honoured, circuit breaker |
| 3. Authorized sources | Done; three categories thin | Every category has a live source: +18 employer internship boards, +6 news feeds, 2 open conference datasets, official AICTE notices. Quizzes, scholarships and workshops come only from AICTE notices (often none for days); "Notify me when available", organizers and suggestions cover the gap. See SOURCE_INTEGRATIONS.md |
| 4. Official links, actions | Done | Category buttons, separate verified application link, closed registration, copy/share, report broken link / incorrect info. Category-specific facts as the source states them (contest duration and division, hackathon themes, paper authors/DOI/PDF, internship team, work mode and published stipend, conference field and ranking, open calls for talks); "Also on ..." links for the same item on other sources |
| 5. Updates, lifecycle | Done | Update detection on the same row; lifecycle status for every item; closed postings detected on complete listings; cancellations and postponements via organizers or admins |
| 6. Realtime app updates | Done; measured to a signed-in student | Database broadcasts on a private Realtime topic; app client with reconnect, refused-join recovery and "N new opportunities" pill. On staging a student session receives the broadcast 0.4-1.8 s after an organizer's request, all nine categories. Not yet watched on a phone |
| 7. Fast collection | Done | Organizer webhook (measured on staging), WebSub receiver (no connected feed offers a hub), conditional requests, Retry-After, always-on worker (`run-worker`, Docker) |
| 8. Notifications | Done; push needs Firebase | Server-planned outbox, digests, quiet hours, saved-item change alerts, online/in-person and up to five places, "Notify me when available" on an empty category. Delivered by the app's background check today; Firebase push when configured |
| 9. Admin, organizers | Done | Admin overview, alerts and actions; organizer verification requests; reviewed student suggestions; category checks for items collection could not classify with confidence |
| 10. Testing | Done for server paths | 287 backend (PostgreSQL) + 160 (SQLite), 231 app, 47 Edge tests; staging live-delivery test across all nine categories (see REALTIME_PERFORMANCE_REPORT.md). Drawing on a phone's screen is not measurable from CI |

## How the pieces fit

```
Sources (APIs, feeds)   --polled by-->  collector (hourly GitHub run, or always-on worker)
WebSub hubs             --push----->    websub Edge Function --> sp_inbound --> worker
Verified organizers     --signed--->    publisher-webhook Edge Function --> sp_publisher_publish
Students                --suggest-->    sp_submissions --> admin review
                                             |
                        events (+ lifecycle, versions) ---> Realtime broadcast (private topic)
                                             |                      |
                        sp_plan_new / saved-item trigger      app: "N new" pill, live detail
                                             |
                        sp_notification_outbox --> app background check (pull)
                                               --> worker push via Firebase (if configured)
```

## Database changes (all additive)

Alembic (collector tables): `events.version_hash`, `updated_at`,
`last_verified_at`, `closed_at`, `lifecycle_override`, `application_url`,
`details` (category facts), `review_reason` (category check), `alternates`
(other sources' links); table `source_cursors`.

Supabase migrations (`supabase/migrations/2026122300*.sql`): source registry
and coverage; link reports; Realtime broadcast triggers; organizer
publishing, requests and submissions; WebSub subscriptions and inbound queue;
devices, notification settings (with modes and places) and outbox;
category watches ("notify me"); admin functions including category checks;
`sp_publishers.test_only` for staging tests. `schema.sql`: lifecycle status,
application link, timestamps, details and "also listed" links in the event
JSON; discovery hides closed and cancelled items and keeps still-listed
postings.

Older app builds ignore the new keys. New builds tolerate a database without
the new functions.

## Organizer publishing API

```
POST https://<project>.supabase.co/functions/v1/publisher-webhook
X-StudentSphere-Publisher: <publisher id>
X-StudentSphere-Signature: t=<unix seconds>,v1=<hex HMAC-SHA256 of "<t>.<raw body>" with the signing secret>
Content-Type: application/json

{"delivery_id": "unique-per-delivery", "action": "publish",
 "external_id": "your-stable-id", "title": "...", "category": "hackathon",
 "url": "https://your-domain/...", "application_url": "https://your-domain/apply",
 "deadline": "2027-01-10T18:00:00+05:30", "starts_at": null, "summary": "...",
 "domains": ["ai", "medical"], "mode": "online|offline|hybrid", "location": "...",
 "prize": "...", "eligibility": "..."}
```

Actions: `publish`, `update`, `close`, `reopen`, `cancel`, `postpone`,
`resume` (the last five need only `delivery_id`, `action`, `external_id`).
Rules: signature within 5 minutes; body at most 64 KB; links HTTPS on the
organization's verified domains; replaying a `delivery_id` changes nothing.
Verified organizations are created by an admin in the app (Admin, Review
queue) or with `sp_admin_publisher_create`; the signing secret is shown once.

## Making someone an administrator

Only with SQL in the Supabase dashboard (never through the app):

```sql
update public.sp_profiles set role = 'owner' where user_id = '<their user id>';
```

The Admin entry then appears in their Profile tab.

## Running collection continuously (optional)

```
docker compose -f docker-compose.worker.yml up -d --build   # needs SUPABASE_DB_URL
```

or `python -m app.cli run-worker` on any always-on machine. Each source runs
on its own allowed interval (news feeds every 30 minutes, job boards and
arXiv hourly, Devpost every 10 minutes), pushed content is processed every
5 seconds, and Firebase pushes go out as they fall due. The hourly GitHub
run stays as the backup. Nothing is paid for or started automatically.

Where it runs matters for one source: aicte.gov.in answers 403 Forbidden to
GitHub's servers (outside India) and 200 from India. Quizzes, scholarships
and workshops come only from AICTE notices today, so they stay empty until
collection also runs on a machine in India (this PC, or a server in an
Indian region). Nothing is done to get around the block.

## Live updates need connected clients (Supabase Realtime)

Database broadcasts are stored in `realtime.messages`, which Supabase
partitions by day. Realtime creates those partitions only for projects
whose clients join channels (the first join after its start-up, then a
janitor every few hours for projects connected since its previous run);
`realtime.send` never creates them. Found on staging on 2026-12-22: no
client had ever joined, so there were no partitions, every broadcast was
dropped, and private joins were refused with "MissingPartition".

- `python -m app.cli realtime-keepalive` (reads `SUPABASE_URL`,
  `SUPABASE_ANON_KEY`) joins a public, empty channel once: no data, nothing
  about students. Staging runs it before collecting; `collect.yml` runs it
  hourly once this branch reaches production.
- The app answers a "MissingPartition" refusal the same way (public join,
  then a fresh private join), so it repairs this by itself, and a refused
  join is retried instead of leaving a silent connection.
- Check at any time:
  `select c.relname from pg_inherits i join pg_class c on c.oid = i.inhrelid where i.inhparent = 'realtime.messages'::regclass;`
  should list yesterday through three days ahead.

## Push notifications (needs Firebase)

1. Create a Firebase project, add the Android app (package
   `com.studentpulse.studentpulse`, and `...staging` for staging).
2. Set the four `FIREBASE_*` repository variables (public identifiers) so the
   APK registers for push.
3. Give the worker a service-account key file via
   `STUDENTPULSE_FCM_CREDENTIALS` (never in git, never in the app).

Without it, notifications still arrive through the app's background check
(Android runs it roughly every 15 minutes).

## Staging deployment

Gate: repository variable `STAGING_ENGINE_READY=true`. On a push the
"Realtime engine checks" workflow then applies this branch's schema, deploys
`publisher-webhook` and `websub` (no JWT: signatures authenticate), collects
real public data into staging, and runs the live-delivery test: a temporary
student (created and deleted through the Auth admin API, with the staging
key read at run time from the Management API and masked) subscribes as the
app does while a test-only organizer publishes one "[TEST]" item per
category, extends and cancels one. Test items notify nobody, are hidden
then deleted. Delete the variable afterwards. Last run: 2026-12-22,
run 51096504270, all green (see REALTIME_PERFORMANCE_REPORT.md).

## Production rollout (needs your explicit approval; not done)

1. Merge into `main`. The hourly production run applies the Alembic and
   Supabase migrations on its next run (schema first), and from then on also
   keeps Realtime ready (see above).
2. Deploy the two Edge Functions to production.
3. Release the app (a push of `mobile_app/**` to `main` publishes an APK).
4. Optionally start the worker and configure Firebase.

## Rollback

Turn off a source in Admin or `sp_sources`. Suspend an organization
(`sp_publishers.status = 'suspended'`). Hide an item (Admin, Reports). Every
database change is additive and nothing needs dropping; the Alembic
migrations have tested downgrades. The previous app release stays installable.

## Usage estimates (assumptions, not measurements)

Collection is shared and does not grow with students: about 1,500 source
fetches a day in worker mode (hourly GitHub mode: 35 an hour). Assumed per
active student: 30 app requests a day, the background check every 15 minutes
(2 requests each, about 190 a day), about 50 broadcast items a day while the
app is open, at most a few notifications a day.

| Active students | API requests / month | Realtime messages / month (10% online) | Push / month (3 a day) |
|---|---|---|---|
| 100 | about 0.7 million | about 15 thousand | about 9 thousand |
| 1,000 | about 6.7 million | about 150 thousand | about 90 thousand |
| 10,000 | about 67 million | about 1.5 million | about 0.9 million |
| 100,000 | about 670 million | about 15 million | about 9 million |

Opportunity data grows by roughly 20 MB a month regardless of students. The
background check dominates requests; moving those students to Firebase push
removes most of it. Compare these figures with the current Supabase, GitHub
and Firebase pricing pages before choosing plans: provider limits were not
re-checked for this document.
