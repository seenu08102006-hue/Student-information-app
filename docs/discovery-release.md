# Discovery, information and personalization release checklist

## Design
Preserve the supplied StudentSphere logo, Plus Jakarta Sans and the original navy / purple palette. Use white cards, quiet borders, tinted category accents, search and a filter sheet. Prioritize hierarchy and readable spacing rather than glass effects. Inspiration: [UI UX Pro Max](https://skills.tenten.co/en/docs/skills-atlas-nextlevelbuilder-ui-ux-pro-max), [Flutter UI/UX](https://github.com/ajianaz/skills-collection/blob/main/skills/flutter-ui-ux/SKILL.md), [Flutter accessibility](https://docs.flutter.dev/ui/accessibility).

## Changes
- Explore combines search, category, domain, participation mode and publication/discovery date. Dates use local calendar days converted to UTC with an exclusive upper bound. Hybrid is explicit, unknown modes are not guessed. Dedicated category views use the same paginated Explore surface.
- New additive RPCs `sp_events_filtered` and `sp_saved_filtered` keep old APK signatures working. Deploy schema before releasing new APK.
- News/research use specialized cards; detail offers source, share and bookmark; only HTTPS source links are actionable.
- Saved filters run server-side, not on the first page only. Notification groups suppress duplicate entries, and profile setting rows wrap.
- Increased contrast for muted text, larger chip rails and bookmark targets, and retry-safe list pagination.

## Verification / release gates
- [ ] Verify live category/mode counts using Supabase SQL editor: `select category, mode, count(*) from public.events group by 1,2 order by 1,2;`
- [ ] Run Flutter analyzer, all widgets and API tests, and capture screens at 320/360/412 dp with 130% text.
- [ ] Real PostgreSQL tests (new RPC access, compatibility, filters).
- [ ] Confirm signing key remains unchanged; test update on physical phone.
- [ ] Live test account registration with email code, reset and profile reload; test filtering, saving, sharing and notifications.
- [ ] TalkBack, contrast, offline recovery and low-end device performance.
- [ ] Owner approves push. Apply Supabase schema before signed APK reaches users.
- [ ] No production changes to old laptop scheduled task / cloudflared without owner approval.

## Collection health
A successful cron execution alone does not establish GitHub accepted the HTTP request. Inspect both the job run status and HTTP responses, plus actual GitHub Collect success. Set a token rotation reminder using the real expiry date from GitHub; never put the credential in this repo. See Supabase README for owner-only queries.

## Unreleased optional integrations
Source agreements and availability for internships/quizzes/scholarships; Firebase project and device tests; subscription provider merchant onboarding and verified webhook; live owner-only management portal; team finder/organizer portal; semantic search. None should be presented as live without tested production integrations.


## Verification performed in the handoff continuation
- Python suite: 120 passed, 33 skipped (the real PostgreSQL schema suite needs a local socket unavailable here).
- Embedded PGlite PostgreSQL: applied the Alembic migration SQL and Supabase schema twice; checked combined filters, the old RPCs, user isolation and anonymous denial. Passed. This is not a live Supabase test or the native PostgreSQL CI suite.
- Dart formatter parsed the changed Dart files; full Flutter analyzer / widget tests require successful package resolution. Do not publish until CI is green.
- GitHub history checked read-only: the latest five Collect runs seen on 21 December 2026 (03:37–07:37 UTC) succeeded.
- UI design board is conceptual and contains explicitly labeled sample content, not a capture of the APK.
