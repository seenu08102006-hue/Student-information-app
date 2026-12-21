# My Goals and AI infrastructure — development review
The app remains Supabase + Flutter. Profile → My Goals. No new auth/server/payment
system. Goals use a private roadmap JSON document plus relational task progress,
sessions and personal resource records. A draft is previewed before activation.
One draft/active/paused goal per account; completed history is retained. No day locks.
The existing premium_until / sp_is_premium entitlement drives AI quotas.

## Local / staging
1. Use a separate Supabase project with the existing StudentSphere schema and
   collector migrations. The collector setup applies schema.sql, then sorted SQL
   files under supabase/migrations, in one transaction on every run. Do not install
   the goal migrations separately into an older production collector, which would
   revoke their authenticated RPC grants during its next run.
2. Apply through backend's supabase-setup command against staging, not production.
3. Serve the function with Supabase CLI locally (supabase functions serve generate-roadmap
   --env-file a-private-env-file). Start with AI_ENABLED=false; template plans work.
   With a local Supabase URL, AI_ENABLED=true, AI_DEVELOPMENT=true, AI_PROVIDER=mock,
   set sp_ai_feature_config.goal_planner.enabled=true; mock requests generate valid
   structured phases without paid tokens. The function verifies /auth/v1/user on
   every call; it uses service role only for specific internal RPC calls.
4. Build the existing Flutter app against staging's public URL and anon key.
   Never use real student data in CI. No live deployment has been performed.
5. Test preview/approve, day 365, task order, timer restart, reminder permission,
   deletion on two devices/accounts and the previous opportunity features.
6. For production, get explicit owner approval, deploy schema and functions before
   any APK, and verify grants on the subsequent collector run. Keep app signing
   and Android ID unchanged. Use production server secrets only; no secrets in Git.

## Provider and budget
OpenAI GPT-5.4 mini is supported by the Responses API; default disabled.
Set AI_PROVIDER=openai and AI_MODEL=gpt-5.4-mini only after appropriate privacy,
age assurance and safety review. Use a paid API key in secrets. AI_HOSTED_APPROVED
must be true, AI_ENABLED true, goal_planner enabled in database, and the account
must opt in and confirm adult eligibility. Set conservative per-call reservation
based on current token prices, maximum prompt and output, and both budget caps.
Review model availability and pricing before changing the server-side allowlist.
Gemini 3.1 Flash-Lite adapter is available only in isolated local development:
the Gemini API terms prohibit clients likely to be accessed by under-18 users.
Ollama is local development only; never expose a laptop service publicly.
Mock provider requires local development. Missing credentials, disabled features,
invalid response, quota exhausted or provider failure fall back to a template;
no cross-provider transfer. No real paid provider request has been tested.
Official docs: https://developers.openai.com/api/docs/models/gpt-5.4-mini ;
https://ai.google.dev/gemini-api/docs/models/gemini-3.1-flash-lite ;
https://ai.google.dev/gemini-api/terms ;
https://developers.openai.com/api/docs/guides/safety-checks/under-18-api-guidance .
Budget reservations survive account deletion in an aggregate, identity-free ledger.
Usage and cost estimates are dashboard-queryable in the Supabase owner console;
no conversation content is included in usage records. Atomic quota reservations
use PostgreSQL advisory transaction lock; retries use per-account idempotency keys.
Failed calls retain conservative budget reservations as provider billing may occur.

## Privacy and limits of this development increment
RLS enabled and client table grants revoked. Authenticated goal RPC ownership
comes from auth.uid(); service-only generation receives the verified Auth user.
Account deletion cascades; goal deletion cascades tasks, sessions and resources.
Encrypted device cache is cleared on logout/goal deletion; offline viewing works
with a cached signed-in account but edits require connectivity. Backup retention
depends on Supabase project settings. HTTPS only for resource links; links are
opened externally, never fetched using user cookies. Fallback resources are
manually verified official links; no generated URLs or fabricated prices.
Daily reminders are best-effort WorkManager checks in device local time, generic
lock-screen message; not exact alarms. No reminders for completed/paused goals.
Timer state is server persisted; Pomodoro alert runs while the dashboard is open.
Manual course curriculum can be entered and used as a private local template;
no PDF/image upload or paid platform scraping yet. No full paid course catalogue,
assistant, quiz, intelligent adaptation, cross-app opportunity matching, advanced
reports or live payment integration yet. Feature registry reserves names for
future use. No claim of end-to-end encryption or complete provider anonymity.
