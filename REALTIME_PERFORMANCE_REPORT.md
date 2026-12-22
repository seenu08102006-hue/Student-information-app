# Realtime performance report

## Measured: live delivery to a signed-in student, nine categories (staging, 2026-12-22)

Run 51096504270 of "Realtime engine checks". A temporary confirmed student
signs in and joins the private `opportunities` topic exactly as the app
does; a test-only organizer publishes one "[TEST]" item per category
through the deployed `publisher-webhook`, then extends the hackathon's
deadline and cancels it. Times are from the GitHub Actions runner (United
States) to Supabase staging (eu-west-1).

| Step | Request to answer | Received to committed | Request to broadcast at the student | Listed in its category |
|---|---|---|---|---|
| Publish hackathon | 1,745 ms | 1,285 ms | 1,753 ms | yes |
| Publish quiz | 952 ms | 787 ms | 936 ms | yes |
| Publish contest | 1,390 ms | 1,262 ms | 1,374 ms | yes |
| Publish internship | 1,464 ms | 1,345 ms | 1,447 ms | yes |
| Publish scholarship | 462 ms | 337 ms | 446 ms | yes |
| Publish research | 487 ms | 361 ms | 470 ms | yes |
| Publish workshop | 946 ms | 829 ms | 928 ms | yes |
| Publish conference | 885 ms | 768 ms | 868 ms | yes |
| Publish news | 411 ms | 293 ms | 395 ms | yes |
| Extend the deadline | 416 ms | 291 ms | 400 ms | |
| Cancel | 441 ms | 324 ms | 425 ms | |

Checks: the update and the cancellation kept one row; every item was
listed in its own category for the student (`sp_events`, as Explore asks);
all test data, the test organizer and the test student were removed.

The broadcast reaches the student 15-20 ms before the webhook's own answer
returns: from an organizer's request to an open app being told to refresh
takes under 2 seconds. The app then reloads the list, about one more
request. Drawing on a phone's screen was not measured (no device in CI).

Two earlier runs the same day published all nine categories in 0.3-1.6 s
(request to answer) with every item listed, but could not time broadcasts:

- The first found the cause of the earlier "not readable": staging had no
  Realtime message partitions. Supabase creates them only for projects
  whose clients join channels; nobody ever had, so every database broadcast
  was dropped and private joins were refused with "MissingPartition". A
  public keep-alive join (`python -m app.cli realtime-keepalive`) created
  them (yesterday through three days ahead); the app now repairs this by
  itself, and the hourly production run will keep them in place.
- The second failed to set up its test student: the Management API answered
  502 once. Requests are now retried.

## Measured: organizer publishing on staging (2026-12-22, first test)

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

This first test could not time the broadcast ("not readable"); the cause
was the missing Realtime partitions described above, fixed since. The
design target is under 30 seconds from publication to display on a
connected phone; everything up to the phone measures under 2 seconds.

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

1. Install the staging build, sign in, open Explore (or Home) and leave
   the app open.
2. Set `STAGING_ENGINE_READY=true` and push the branch, or re-run the
   "Realtime engine checks" workflow. Test items notify nobody, but they are
   visible for about a minute.
3. Note when the "N new opportunities" pill appears and compare it with the
   step times in the workflow summary. Delete the variable afterwards.
