# Realtime performance report

## Measured

Nothing end to end yet. No webhook, WebSub or push path exists, so no
publication-to-display latency has been measured, and none is claimed.

## What the current design guarantees (by construction, not measurement)

| Path | Detection delay | Display delay |
|---|---|---|
| Production hourly collection (Supabase pg_cron starts GitHub Actions at :37) | Up to about 60 minutes after the source publishes, plus run time (about 1-2.5 minutes observed) | Next app refresh, or the phone's background check (about every 15 minutes, Android decides) |
| Staging (`staging-refresh` job) | Only when the branch is pushed with the gate on | Same |

The target "under 30 seconds" applies only to sources that push to us
(webhooks, WebSub) or to verified organizer publishing. None of today's
sources offers either. Polling sources cannot meet it and are not promised to.

## How latency will be measured when the realtime path exists

Store per item: publisher timestamp (when given), source availability time
(webhook receipt or first successful fetch), validation done, database commit,
broadcast sent, app display (reported by the app), notification sent. Report
the 95th percentile per source; for sources without a publisher timestamp,
report detection-to-display only.
