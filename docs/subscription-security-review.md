# Subscription security review (development branch)

Scope: the new Supabase subscription migrations, billing Edge Functions, Android
billing and entitlement services, Pro RPCs and their app entry points. This is a
targeted code review and regression suite, not an independent penetration test,
Play certification, or production sign-off.

| Boundary | Control | Remaining live validation |
| --- | --- | --- |
| Student → RPC | Auth UID, SECURITY DEFINER with fixed search_path, explicit grants; no table access, check entitlement per paid operation | Verify actual staging RLS roles and account isolation |
| Student → purchase verify | Fetch Supabase identity, capped body, per-account rate limit, opaque account UUID bound by Google, no client dates/prices | Real license tester purchases and concurrent restores |
| Google → backend | OAuth service account limited to app, fixed package, strict product/base plan, test/prod separation, state/expiry/ack verified with Google | Credentials, exact product configuration and store signing |
| Tokens → database | Hash uniqueness, authenticated AES-GCM encryption, service-only RPCs, atomic claim/replacement, no raw token in client logs | Key vault/rotation and real retries; review retention policy |
| Pub/Sub → Edge | Google RS256 JWKS, signed issuer/audience/subject/email, bounded requests, exact package/subscription, durable duplicate claims, retry lease, re-fetch Play | Verify Google-signed test delivery and exponential retry/dead-letter alerts |
| Reconciliation | Dedicated random bearer, bounded batch, retry attempt metadata; oldest eligible requests refreshed without failure starvation | Set cron, monitor verification freshness and quotas |
| Downgrade/deletion | Effective premium expires independently of personal learning data; legacy grants preserved; deleted account detaches token and ciphertext; cancellation separate | Device tests, privacy policy and retention owner review |
| Cache | Account scoped, encrypted on-device storage, 15-minute freshness; server always checks | Reconnection, logout races and cold-start behavior |
| Deployment | Separate branch, checkout flag false, no new service credentials, default build flag false, no production release | Internal testing with actual Google Play, legal/terms and owner approval |

Known limitations: Google Play API and Pub/Sub flows are mocked only until test
credentials are installed and Play Console setup is completed. Calendar export
opens the user's calendar UI on consent, not two-way synchronization. The
current app's existing offline login bootstrap needs network; Free features
are not restricted by the billing service. Any future real-time notification
scale-up needs quota monitoring and additional abuse/load tests. Do not treat
the current implementation as a warranty of security.
