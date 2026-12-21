# StudentSphere subscriptions — development handoff

**Do not merge to main, publish an APK, or enable real checkout yet.** This branch
is based on the tested template-only My Goals branch. No external AI service,
new paid infrastructure, or Razorpay/Stripe checkout is used by the Android app.
SMTP repair is a separate outstanding staging task.

## Current implementation
- Free and Pro, one active goal and one learning domain in both. All valid
  opportunity feed domains are free (technical request cap 256).
- Proposed Indian prices ₹79 monthly and ₹599 yearly (₹349/36.8% annual savings
  before any variations). These are setup targets, not authoritative in-app prices.
  App reads localized prices and calculates only comparable savings from Play.
- Existing premium_until stores legacy administrative grants only; effective
  entitlement is calculated from that grant OR a verified, acknowledged eligible
  Google subscription bounded by expiry and a 48-hour re-verification window.
  UI cache is account-scoped in Android secure storage and expires after 15 minutes;
  cached values are only UI hints, never server authorization. Existing authentication
  must still restore a valid account before the app can display that cache. Sensitive server RPCs always re-evaluate.
- Reports, advanced personalized deadline filters, saved opportunity tracking, one-way calendar export, independent notification preferences and configurable deadline reminders use
  private RPCs. Basic reports, personal data, study sessions and bookmarks stay
  free. Reminder delivery uses existing best-effort Android background polling.
- Google subscription product studentsphere_pro, monthly/yearly base plans, no
  offers/trials. The same-product plan-switch flow uses WITHOUT_PRORATION
  (new plan immediately, new price at next billing date). Play confirms charges.
- Encrypted purchase token (AES-256-GCM, random IV, hash as authenticated data)
  and SHA-256 unique token identifier. Opaque UUID binding is issued by server.
  Token ownership and linked replacements are atomic; stale checks cannot
  overwrite newer ones. A deleted account's ciphertext and personal association
  are removed; opaque hashes remain to prevent purchase replay. Billing event
  history is kept 365 days; terminal ciphertexts 90 days; deleted terminal
  hash tombstones 400 days. Remaining nonterminal tombstones are retained for
  replay prevention until terminal status can be established; review this policy
  before production. No token is returned to student APIs.
- Verify using subscriptionsv2.get, acknowledge using purchases.subscriptions.
  Android does not duplicate server acknowledgement. Pub/Sub notifications are
  authenticated by Google's signed OIDC token, expected audience, issuer,
  email, service-account subject and subscription path, then reverified.
- Future AI feature identifiers/limits seeded disabled and not shown. No calls
  to existing retired AI endpoint.
- Not implemented in this increment: continuous two-way calendar synchronization (one-way export is available),
  full revenue/proceeds dashboards, and offline cold-start authentication (existing
  login bootstrap requires network).
  Only implemented/enabled benefits appear. No ads are present.
- Test doubles exist in automated tests, not a callable mock-grant endpoint.
  Mock data never enters staging or production through an app request.

## Owner: Google Play Console (before any real charge)
1. Create/verify your Play Console developer account. If Google asks for a paid
   registration fee, stop until owner approves it. Configure any required identity,
   payments profile, tax/bank details and store disclosures privately.
2. Use a **separate test application** with ID
   com.studentpulse.studentpulse.staging. Do not change the production application
   ID (com.studentpulse.studentpulse) or its signing key. Create the corresponding
   Play app, upload an appropriately signed staging AAB to Internal testing, and
   invite tester Google accounts. Ensure the app is actually installed via the
   Play testing track. Verify production app-signing certificate compatibility
   before ever distributing an update through Play.
3. Under Monetize → Products → Subscriptions, confirm whether studentsphere_pro
   already exists. If not, create it. Create auto-renewing base plans monthly
   (one month, India ₹79) and yearly (one year, India ₹599). Configure countries
   and prices, grace period and account hold. No trial, discount offer, additional
   tiers or introductory offer. Verify actual prices in the test app. Set plan
   change billing behavior to charge at next billing date.
4. Under Settings → License testing, authorize only your test accounts and use
   Google's test payment methods, not production payments. Configure an internal
   testing track; follow any app review requirements in your Console.
5. Google Cloud: enable Google Play Android Developer API in the linked project.
   Create a dedicated service account. In Play Console grant that service
   account access to the **test app only**, with required subscription/order
   verification permissions (view financial data/orders; manage subscriptions
   and orders for acknowledgement as required). Create a credential privately
   according to Google's current guidance. Do not paste it in chat or GitHub files.

## Owner: Supabase staging secrets (not production)
Use the separate StudentSphere staging project kgnbwbhbzekguccyerdl.
Configure secrets through Edge Functions → Secrets, or the Supabase CLI with
the explicit staging project reference. Never use client variables for secrets.
- PLAY_ENVIRONMENT=staging
- PLAY_SERVICE_ACCOUNT_JSON: exact service-account JSON (server only)
- PLAY_TOKEN_ENCRYPTION_KEY: 32 cryptographically random bytes as 64 hex digits
  (e.g. locally run openssl rand -hex 32); store securely, use a distinct key in
  production. Rotating it requires re-encrypting existing tokens before removal.
- PLAY_RECONCILE_SECRET: long random dedicated server-only bearer secret.
- PLAY_PUSH_AUDIENCE: exact chosen audience of authenticated Pub/Sub push
  (usually the full notification receiver HTTPS URL).
- PLAY_PUSH_EMAIL: identity of dedicated push-auth service account.
- PLAY_PUSH_SUBJECT: numeric unique ID of that service account (OIDC sub).
- PLAY_PUSH_SUBSCRIPTION: full projects/.../subscriptions/... path.
Supabase provides SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY
to Edge Functions. Never expose the service role key to the app.

Apply schema and ordered migrations to staging only via existing backend
supabase-setup (after schema.sql resets permissions, the migrations restore
explicit grants). Deploy functions with --no-verify-jwt because each performs
its own explicit identity validation, and Pub/Sub uses Google OIDC:
verify-play-purchase, refresh-subscription, subscription-status,
play-billing-notifications, reconcile-subscriptions. Template roadmap only;
do not activate AI. Invoke anonymous requests and confirm protected functions
reject them. Check staging project ref before each command.

## RTDN and reconciliation
Google Cloud Pub/Sub: create a topic in the same linked project. Grant
google-play-developer-notifications@system.gserviceaccount.com Pub/Sub Publisher
on that topic. Configure the full topic path under Play Console Monetization
setup → Real-time developer notifications (all subscription/voided purchase
events). Configure an **authenticated** push subscription to the staging Edge
URL /functions/v1/play-billing-notifications using the dedicated push identity
and audience above. Ensure Pub/Sub service agent may mint OIDC tokens for that
identity and the push creator may act as it. Configure retries/dead-letter
monitoring. Send a Play test notification, ensure valid HTTP 200, and verify an
invalid JWT receives 401. Never make the endpoint anonymously authoritative.

Set up a periodic reconciliation POST using Supabase Cron + Vault/pg_net or a
staging-only scheduled GitHub workflow (existing free capacity), every 15 min
initially; the bearer is PLAY_RECONCILE_SECRET stored securely. Do not put the
secret in SQL source or logs. Reconciliation queries at most 30 oldest eligible
purchase rows and refreshes against Google; scale schedule/batch before the
48-hour freshness window can be missed. Alert on nonzero failed counts and
oldest verification age. Expired/refunded states require ongoing RTDN validation.
A refund does not itself prove revocation; the API's authoritative state decides.
The receiver does not use a notification payload as a grant. Duplicate/
out-of-order delivery re-fetches Google; record writes are idempotent.

## Staging test enablement (only after verification setup)
In staging SQL Editor, operator only, set both configuration values:
  update public.sp_settings set value='true'::jsonb where key in ('play_checkout_enabled','play_test_mode');
Build staging AAB with STUDENTSPHERE_STAGING=true and
--dart-define=PLAY_BILLING_ENABLED=true, staging public URL/key, and empty update
manifest URL. Use the staging Play signing key. Supply owner-approved real HTTPS
PRIVACY_POLICY_URL and SUBSCRIPTION_TERMS_URL at build time; legal text/link
review is required before commerce. Do not substitute a GitHub README for
policy/terms. No actual credentials or real purchase tests have been performed.

Test Free and legacy grant, both base plans, pending/declined/cancelled, valid
checkout, acknowledgement (Google's normal deadline is three days, test
purchases have shorter deadlines), plan change without overlapping access,
restoration, account switching, deletion vs Play cancellation, grace/hold/
recover, renewal, refund/revoke/expiry, duplicate/out-of-order RTDN, temporary
offline/verification failure, disable checkout, existing goal progress after
downgrade, and no AI buttons. Confirm identity of Google and StudentSphere
accounts is handled separately, restore on another device only with the
original StudentSphere account. Pending purchases never unlock access.

## Production gate
Only after CI and genuine internal Play tests pass, complete remaining feature
and security reviews, publish legal policy/terms, resolve OTP delivery and
account isolation, validate app signing, set up production-specific service
account, encryption key, Pub/Sub and secrets, deploy schema/functions before
app, and obtain explicit owner approval. Production checkout config stays
false until then; play_test_mode must remain false. Build with correct signing
and release channel; don't mix sideload and Play updates without verifying
certificate and version compatibility. Rollback: turn play_checkout_enabled
off (disables new checkout), maintain verification/reconciliation for existing
subscriptions, do not erase purchase history or student learning data.

## References
- https://pub.dev/packages/in_app_purchase
- https://developer.android.com/google/play/billing/subscriptions
- https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.subscriptionsv2/get
- https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.subscriptions/acknowledge
- https://cloud.google.com/pubsub/docs/authenticate-push-subscriptions
