# StudentSphere on Supabase (no server of your own)

```
GitHub Actions (hourly)  ──collect-once──▶  Supabase PostgreSQL  ◀──HTTPS──  Android app
  runs the Python collectors                 + Supabase Auth (accounts, codes)
```

- **Collector:** `.github/workflows/collect.yml` runs `python -m app.cli collect-once`
  every hour. Each run updates the schema, fetches all 15 sources, and stores new items.
  It takes about a minute.
- **Accounts:** Supabase Auth. Passwords are stored hashed by Supabase, so nobody can
  read them, the owner included. A sign-up must be confirmed with an emailed code (6-10 digits),
  and a forgotten password is reset with one.
- **App data:** the app holds only the public anon key. Every table is locked: row level
  security is on and API access is revoked. The app can only call the `sp_*` functions
  in `schema.sql`, and each one acts only on the signed-in student.
- **Admin panel:** the Supabase dashboard. Only you can sign in to it.
- **Not in this version:** Razorpay payments (Premium shows as coming soon) and instant
  push. Notifications come from the phone's background check, about every 15 minutes.

## One-time setup

### 1. Create the project

supabase.com → New project. Pick the **Mumbai (ap-south-1)** region and save the
database password in a password manager.

### 2. Email: connect your own sender (required)

New free projects can only send to their own team's addresses, about 2 emails an hour,
and can't change the email text without a custom sender. Use a Gmail app password
(Google Account → Security → 2-Step Verification → App passwords) or a free Brevo account.

Authentication → Emails → SMTP Settings → enable custom SMTP:

| Field | Gmail | Brevo |
|---|---|---|
| Host | `smtp.gmail.com` | `smtp-relay.brevo.com` |
| Port | `587` | `587` |
| Username | your Gmail address | your Brevo SMTP login |
| Password | the 16-letter app password | your Brevo SMTP key |
| Sender email | your Gmail address | a sender verified in Brevo |
| Sender name | `StudentSphere` | `StudentSphere` |

Then Authentication → Rate Limits: set emails per hour to what your sender allows.
Gmail allows about 500 a day.

### 3. Email: send codes, not links

Authentication → Emails → Templates.

**Confirm signup**, subject `Your StudentSphere code`:

```html
<h2>Welcome to StudentSphere</h2>
<p>Your verification code is:</p>
<p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>
<p>If you did not sign up, ignore this email.</p>
```

**Reset password**, subject `Reset your StudentSphere password`:

```html
<h2>Reset your password</h2>
<p>Your reset code is:</p>
<p style="font-size:28px;font-weight:bold;letter-spacing:4px">{{ .Token }}</p>
<p>If you did not ask for this, ignore this email. Your password has not changed.</p>
```

### 4. Auth settings

Authentication → Sign In / Providers → Email:

- **Confirm email: on.**
- **Email OTP length:** any value from 6 to 10 works (new projects default to 8); the app accepts all of them.
- **Email OTP expiration: 600** seconds (10 minutes).
- **Minimum password length: 8.**

### 5. Create the schema and the first data

Supabase → Project Settings → Database → Connection string → **Session pooler**. Copy
the URI and put your database password in it. If the password has symbols, URL-encode
them (`@` → `%40`, `#` → `%23`, `/` → `%2F`).

GitHub → repository → Settings → Secrets and variables → Actions:

- **Secret** `SUPABASE_DB_URL` = that URI.
- **Variable** `SUPABASE_URL` = `https://<ref>.supabase.co`, from Project Settings → API.
- **Variable** `SUPABASE_ANON_KEY` = the **anon / publishable** key. Never the
  service_role / secret key.

Then Actions → **Collect** → Run workflow. The first run creates everything and fills
the feed. After that it runs hourly by itself.

(Or from your PC, without putting the password anywhere: run
`powershell -ExecutionPolicy Bypass -File supabase\setup_from_pc.ps1`. It asks for the
Session pooler URI and, hidden, the password.)

### 6. Build the app

```powershell
cd mobile_app
powershell -ExecutionPolicy Bypass -File build_apk.ps1 `
    -SupabaseUrl https://<ref>.supabase.co -SupabaseAnonKey <anon key>
```

The script refuses the secret key. The APK lands in `dist\StudentSphere.apk`.

## Checking it

- Backend tests, including `test_supabase_schema.py` (security, feed, privacy) on a
  throwaway PostgreSQL (nothing to install; see the top of the file):
  `python tests
un_on_postgres.py`. Or point `SUPABASE_TEST_PG_URL` at your own server.
  These use a stand-in for Supabase's `auth` schema, so they prove the SQL and its
  permissions, not Supabase itself.
- The app against the real project, using a confirmed test account:
  `flutter test test/api_integration_test.dart --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=... --dart-define=SP_IT_EMAIL=... --dart-define=SP_IT_PASSWORD=...`

## Free-tier limits to know

- **The project pauses after a week with no database activity.** The hourly collector
  writes every run, so it stays awake.
- **2,000 Actions minutes a month for a private repository.** Hourly runs fit. For
  every 30 minutes, make the repository public; secrets stay secret either way.
- **Database size 500 MB.** Thousands of events use a few MB.
- **GitHub may delay scheduled runs** at busy times, by a few minutes to longer.

## Hourly collection started by Supabase

GitHub's own timer (`schedule:` in collect.yml) never started for this
repository, so Supabase starts the Collect workflow every hour instead.
One-time setup:

1. **GitHub token.** github.com/settings/personal-access-tokens/new ->
   name `StudentSphere hourly collect`, expiration up to one year (note the
   date: renew before it), Repository access: *Only select repositories* ->
   this repository, Permissions -> Repository permissions -> **Actions: Read
   and write**. Generate and copy it. It can start workflows in this one
   repository and nothing else.
2. **Supabase Vault.** Dashboard -> Integrations -> Vault -> *Add new secret*:
   name `github_collect_token`, secret = the token.
3. **Schedule.** SQL editor -> paste `supabase/hourly_trigger.sql` -> Run.
   A Collect run appears on GitHub's Actions page within a minute.

When the token expires, make a new one and update the Vault secret; nothing
else changes.

### Owner-only hourly health and token rotation

Record the token expiry date from GitHub settings in a private calendar and
set reminders 30 and 7 days before expiration. Prefer short, renewable tokens
limited to Actions read/write for this repository; do not paste tokens here.
After replacement, dispatch once and verify that the resulting job succeeds.

In the Supabase SQL editor (owner only), check scheduler and delivery separately:

```sql
select d.start_time, d.status, d.return_message
from cron.job_run_details d
join cron.job j on j.jobid = d.jobid
where j.jobname = 'studentsphere-hourly-collect'
order by d.start_time desc limit 5;

select status_code, created from net._http_response
order by created desc limit 10;
```

The net response list can include unrelated requests. Correlate the request
ID from a manual dispatch; HTTP 204 means accepted, not that collection
finished. Verify the latest **Collect** run on GitHub Actions. If no successful
collection for more than two hours, investigate scheduler, token, network and
workflow logs. Automated independent alerting is still an operational task.

The `Collect health` GitHub workflow provides a separate best-effort check
every two hours (also runnable manually). Set **repository variable**
`COLLECT_TOKEN_EXPIRY` to the actual expiry date in YYYY-MM-DD format, not to
the token itself. Enable GitHub Actions failure notifications for the owner.
GitHub scheduling is not guaranteed, so retain the private calendar reminder
and periodically inspect Supabase cron and successful collection runs.
