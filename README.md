# StudentSphere
Never miss an opportunity.

StudentSphere is an Android opportunity discovery app. The **live architecture** uses Supabase Auth (email verification code), PostgreSQL RPCs with row-level security, and GitHub Actions collection dispatched hourly by Supabase. No laptop or dedicated VM is needed.

```mermaid
flowchart LR
  S[Allowed sources] --> C[GitHub Actions collector]
  T[Supabase pg_cron] --> C
  C --> D[Supabase PostgreSQL]
  M[Flutter Android app] --> A[Supabase Auth]
  M -->|Authenticated RPC| D
  D -->|Periodic device checks| M
```

- [Supabase setup and hourly monitoring](supabase/README.md)
- [Android design system](mobile_app/DESIGN.md)
- [Discovery release checklist](docs/discovery-release.md)
- [Legacy FastAPI self-hosting reference](docs/legacy-fastapi.md) — not used by the current APK.

## Development
Use Flutter 3.47.9 (the version pinned in CI) and Python 3.12. From `mobile_app`, run `flutter pub get`, `flutter analyze`, and `flutter test`. For screenshots, set `SCREENSHOT_DIR` and run `flutter test test/ui_screens_test.dart`. From `backend`, install `requirements-dev.txt`, then run `python -m pytest`. The real PostgreSQL tests require `SUPABASE_TEST_PG_URL` or the disposable PostgreSQL runner.

The handoff reports 125 Android tests and 151 backend tests passed in the previous release; these are historical results, not results for current changes. No real student data belongs in fixtures.

## Current product boundaries
Hackathons, coding contests, research and tech news have collectors. Quizzes, internships and scholarships are empty until authorized sources are connected. Mobile background notifications are best-effort, not instant. Payments and Firebase push are not live in Supabase mode. Never store passwords or OTPs in app tables or administrative logs. Do not change the Android application ID or release signing key.

Do not publish an APK until the additive database RPCs have been deployed, all tests pass, and a signed-in device walkthrough succeeds. GitHub main-branch pushes that touch mobile files trigger automatic releases; obtain owner approval first.

Subscription development: see [SUBSCRIPTION_SETUP.md](SUBSCRIPTION_SETUP.md).
Commercial checkout stays disabled until Play Console configuration, verified
backend credentials, live lifecycle testing and owner approval.

### Personal AI assistant (isolated development)
See [AI_ASSISTANT_SETUP.md](AI_ASSISTANT_SETUP.md) for the versioned assistant,
privacy controls, quotas, mock tests, staging-only setup, release gates and rollback.
