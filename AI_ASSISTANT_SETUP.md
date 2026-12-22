# StudentSphere AI — isolated Phase 2 development

Branch: `feat/personal-ai-assistant`, based on `feat/subscriptions`. The old
`goal-assistant` endpoint remains retired. Standard template generation, billing,
collector, package IDs and production signing/release workflows are unchanged.
No hosted provider credentials, payment changes, new paid services or production
deployments are included.

## Architecture

- Flutter: one account-scoped assistant screen, contextual entry points, paginated
  history, saved answers, feedback, explicit privacy and memory controls, quiz
  UI, draft roadmap preview, app-scoped light/dark theme.
- `ai-assistant-v2` authenticates the Supabase access token through Auth, validates
  bounded JSON, then calls service-role-only RPCs. Chat/history management uses
  JWT-bound RPCs; there is no client access to private tables or answer keys.
- `sp_assistant_reserve` atomically reserves quota and conservative spending under
  a transaction advisory lock. A UUID plus payload fingerprint is idempotent;
  another concurrent request is rejected. Request and usage metadata remain
  when content is deleted; account deletion cascades private data. The global
  cost ledger has no user identity. A dispatched attempt counts against quota,
  including uncertain provider failures or cancellation, preventing abuse.
- `ContextBuilder` sends selected day/task, a bounded progress snapshot, course
  curriculum, up to eight recent snippets, an extractive summary of older questions, and optional manually approved memory.
  Today is calculated in UTC. No profile name, email, account/token information,
  private attachments or whole roadmap is sent. Redaction is best effort:
  never place secrets or confidential material in questions. History off means
  independent questions, not server-persisted messages; the current thread
  identifier is retained temporarily until a new thread is created or deleted.
- Public references use the existing curated-resource table and verified events,
  FTS/keywords/domain/level/language rank, HTTPS links resolved from the database,
  no model URL or image loading. Research and news use recorded summaries/metadata,
  not remote article contents. Expired events are excluded from active matching;
  when explicitly selected, the recorded deadline is shown.
- `AIRoadmapGenerator` augments the template phases with validated distinct
  practice suggestions, then uses the existing deterministic scheduler. No
  active, paused or completed goal can be replaced. An unapproved draft must
  exist, and preview/explicit apply validates the original draft fingerprint.
  After application the student still must approve the goal in My Goals.
- Quiz correct indices and explanations are stored only in a private table;
  the client receives questions, choices and quiz ID. Supports multiple-choice,
  true/false, conceptual and coding-output objective questions. Grading is one-shot,
  repeat submissions return the original grade.
- External requests have fixed provider endpoints, no AI tools/actions, no
  arbitrary code execution, no cross-provider fallback, hard response/input
  bounds, timeouts and an isolate-local circuit breaker. There is no external
  AI call when opening the app.

## Server secrets and settings (not Flutter or GitHub source)

The Edge runtime provides `SUPABASE_URL`, `SUPABASE_ANON_KEY`,
`SUPABASE_SERVICE_ROLE_KEY`. Never transmit the service role key to the app.
Set these via Supabase Edge Function secrets or local environment file excluded
from git. Keep the flags **false/unset** until staging checks are complete.

| Variable | Example / purpose |
|---|---|
| AI_ENABLED | false (required true for any model execution) |
| AI_PROVIDER | openai, mock, ollama |
| AI_MODEL | operator-approved model ID, e.g. gpt-5.4-mini |
| AI_COMPLEX_MODEL | optional approved model for quiz/course/roadmap/research |
| AI_ALLOWED_MODELS | comma-separated server allowlist |
| AI_MAX_INPUT_TOKENS | 16000; conservative UTF-8 byte bound + envelope |
| AI_MAX_OUTPUT_TOKENS | 1200 |
| AI_REQUEST_TIMEOUT | 12000 milliseconds (1000–15000 accepted) |
| AI_DAILY_BUDGET | integer micro-USD, 0 = no hosted AI |
| AI_MONTHLY_BUDGET | integer micro-USD, 0 = no hosted AI |
| AI_MODEL_PRICES | JSON mapping approved model to input/output USD per million tokens |
| AI_DEVELOPMENT | false for hosted provider |
| AI_LOCAL_TEST_ONLY | true only in isolated synthetic-fixture environment |
| AI_HOSTED_APPROVED | false; must be explicitly approved before hosted provider use |
| OPENAI_API_KEY | secret, only after owner creates a project API key |

Model names and prices must be reviewed against official docs before enabling:
https://developers.openai.com/api/docs/models/gpt-5.4-mini and
https://developers.openai.com/api/docs/pricing. GPT-5.4 mini was listed at
$0.75 input / $4.50 output per million tokens when checked on 2026-12-22.
Example price map: `{"gpt-5.4-mini":{"input":0.75,"output":4.5}}`.
At 16,000 input/1,200 output reserve limits this is $0.0174 per attempt, or
$2.61 for 150 maximum-sized attempts. An illustrative 1,500 input/500 output
actual request costs $0.003375. **These are estimates, not measured live usage**.
Thirty such messages/day for 30 days would be roughly $3.04 per Pro student,
before other features, which may exceed the ₹79 subscription revenue. Start
with lower measured limits, strict caps and a small pilot. Provider token
usage is recorded on successful responses; failures keep the conservative
cost reservation. No API tokens were purchased or consumed in CI.

OpenAI `store:false` is not zero retention: see
https://developers.openai.com/api/docs/guides/your-data. Hosted users must
explicitly confirm age 18+ and provider consent. Self-attestation is not
verified age; owner must review privacy/age policy before production launch.
Gemini's current API terms restrict applications likely to be accessed by
minors (https://ai.google.dev/gemini-api/terms); the Gemini synthetic fixture
adapter is intentionally not reachable through the student endpoint. Ollama
uses fixed local Docker host and requires isolated development/test flags.
Mock returns deterministic fixture answers marked TEST FIXTURE, not real AI.

## Local testing (no charges)

```sh
node --experimental-strip-types --test supabase/functions/tests/*_test.ts
deno check supabase/functions/ai-assistant-v2/index.ts
cd mobile_app && flutter pub get && flutter analyze && flutter test
```

Database regression: run existing backend pytest with `SUPABASE_TEST_PG_URL`
pointing to a disposable Postgres instance, never to a live database.
`.github/workflows/personal-ai.yml` builds a staging-only debug APK and
checks Node, Deno and Flutter; backend.yml tests SQL setup and all migrations.
CI never deploys functions or sends requests to an actual AI provider.

## Isolated staging deployment

Prefer the guarded branch-only `personal-ai-staging.yml` workflow documented
in [STAGING_COMPLETION.md](STAGING_COMPLETION.md). It requires rotated
credentials and explicit staging readiness, checks SQL privileges before
enabling a zero-cost fixture, and refuses existing subscription tests.
The following manual steps remain a reference for separate disposable projects.

1. Verify Supabase dashboard project reference matches staging, **not**
   production. Rotate any credentials previously pasted in chat. Use a fresh
   disposable test account, not a real student's account.
2. Apply the existing schema and **all** migrations in order, including
   `202612220006_personal_ai.sql`. The migration is repeatable and leaves AI
   disabled. Avoid applying an older branch's collector/setup to that DB.
3. Deploy only the versioned function to the staging project:
   `supabase functions deploy ai-assistant-v2 --project-ref STAGING_PROJECT_REF`.
   Use the Supabase CLI with a project-scoped access token; keep JWT
   verification or use the explicit server verification in code if the gateway
   requires non-legacy key support. Do not deploy the retired assistant.
4. For isolated mock mode set runtime AI_ENABLED=true, AI_PROVIDER=mock,
   AI_DEVELOPMENT=true, AI_LOCAL_TEST_ONLY=true, and budgets to 0. Then as
   database owner, use the test user's actual UUID in a private SQL session:
   ```sql
   update sp_settings set value='true' where key in ('assistant_v2_enabled','assistant_v2_development');
   update sp_settings set value='"mock"' where key='assistant_v2_provider';
   insert into sp_assistant_test_users(user_id) values ('TEST_USER_UUID') on conflict do nothing;
   update sp_feature_config set enabled=true where feature in
     ('ai_assistant','ai_goal_generation','ai_quiz_generation','ai_course_analysis','ai_practice_generation',
      'ai_skill_gap_analysis','ai_research_summary','ai_news_summary','ai_opportunity_matching','ai_career_recommendations');
   ```
   Use a real UUID replacement, **not** the placeholder. Development mode
   requires the SQL allowlist as well as runtime flags. Non-allowlisted
   accounts cannot see or invoke mock AI. Use a separate local project for
   Ollama; do not make development model endpoints publicly accessible.
5. After login, Home → StudentSphere AI. Review privacy, opt in to the
   configured provider, choose history and personalization separately.
   Use only synthetic questions. Enable memory explicitly to add preferences.
6. Verify general chat, Day 1 and Day 365, history, quiz grading, draft
   roadmap approval and deletion. Test a second account and non-allowlisted
   user, revoked consent, quota exhaustion, airplane mode, account
   deletion, and Goals with AI off. Verify email OTP separately; the
   known staging SMTP issue is outside this branch.
7. For hosted pilot, change configured provider to openai and require fresh
   explicit consent; remove mock allowlist when no longer needed. Set genuine
   project API key, official allowed model IDs/prices, positive conservative
   budgets and AI_HOSTED_APPROVED only after owner approval. Begin with a
   small allowlisted pilot (DB development flag can continue restricting
   accounts; runtime AI_DEVELOPMENT must be false for OpenAI).

## Entitlements

Subscription prices remain Free ₹0, Pro ₹79/month or ₹599/year. Assistant
5/30 messages per UTC day, roadmap 1/5 per UTC month, quizzes 2/20 per UTC
month, course analysis 0/5 per UTC month. Other implemented AI modes default
to Pro-only 10 per month, configurable in `sp_feature_config`. Every mode
requires its enabled/implemented status, current entitlement and privacy
consent. Quota remains account-scoped on reinstall and conversation deletion.
Future resume and mock-interview identifiers remain disabled and unimplemented.
No AI feature is enabled by migrations.

## Production release and rollback

Before production: resolve staging OTP, test real provider with a deliberately
limited budget, measure quality/cost, verify privacy notice, age eligibility,
retention and incident response, review security independently, complete
subscription Play test, obtain owner approval, then apply migrations and
deploy versioned function before signed production APK. Do not merge directly
to main or release from this development branch.

Emergency stop: set Edge `AI_ENABLED=false` and database settings
`assistant_v2_enabled=false`; set AI feature enabled flags false. This
preserves existing saved data, the standard Goals feature and subscription
billing. For rollback, retain additive tables and disable the new versioned
function; old apps ignore them. Never restore old assistant endpoint or drop
historical learning data. Use user-level deletion controls for content cleanup.

## Limitations / release holds

Non-streaming structured responses only; stop waiting cancels persistence
but cannot guarantee cancellation of provider charges. Conversation summaries are bounded extractive summaries of earlier user questions,
not model-generated summaries.
Explicit memory only. No file analysis, live web browsing, voice, resume
analysis, mock interviews, embeddings or arbitrary code execution. Quiz
supports two- and four-choice objective questions, not open-ended evaluation.
Roadmap enhancement is intentionally draft-only with deterministic scheduling
rather than arbitrary AI-generated tasks across 365 days. Public records may
be stale or sparse; source timestamps and links matter, and hosted model
quality and hallucination resistance require real testing. Device and
live provider tests remain pending. No claim of E2E encryption or zero
retention. No real payment, hosted API or production update was activated.
