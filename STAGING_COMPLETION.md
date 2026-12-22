# StudentSphere staging completion

Current development branch: `feat/personal-ai-assistant`. This procedure is only
for the existing free staging project `kgnbwbhbzekguccyerdl`. It leaves
production, the production updater/signing keys, live payments and hosted AI
unchanged. The mock provider is a deterministic fixture, not a real AI model.

## 1. Repair email delivery privately

The Supabase Auth log returned SMTP 535 / 5.7.8, meaning the SMTP server
rejected its credentials. An APK change cannot fix a rejected SMTP login.
Do not turn off email verification or bypass OTP.

1. Open [Brevo SMTP keys](https://app.brevo.com/settings/keys/smtp).
   Confirm transactional sending is active. Generate a new SMTP key if the old
   key is missing, disabled or incorrect. Supabase's SMTP password is the
   **SMTP key**, not a Brevo API key, Gmail password, or database password.
   Copy Brevo's exact SMTP login (which may differ from your sender email).
   **Test the pair first, on your own PC** (nothing goes through chat):
   `python supabase/check_smtp.py` asks for the host, port, SMTP login and the
   key (hidden), says whether Brevo accepts them, and can send one test email.
   Only paste into Supabase a pair that prints `OK`.
2. Open [staging SMTP settings](https://supabase.com/dashboard/project/kgnbwbhbzekguccyerdl/auth/smtp).
   Use host `smtp-relay.brevo.com`, port `587`, the exact SMTP login as
   username, the active SMTP key as password, and the verified sender email
   and sender name StudentSphere. Save. Keep keys private; never paste them
   into chat, repository files or APK code. Verify the sender and its
   sending-domain authentication in Brevo.
3. In [Email templates](https://supabase.com/dashboard/project/kgnbwbhbzekguccyerdl/auth/templates)
   set Confirm sign up, Magic link/OTP and Reset password to display a code
   rather than a localhost confirmation link. The HTML body can be:
   `<p>Your StudentSphere verification code is <strong>{{ .Token }}</strong>.</p><p>It expires in 5 minutes. If you did not request this, ignore the message.</p>`
   Use the appropriate subject for each template. Do not use the confirmation
   URL in a code-only template.
4. In [Email provider settings](https://supabase.com/dashboard/project/kgnbwbhbzekguccyerdl/auth/providers),
   leave email confirmation and email OTP enabled. Set email OTP expiry 300
   seconds, six digits and minimum resend interval 60 seconds. The server's
   expiration is authoritative; a UI countdown alone is not sufficient.
   Configure a verified application redirect separately if using links;
   code-only signup/recovery does not require localhost.
5. On the **staging** APK, register a disposable email you control, receive
   the code, enter it within 5 minutes, and sign in. On another disposable
   signup, confirm a code older than 5 minutes fails. Verify resend and
   password recovery, including invalid/reused codes. Never send your code
   or password to another person. If 535 persists, check Brevo transactional
   logs and account status, then replace the SMTP key and retry once;
   do not disable security checks to make signup succeed.

References: [Brevo SMTP troubleshooting](https://help.brevo.com/hc/en-us/articles/115000188150-Troubleshooting-Issues-with-Brevo-SMTP),
[Supabase SMTP](https://supabase.com/docs/guides/auth/auth-smtp),
[Email OTP](https://supabase.com/docs/guides/auth/auth-email-passwordless).

## 2. Staging deployment readiness

Rotate the staging database password and personal access token previously
shared in chat. Revoke the old token and replace the existing GitHub Actions
secrets `STAGING_DATABASE_URL` and `STAGING_SUPABASE_ACCESS_TOKEN`. Use the
same staging session pooler host/port, replace the password with its
percent-encoded value, keep `?sslmode=require` or `?sslmode=verify-full`.
The deploy script forces hostname-verifying TLS independently. Use only the
project-scoped staging token with needed Edge deployment/secret permissions.

[GitHub secrets](https://github.com/seenu08102006-hue/Student-information-app/settings/secrets/actions)
and [repository variables](https://github.com/seenu08102006-hue/Student-information-app/settings/variables/actions).

Existing variables remain `STAGING_ENABLED=true`, `STAGING_PROJECT_REF`,
`STAGING_SUPABASE_URL`, `STAGING_SUPABASE_ANON_KEY`, and production
`SUPABASE_URL`. Never insert service or secret keys in variables. Obtain an
existing **disposable, confirmed** staging test user's UUID from
[Auth Users](https://supabase.com/dashboard/project/kgnbwbhbzekguccyerdl/auth/users).
Set repository variable `STAGING_AI_TEST_USER` to that UUID, or leave absent
to deploy with the assistant disabled. No real student data or main account.

After credential rotation and verification that no subscription checkout/test
is running in this project, set `STAGING_AI_READY=true`. The deployment
workflow runs on a subsequent push to `feat/personal-ai-assistant`. GitHub
may not offer Run workflow for a workflow not on the default branch; do not
merge to main to get that button. Notify the maintainer to trigger a fresh
branch-only push. The guard-test job runs on every branch push regardless,
but the live deploy job is skipped unless both opt-in variables are true.
Set readiness back to false after deployment to prevent unplanned redeploys.

The job validates the exact project, staging public API key and session
pooler, refuses any existing checkout/test mode/purchase records, applies
only the six additive subscription/AI migrations on top of Phase 1 and
verifies RLS and function grants. It never reapplies the base schema, changes
existing student goals, deploys billing functions or sends payments. It
deploys the versioned assistant in zero-budget, hosted-provider-disabled
mock mode, checks anonymous and invalid-token calls fail, then enables only
the named disposable account. This workflow does not create or confirm an
account or accept consent on behalf of a user. Do not run the older
`staging-goals.yml` after the AI migration, because it can reapply old SQL.

## 3. Device tests and release holds

Use the optimized staging APK already built on the personal AI branch.
Log in with the selected disposable account; Home or Profile should show AI.
Review consent, use synthetic questions only, test a general question and
quiz; verify responses are marked TEST FIXTURE. Test the second,
non-allowlisted account cannot see AI or read another account's goals or
messages, and verify deletion, restart and reconnect. Record the actual
results. Hosted AI requires explicit budget/model/key approval and real
quality/cost/privacy tests; fixture success is not actual model success.
Subscription checkout requires the Play Console license test and
server-side verification configuration in SUBSCRIPTION_SETUP.md.

Production release must remain blocked until SMTP, cross-account checks,
real model pilot, Play purchase tests (if checkout is shipped), privacy
review and original signing certificate checks pass, and the owner
explicitly authorizes a release. No changes go directly to main.

Emergency fixture stop: in staging SQL Editor set `assistant_v2_enabled`
to JSON false; in staging Edge secrets set `AI_ENABLED=false`; in GitHub
set `STAGING_AI_READY=false`. No goal data or existing payment history
should be deleted. SQL permission checks are not physical device tests.

## Self-updating staging app

The staging app (**StudentSphere Staging**, package `...studentpulse.staging`)
can update itself, separately from the public app:

- Each push to `feat/personal-ai-assistant` builds a **signed universal APK**
  and publishes it as the rolling GitHub **pre-release** `staging-latest`
  (job `publish-staging` in `.github/workflows/personal-ai.yml`). A
  pre-release is never "latest", so the public update channel is untouched.
- The staging app follows only that release (`UPDATE_CHANNEL=staging`).
  **Profile → Check for updates** offers the newest staging build; "Update now"
  downloads it and Android installs it over the old one. The public app
  rejects staging downloads and the staging app rejects public ones.
- The build number is `10000 + run number`, always above earlier staging builds.

One-time setup (on your PC; secrets never pass through chat):

1. `powershell -ExecutionPolicy Bypass -File mobile_app\staging_key_setup.ps1`
   creates a staging signing key (not the production key), saves it with a
   recovery file in `%USERPROFILE%\StudentSphereStagingKey`, and with your
   signed-in `gh` sets the repository secrets `STAGING_ANDROID_*` and the
   variable `STAGING_CERT_SHA256`. It refuses to replace an existing key.
   **Back up that folder.** Without the key no later staging update installs.
2. Push. Until the secrets exist, `publish-staging` skips itself with a notice.
3. Install the first `staging-latest` APK once. A staging app installed earlier
   from a CI artifact is signed with a different key: uninstall it first (only
   test data on that phone is lost; accounts live in Supabase). After this,
   updates install over it.

The job refuses to publish if the APK has the wrong package id or is signed
with a key other than `STAGING_CERT_SHA256`.
