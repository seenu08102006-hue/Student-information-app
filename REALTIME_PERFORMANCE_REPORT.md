# Realtime performance report

## Measured: organizer publishing on staging (2026-12-22)

Controlled test through the deployed `publisher-webhook` Edge Function
(GitHub Actions runner to Supabase staging), from server timestamps:

| Step | Request to answer | Received to committed in the database |
|---|---|---|
| Publish a new hackathon | 1,516 ms | 1,154 ms |
| Extend its deadline | 1,048 ms | 890 ms |
| Cancel it | 1,054 ms | 868 ms |

Checks: the extension updated the same row (no duplicate); the cancel gave
status `cancelled`; test data was deleted afterwards. "Received to
committed" includes the secret lookup, signature check, validation, the
database write, notification planning and the broadcast trigger.

Not measured: broadcast-to-phone delivery and on-screen display. The
database's Realtime message table was not readable by the test, and a phone
cannot be timed from CI. The design target is under 30 seconds publication
to display on a connected phone; the measured server part is under 2
seconds, but the full path is unverified until timed on a device.

## By construction (not measured)

| Path | Detection delay | Reaches the student |
|---|---|---|
| Verified organizer webhook | Immediate | Broadcast at commit; "new" pill on an open app; notification at next background check or push |
| Always-on worker, news feeds | Up to 30 minutes (feed interval) | Same |
| Always-on worker, job boards and arXiv | Up to 60 minutes | Same |
| Hourly GitHub run (current production) | Up to about 60 minutes | Same |

None of today's polled sources pushes to us; none offers WebSub. They cannot
reach 30 seconds and it is not promised for them.

## How to measure on a phone

1. Install the staging build, sign in with the allowlisted test account,
   open Explore.
2. Run the "Realtime engine checks" workflow with `STAGING_ENGINE_READY=true`
   (or publish one item with a test organization).
3. Note the time the "1 new opportunity" pill appears and compare it with the
   committed time shown in the workflow summary.
