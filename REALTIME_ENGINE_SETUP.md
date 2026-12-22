# Realtime opportunity engine: setup and status

Branch: `feat/realtime-opportunity-engine` (from `feat/personal-ai-assistant`).
Nothing here is deployed to production. Production keeps running the released
app (build 120) and the hourly collector from `main`.

## Status by phase

| Phase | Status |
|---|---|
| 1. Empty categories diagnosed and fixed | Done. Causes: (a) the app hard-coded "not connected" for internships, quizzes and scholarships; (b) the staging database never received collected data; (c) five categories have no permitted source. Empty states now come from the backend (`sp_category_status`) |
| 2. Source registry and health | Done. `public.sp_sources`, health from `collector_runs`, admin on/off respected by the collector |
| 3. New authorized sources | Partly. Internships (14 employer boards) and 6 official news feeds connected; quizzes, workshops, conferences and scholarships have no source with a documented API or feed (see SOURCE_INTEGRATIONS.md) |
| 4. Official links and actions | Done. Category buttons, closed registration, copy link, report broken link / incorrect info |
| 5. Updates, duplicates, lifecycle | Partly. Updates detected and applied to the same row; cross-source duplicates collapse by content hash. Lifecycle statuses (postponed, cancelled...) not built |
| 6. Realtime app updates | Not built |
| 7. Webhooks, WebSub, fast workers | Not built |
| 8. Server push notifications | Not built (the app's 15-minute background check still works) |
| 9. Admin dashboard, organizer publishing | Not built. The Supabase dashboard (table `sp_sources`, `sp_event_reports`) is the admin view for now |
| 10. Performance testing | Not possible until 6-8 exist; see REALTIME_PERFORMANCE_REPORT.md |

## What changed in the database (all additive)

| File | Adds |
|---|---|
| `backend/migrations/versions/20261223_b7c8d9e0f1a2_event_updates.py` | `events.version_hash`, `updated_at`, `last_verified_at`, index on (source, external_id) |
| `supabase/migrations/202612230001_source_registry.sql` | `sp_sources`, `sp_sources_refresh_health()`, `sp_category_status()` (signed-in only) |
| `supabase/migrations/202612230002_event_reports.sql` | `sp_event_reports`, `sp_report_event()` (signed-in only, 20 a day) |
| `supabase/schema.sql` | Event JSON gains optional `updated_at`, `last_verified_at` |

Older app builds ignore the new keys and never call the new functions. New
app builds tolerate a database without them (empty states fall back to neutral
wording).

## Deploy to staging (owner approval needed for each step)

1. Push the branch. The "Realtime engine checks" workflow runs the read-only
   diagnosis of both databases.
2. Set the repository variable `STAGING_ENGINE_READY` to `true`, then push or
   re-run. The `staging-refresh` job checks the database is the staging
   project, applies this branch's schema once (additive, keeps the assistant
   activation), collects real public data with `collect-once --skip-schema`,
   and prints the resulting counts.
3. Delete `STAGING_ENGINE_READY` again afterwards.

Staging is refreshed only when the job runs; there is no hourly staging
collection yet (GitHub only schedules workflows on `main`).

## Production rollout (later, with explicit approval)

Merge into `main` only after a staging walkthrough. The hourly production
collector applies `schema.sql` and the Alembic migrations on its next run; the
new Supabase migrations need `supabase/migrations` on `main`. A push of
`mobile_app/**` to `main` publishes an APK, so ship schema first, app second.

## Rollback

- Turn a source off: set `enabled = false` in `sp_sources` (the collector
  skips it on the next run).
- App: the previous release stays installable; no data is removed.
- Database: every change is additive; nothing needs dropping to roll back.
  The Alembic migration has a tested downgrade.

## Cost

Collection is shared: each source is fetched once per run for all students,
never per student. Today's load is about 35 sources once an hour (roughly
35 requests per hour plus one GitHub Actions run of 1-3 minutes). That does
not grow with the number of students. Per-student cost is database reads
(Supabase) and, later, push messages. Current provider free-tier limits were
not re-checked for this document (the documentation lookup tool was out of
credits); check Supabase, GitHub Actions and Firebase pricing pages before
estimating costs for 1,000+ active students.
