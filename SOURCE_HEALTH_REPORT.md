# Source health report

## How to produce a current report

- In the app: Profile, Admin, Overview (alerts, coverage, availability) and
  Sources (health, 7-day availability, last success, permission notes).
- From CI: every push to `feat/realtime-opportunity-engine` runs
  `backend/deploy/diagnose_feed.py` read-only against production and staging
  (per-category totals and visible items, 24-hour health per source, feed
  function grants). It never prints addresses or row contents.

Health comes from the collector's own run log: healthy (last run ok),
degraded (1-2 failures since the last success), failing (3+), unknown.

## Observed 2026-12-22

Production (before this branch; 15 sources, hourly):

| Category | Items | Visible |
|---|---|---|
| Hackathon | 31 | 31 |
| Contest | 28 | 28 |
| Research | 3,106 | 3,106 |
| News | 232 | 232 |
| Quiz, internship, workshop, conference, scholarship | 0 | 0 |

All feed functions: callable by signed-in students, refused to anonymous
callers. Every run reported "0 new" because updates were discarded (fixed on
this branch).

Staging before this branch: 0 items in every category, no collector run ever
recorded. That is why the staging app was empty.

Staging after the first refresh with this branch (35 sources, all ok,
664 found, 633 new, 0 failures):

| Category | Items |
|---|---|
| Internship | 164 (14 employer boards) |
| News | 270 |
| Research | 169 |
| Hackathon | 18 |
| Contest | 12 |
| Quiz, workshop, conference, scholarship | 0 (no permitted source; awaiting permission or organizers) |

## Observed 2026-12-22, with the new sources

Staging, run 51092875534 (42 sources: 672 found, 156 new, 9 answered "not
modified", 1 failed):

| Category | Items | Sources |
|---|---|---|
| Internship | 177 | 18 employer boards (Greenhouse, Lever, Ashby) |
| Conference | 141 | ccf-deadlines 107, confs.tech 34 distinct |
| News | 272 | 10 feeds |
| Research | 169 | arXiv x8 |
| Hackathon | 18 | Devpost, HackerEarth |
| Contest | 12 | Codeforces, HackerEarth |
| Quiz, workshop, scholarship | 0 | AICTE notices failed: 403 Forbidden to GitHub's runner |

AICTE answers 403 to GitHub's servers (outside India) and 200 from India;
see REALTIME_ENGINE_SETUP.md, "Running collection continuously". It shows as
failing in Admin until collection also runs in India; the circuit breaker
limits retries to one every 6 hours after five failures.

