# Source integrations

Branch `feat/realtime-opportunity-engine`. Every row was checked live on
2026-12-22 from the development PC. "Connected and tested" means a collector
exists in `backend/app/collectors/sources.py`, its endpoint answered, and a dry
run produced real items. Nothing in this table is scraped from web pages.

The registry table `public.sp_sources` holds the same list (coded collectors
enabled; candidates disabled with the reason). Administrators change
`enabled` / `permission_status` in the Supabase dashboard; a schema re-apply
never overwrites those two columns.

## Connected and tested

| Category | Source | Access | Notes |
|---|---|---|---|
| Hackathons | Devpost | Public listing API used by devpost.com | Existing collector |
| Hackathons, contests | HackerEarth | Endpoint used by HackerEarth's browser extension | Existing collector. Undocumented; review terms before commercial launch |
| Contests | Codeforces | Official API (`/api/contest.list`) | Existing collector |
| Research | arXiv (8 categories) | Official API | Attribution line stored in the registry |
| News | MIT News, NASA, ScienceDaily, GitHub Blog | RSS | Existing |
| News | AWS What's New, Google Developers Blog, Android Developers Blog, NVIDIA Developer Blog, OpenAI News, Microsoft DevBlogs | Publisher RSS/Atom | New. Titles, short summaries and links only |
| Internships | Greenhouse Job Board API: Rubrik, Stripe, Databricks, Cloudflare, Figma, Coinbase, Robinhood, Airbnb, MongoDB, Datadog, Scale AI | Employer-published public API, no key | New. Only internship postings kept; links go to the employer's own posting |
| Internships | Lever Postings API: Paytm, Zeta, Palantir | Employer-published public API, no key | New. Paytm, Zeta (and Rubrik on Greenhouse) list India roles |

Dry run (no database): Rubrik 8, Stripe 15, Paytm 9 internships; AWS 40,
Android 20, OpenAI 40 news items; all links on the source's own site.

Before a commercial launch, read each employer's and publisher's terms for
aggregation; these are public APIs and feeds, but their terms were not
reviewed line by line here.

## Implemented but awaiting credentials

| Source | Category | Why |
|---|---|---|
| Kaggle competitions | Contests | Official API needs an account API key (answered 401) |

## Awaiting publisher permission (no documented API or feed found)

Devfolio, Major League Hacking, Unstop, Smart India Hackathon (hackathons);
CodeChef (only an undocumented internal endpoint answers), LeetCode, AtCoder
(contests); MyGov Quiz (quizzes, tested RSS address 404); AICTE Internship
Portal (internships); National Scholarship Portal, UGC (scholarships); Google
Developer Groups events (endpoint answers but undocumented); ACM conferences.

## Temporarily unavailable

| Source | Result |
|---|---|
| WikiCFP calls for papers | Connection timeout |
| IEEE vTools events | No feed at the tested address (404) |
| ISRO news feed | 404 |

## Not yet checked

HackerRank, Google/Microsoft/IBM/Infosys/TCS career sites (most use Workday or
their own portals, which have no public posting API), Crossref and OpenAlex
(open APIs; research is already covered by arXiv), PubMed, Semantic Scholar,
university event calendars, IEEE/ACM student chapters, state scholarship
portals. Add each only after confirming an official API or feed.

## Direct publishing (fastest path)

Verified organizations publish, update, close, cancel or postpone their own
opportunities through the signed `publisher-webhook` (see
REALTIME_ENGINE_SETUP.md for the API). Tested end to end on staging. No real
organization is connected yet: they request verification from the app
(Profile, Publish as an organization) and an admin approves.

Students can suggest opportunities (Profile, Suggest an opportunity, or the
empty-category screen); they are published only after admin review, marked
as community suggestions.

## WebSub

A WebSub receiver is deployed on staging. None of the 10 connected feeds
advertises a hub (checked 2026-12-22), so no source uses it yet. A publisher
that adds a hub can be subscribed with
`python -m app.cli websub-subscribe <source> <hub> https://<project>.supabase.co`.

## Categories today

| Category | Live sources | Status in the app |
|---|---|---|
| Hackathon | Devpost, HackerEarth | Listings |
| Contest | Codeforces, HackerEarth | Listings |
| Research | arXiv x8 | Listings |
| News | 10 feeds | Listings |
| Internship | 14 employer boards | Listings (new) |
| Quiz, workshop, conference, scholarship | none | "No source connected yet; some awaiting permission" from the backend |
