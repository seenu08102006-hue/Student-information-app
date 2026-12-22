# Source integrations

Branch `feat/realtime-opportunity-engine`. Every row was checked live on
2026-12-22 or 2026-12-23 from the development PC. "Connected and tested" means a collector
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
| Internships | Ashby Job Postings API: Notion, Ramp, Perplexity, Replit | Employer-published public API, no key | New. Internships only; the separate apply link is kept; stipend shown only when the employer publishes it |
| Conferences | ccf-deadlines (github.com/ccfddl/ccf-deadlines, MIT) | Open dataset, one archive a day with ETag | New. Academic calls for papers with a future deadline (107 on 2026-12-23); deadlines converted from AoE/UTC offsets/PT; field and CCF/CORE rankings shown |
| Conferences | confs.tech (github.com/tech-conferences/conference-data, MIT) | Open dataset, one archive a day with ETag | New. Developer conferences this year and next that are online or in India (56); open calls for talks shown |
| Quizzes, scholarships, workshops, hackathons, contests, internships | AICTE notices (aicte.gov.in/rss.xml) | Official RSS | New. Only notices that are plainly student opportunities; approvals, norms and faculty programmes are dropped. A notice matching several kinds goes to the admin category check. Answers 403 to GitHub's servers outside India (seen 2026-12-22), 200 from India: collected only when collection runs in India |

Dry run (no database): Rubrik 8, Stripe 15, Paytm 9 internships; AWS 40,
Android 20, OpenAI 40 news items; all links on the source's own site.
2026-12-23: Ashby Notion 4, Ramp 5, Perplexity 3, Replit 1 internships;
ccf-deadlines 107 and confs.tech 56 conferences; AICTE 2 student notices
(one quiz, one workshop) out of 10.

The two conference datasets list other organizers' events. Their items are
never marked verified: the detail screen says "Listed by the open ... dataset;
the link goes to the conference's own site", and the button reads "View
official details", not "Register".

More employer boards can be added without code in `backend/sources.json`:
`{"type": "greenhouse" | "lever" | "ashby" | "smartrecruiters", "board":
"<id>", "company": "<name>", "domain": "<careers domain>"}`. Only these four
public posting APIs are accepted; ids are validated. The SmartRecruiters
adapter has no default boards: the boards tested (Bosch, Sixt, Continental)
had internships, none in India.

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
(contests); AICTE Internship Portal (internships); National Scholarship
Portal, UGC (scholarships; no feed found); Google Developer Groups events
(endpoint answers but undocumented); ACM conferences.

## Not supported (terms)

| Source | Why |
|---|---|
| MyGov Quiz | No feed, and its terms say quizzes are accessed only through the MyGov platform |

## Temporarily unavailable

| Source | Result |
|---|---|
| WikiCFP calls for papers | Connection timeout |
| IEEE vTools events | No feed at the tested address (404) |
| ISRO news feed | 404 |
| PIB press releases | The RSS address serves Hindi releases only, whatever language is asked for |
| Topcoder challenges | The public challenges API answered 404 |

Also checked and not used: ai-deadlines (dataset no longer updated; latest
deadlines in 2025), Stanford events calendar (no workshop-like virtual
events), Kontests (404).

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

| Category | Live sources | Expect |
|---|---|---|
| Hackathon | Devpost, HackerEarth, AICTE notices | Listings |
| Contest | Codeforces, HackerEarth, AICTE notices | Listings |
| Research | arXiv x8 | Listings |
| News | 10 feeds | Listings |
| Internship | 18 employer boards (Greenhouse, Lever, Ashby), AICTE notices | Listings |
| Conference | ccf-deadlines, confs.tech | Listings (new) |
| Quiz, scholarship, workshop | AICTE notices | Only when collection runs in India (AICTE refuses GitHub's servers) and AICTE posts such a notice, so often empty for days. Students can tap "Notify me when available"; organizers and reviewed suggestions also fill them |

Every category now has at least one live source, so the app no longer says
"no source connected" anywhere; an empty category says its sources have
nothing current, with the time of the last check.

## Same item from several sources

An item another source already lists (same category, the same title words,
at least three, and a deadline or start within two days) is kept once; the
other source's link is shown on the detail screen as "Also on ...". The
rule is strict on purpose: a wrong merge would hide an opportunity, a
missed one only shows a duplicate. Matching happens during collection: a
collected copy of an organizer's own item joins it, while an organizer item
published after a collected copy stays a separate listing.
