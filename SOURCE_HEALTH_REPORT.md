# Source health report

## How to produce a current report

Health is computed in the database from the collector's own run log
(`collector_runs`) by `public.sp_sources_refresh_health()`, which every
collection run calls. Healthy = last run succeeded; degraded = 1-2 failures
since the last success; failing = 3 or more; unknown = never ran.

A read-only report for both databases runs on every push to
`feat/realtime-opportunity-engine` (job "feed-diagnosis" in
`.github/workflows/realtime-engine.yml`, script `backend/deploy/diagnose_feed.py`).
It prints per-category totals and visible counts, collector health per source
for the last 24 hours, and whether each feed RPC is callable by signed-in
students and blocked for anonymous callers. It never prints addresses or row
contents.

## Last observed state (2026-12-22)

Production (hourly `collect.yml`, run log of the latest run):

```
15 sources: 330 found, 0 new, 0 returned nothing
devpost 18, hackerearth 4, codeforces 8, arxiv x8 25 each,
mit_news_tech 40, sciencedaily_computers 40, nasa_breaking 10, github_blog 10
```

"0 new" on every run was a symptom: ingestion skipped any item it had seen,
so changed deadlines and prizes were never stored. Fixed on this branch
(update detection).

Staging: no workflow had ever collected into the staging database, so the
staging app showed every category empty. The gated `staging-refresh` job fixes
this once enabled (see REALTIME_ENGINE_SETUP.md).

New sources, dry run only (no database writes): see SOURCE_INTEGRATIONS.md.
A database health report for them exists only after the staging refresh runs.
