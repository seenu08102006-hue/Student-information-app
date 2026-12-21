# My Goals — Phase 1
Profile → My Goals. Template-only, no API keys, no AI services, no paid service or payment gateway.
The RoadmapGenerator interface and TemplateRoadmapGenerator implementation are in
supabase/functions/_shared/ai/roadmap.ts (legacy directory name). The Edge function
always uses the deterministic generator, even if a legacy client sends use_ai=true.
The previous assistant endpoint is explicitly retired. Historical AI database tables
are retained to avoid deleting previous records; the UI exposes no AI actions.

A student chooses one domain, objective, skill level, start date, 4–365 days,
weekday/weekend time, rest days and optional reminder. The roadmap combines
predefined modules or manually supplied course curriculum (excluding completed
modules), groups topics when time is limited, and allocates all days immediately.
Short plans are not guarantees of mastery. Free recommendations come only from
the manually curated resource catalogue (verified official publisher links, matching
language/domain); missing matches are never fabricated. Personal HTTPS links, course
notes and private PDF/PNG/JPEG attachments can be managed separately.

Draft preview/approval, day access, progress, notes, timers, reminders, analytics,
adjusted scheduling, account-scoped history, and goal deletion remain intact.
Authoritative storage and ownership checks are Supabase; offline cache is read-only.
Legacy historical AI data remains exportable as part of private learning data.

## Validation and deployment
- Run Node roadmap tests and Flutter analyze/test. Staging builds release APKs per ABI.
- Run database regression tests and verify anonymous requests fail.
- Confirm registration with server-enforced OTP, two distinct accounts, create/approve,
  every day accessible, progress/timer, notes/resources/files, reschedule, reminders,
  export and delete. Verify no user can access another user's data.
- Before production, obtain explicit owner approval, deploy schema and template
  function before publishing the signed app. Keep the production app ID/signing key.
- No external AI deployment, recommendations, quiz, course analysis or payment
  integration until Phase 2 receives separate approval.
