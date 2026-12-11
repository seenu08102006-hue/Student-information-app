# StudentSphere

**Never miss an opportunity.** A live feed of hackathons, coding contests,
research papers and tech news, ranked for each student by what they study. A
server collects from public sources around the clock; an Android app shows each
student what matches their interests and tells them when something new appears.

```
 Devpost  Codeforces  HackerEarth  arXiv (8 fields)  RSS feeds
     \        |            |            |              /
      +-------+------------+------------+-------------+
                            |
        backend/app/collectors/   fetch, politely, on a schedule
        backend/app/services/     scheduler, processing queue, push, billing
        backend/app/processing/   classify -> extract -> verify -> de-duplicate -> store
                            |
        PostgreSQL (SQLite for development)
                            |
        backend/app/api/          the URLs the phone and the admin portal call
                            |
        mobile_app/               the Android app (Flutter)
```

> **This branch runs without a server of your own.** The Android app talks to
> **Supabase** directly (accounts, emailed codes, the database), and
> **GitHub Actions** runs the collectors every hour. The setup steps are in
> [supabase/README.md](supabase/README.md). The FastAPI server described
> below still works for self-hosting, but the app in this branch no longer
> uses it.

## Status: what is real, what needs you, what is not built

Be sceptical of any project that doesn't tell you this. Here it is.

### Built and tested

| | How it was checked |
| --- | --- |
| 24/7 collection from 15 sources, with a bounded processing queue | Ran against the live sites: 230+ real events, no errors |
| Classification into 21 domains and 9 categories, duplicate removal | Unit tests (24 across processing), and the live run |
| Short summaries, deadlines and "who can join", only for real opportunities and only when the text says so | Unit tests; live data (20 real deadlines) |
| Link verification: is the link on the reporting source's own site | Unit tests; live data (0 of 230 unverified after fixing one alias) |
| Accounts: PBKDF2 passwords, signed tokens, login throttling, change password, sign out everywhere, full account deletion | 16 tests |
| Email OTP at sign-up: 6-digit code, hashed, 10-minute expiry, 5 tries, resend cooldown, per-IP limit. On when SMTP is configured | 14 tests (email faked); walked through in the release APK on an emulator; not yet sent through a real SMTP account |
| Forgotten password by emailed code: same answer whether or not the account exists, signs out every other device | 5 tests; walked through in the release APK on an emulator |
| Personal feed, search, calendar, bookmarks, notification check | 14 tests, and on a phone emulator |
| Notifications: 15-minute background check (seen working on an Android 14 emulator), Firebase push planning and sending, premium deadline reminders | 6 push tests (sending is faked); emulator |
| Owner-only admin portal at `/admin` with audit log | 19 tests; signed in and viewed in a browser |
| Subscription logic: signatures, duplicate-webhook protection, grace period, cancel-at-period-end, refunds | 19 tests, **against a fake payment provider** |
| PostgreSQL | All 148 backend tests, the Supabase schema tests included, pass on a real PostgreSQL 16.2 (`backend/tests/run_on_postgres.py`). Migrations: upgrade, `alembic check`, downgrade and upgrade again all clean. This is plain PostgreSQL with a stand-in for Supabase's auth schema, not a real Supabase project |
| Alembic migrations | Run on SQLite and PostgreSQL 16.2 |
| Android app on Flutter, Material 3, Riverpod, Dio, GoRouter, secure token storage | 47 tests, analyzer clean, emulator |

### Written, but never run in this project's development

- **Docker Compose and the Dockerfile.** Valid YAML, never built (Docker was not
  available on the development PC).
- **GitHub Actions workflows.** Valid YAML, never seen running (the repository
  is private; open its **Actions** tab to see the results).
- **Razorpay.** The code follows Razorpay's documented API, but it has only
  been exercised against fakes. No real payment has ever gone through it. Use
  Razorpay's **test mode** first.
- **Firebase instant push.** The server and app halves are tested separately;
  they have never been connected to a real Firebase project.

### Needs an account or a key that only you can create

| For | You need |
| --- | --- |
| Running 24/7 | A server: Oracle Cloud Always Free, or any VPS |
| HTTPS | A domain name pointing at that server |
| Instant push | A (free) Firebase project |
| Taking payments | A Razorpay account (KYC required), or Google Play Billing if you publish on the Play Store |
| Play Store release | A Google Play developer account and an upload keystore |
| Real owner login | Run `create-owner` yourself (below). Nobody else can |

### Not built

- Sources for **quizzes, internships and scholarships** (the tabs and filters
  exist; no source feeds them). Add RSS feeds in `backend/sources.json`.
  Only add sources whose terms allow automated reading.
- Organizer portal (colleges posting events directly), team finder,
  AI eligibility checker, AI preparation assistant, AI summaries.
- **No machine-learning model anywhere.** Classification, summaries and
  eligibility are rules over the source's own text. They are fast, free and
  never invent facts, but they are not "AI". Semantic search (pgvector) is not
  built.
- Redis or Kafka. The queue is in-process, which is right for one server.
  Several servers would need Redis Streams (only `services/pipeline.py` changes).
- Scrapy and Playwright. Every source here has an API or feed, so neither is
  needed yet. Add them only for a site that offers neither, and check its terms.
- iOS and web apps, Prometheus/Grafana monitoring, Fail2ban, automated
  penetration testing, GDPR-style data export.
- SMS (mobile-number) OTP: it needs a paid SMS provider, so email OTP is built instead.
- **Second-by-second detection.** Sources are checked every 10 minutes to 1 hour.
  Only sources that push to you (webhooks) can be faster, and none of the current
  ones do. Never promise students "instant".

## Where everything is

```
Student-information-app/
├── backend/                     The server (Python, FastAPI, SQLAlchemy)
│   ├── app/
│   │   ├── main.py              Starts everything; security headers; serves /admin
│   │   ├── cli.py               create-owner, reset-password (run on the server)
│   │   ├── core/                Foundations
│   │   │   ├── config.py          Every setting (environment variables)
│   │   │   ├── db.py              Engine and sessions (SQLite or PostgreSQL)
│   │   │   ├── models.py          All 13 tables
│   │   │   ├── security.py        Password hashing, login tokens
│   │   │   └── audit.py           The audit log writer
│   │   ├── collectors/          Where data comes from (one class per source)
│   │   ├── processing/          Raw item -> stored event
│   │   │   ├── taxonomy.py        Domains, categories, keywords
│   │   │   ├── classifier.py      Classify, fingerprint, rank
│   │   │   ├── extract.py         Deadlines, eligibility, short summaries
│   │   │   ├── verify.py          Is the link on the source's own site?
│   │   │   └── ingest.py          Build and store events
│   │   ├── services/            Long-running work
│   │   │   ├── scheduler.py       The 24/7 loop, per-source schedules, backoff
│   │   │   ├── pipeline.py        Bounded processing queue with workers
│   │   │   ├── push.py            Firebase push and deadline reminders
│   │   │   └── billing.py         Razorpay subscriptions
│   │   ├── api/                 Every URL
│   │   │   ├── auth.py            Sign up, sign in, profile, password, delete
│   │   │   ├── feed.py            Feed, search, calendar, bookmarks
│   │   │   ├── notifications.py   "What's new for me?" and reminders
│   │   │   ├── billing.py         Plans, subscribe, cancel, webhook
│   │   │   ├── admin.py           Owner-only API
│   │   │   ├── meta.py            Domains, plans, public status
│   │   │   ├── deps.py            Who is calling; owner check
│   │   │   └── schemas.py         Request and response shapes
│   │   └── admin_portal/index.html   The owner portal (one self-contained page)
│   ├── migrations/              Alembic: every schema change, versioned
│   ├── tests/                   119 tests (pytest)
│   ├── deploy/                  systemd unit for a plain Linux server
│   ├── Dockerfile
│   └── start_server.ps1         Start on Windows
├── mobile_app/                  The Android app (Flutter)
│   ├── lib/
│   │   ├── main.dart            Start-up
│   │   ├── router.dart          GoRouter: every screen, sign-in redirects
│   │   ├── core/                api.dart (Dio), models.dart, providers.dart
│   │   │                        (Riverpod session), notifications.dart, storage.dart
│   │   ├── ui/                  theme.dart, widgets.dart
│   │   └── screens/             One file per screen (home, calendar, premium, ...)
│   ├── test/                    47 tests plus a live-server journey test
│   └── build_apk.ps1            Build the APK on Windows
├── docker-compose.yml           PostgreSQL + API + HTTPS (Caddy)
├── Caddyfile
├── .env.example                 Every setting for the Docker stack
├── .github/workflows/           backend.yml (tests, PostgreSQL), mobile.yml (APK)
└── docs/                        Flowcharts
```

## Work on it in VS Code

1. **File → Open Folder…** and choose this folder (the one containing `backend`
   and `mobile_app`). Accept the prompt to install the recommended extensions
   (Python, Dart, Flutter).
2. First time only: **Terminal → Run Task… → Setup: install everything**
   (runs `setup.ps1`: creates `backend/.venv`, installs packages, runs `flutter pub get`,
   then runs the backend tests).
3. **Terminal → Run Task…** now lists the daily jobs: run the server, run the
   backend or app tests, build the APK, create an owner account.
4. **F5** offers: debug the backend, or run the app on an emulator or a phone.

`.vscode/` holds these settings, tasks and launch configurations.

## Run it on your PC

**1. Start the backend**

```powershell
cd backend
powershell -ExecutionPolicy Bypass -File start_server.ps1
```

It prints the address your phone should use. Open `http://127.0.0.1:8000/docs`
to try every endpoint. The collector starts on its own; the first items arrive
within a minute. The database is created and upgraded automatically.

If it fails with `DLL load failed ... The filename or extension is too long`,
the folder path is too long for Windows. Move the project to something short
like `D:\StudentSphere`.

**2. Become the owner**

```powershell
cd backend
.venv\Scripts\python.exe -m app.cli create-owner you@example.com
```

It asks for a password at a hidden prompt. Then open `http://127.0.0.1:8000/admin`
and sign in. There is no way to become an owner from the app or the API: only
someone with access to the server's command line can.

**Upgrading from the first version?** It kept its data in a different SQLite
file (`backend/data/studentpulse.db`), which the upgraded server does not read,
so old accounts would appear not to exist. Carry them over once; passwords work
unchanged and nobody has to reset anything:

```powershell
cd backend
.venv\Scripts\python.exe -m app.cli import-legacy data\studentpulse.db
```

**3. Install the app**

Download `StudentSphere.apk` from this repository's **Releases** page (or build
it, below), copy it to your phone and open it. Android asks you to allow
installs from that source once. The APK isn't stored in the code itself: at
50 MB it would make every download of the project slow.

The APK is built pointing at one server address. If the app can't reach the
server, tap **Server settings** on the sign-in screen, enter the right address
and tap **Test connection**. The phone and the PC must be on the same Wi-Fi,
and some college networks stop devices talking to each other; use a phone
hotspot or deploy the server (below).

## The admin portal

`https://your-domain/admin`, owner login only. It shows:

- **Dashboard**: students, premium conversion, new events, unverified links,
  collector and queue health, whether push and payments are on.
- **Users**: search; disable (signs them out at once); sign out everywhere;
  grant or remove premium; delete an account.
- **Events**: hide or restore any item (it vanishes from every feed and
  notification); filter to unverified links.
- **Sources**: last run, recent failures and last error for each source;
  "collect everything now".
- **Plans**: change prices and paste in Razorpay plan ids.
- **Payments**: subscriptions and payment records.
- **Audit**: every sensitive action, newest first. The portal has no way to edit it.

**Passwords cannot be viewed, by design.** They are stored only as salted
hashes. A forgotten password is reset, not looked up. A system that could show
passwords would put every student's other accounts at risk the day it leaked.

## Deploy for 24/7 with Docker (free)

One server runs everything: PostgreSQL, the API, and automatic HTTPS.

1. **Get a server.** Oracle Cloud Always Free (Ampere A1, 2 cores, 12 GB) is the
   one free option powerful enough for thousands of students. Oracle may
   reclaim a free server it judges idle; its own advice is to switch the account
   to Pay As You Go, which still costs nothing within the free limits (set a
   ₹0 budget alert). Install Docker on it.
2. **Point a domain** at the server's IP address.
3. **Configure.** Copy `.env.example` to `.env` and fill in `DOMAIN`,
   `POSTGRES_PASSWORD` and `STUDENTPULSE_SECRET` (the file explains how to make
   them).
4. **Start.**
   ```bash
   docker compose up -d --build
   docker compose exec api python -m app.cli create-owner you@example.com
   ```
5. **Build the APK.** The app on this branch talks to Supabase, not to this
   server (see [supabase/README.md](supabase/README.md)). To self-host, build
   the app from the `main` branch: `build_apk.ps1 -Server https://your-domain`.
6. **Back up** the database regularly. A free server can vanish:
   ```bash
   docker compose exec db pg_dump -U studentpulse studentpulse | gzip > backup-$(date +%F).sql.gz
   ```

Only Caddy is open to the internet (ports 80 and 443). The database and the API
are reachable from inside the stack only.

## Try it on Render (free demo, not 24/7)

`render.yaml` describes the whole demo. In the Render dashboard choose
**New → Blueprint**, pick this repository, and approve. It creates a free
PostgreSQL database and the API, links them, and generates the login-signing
secret. When the deploy is live, put `https://<your-service>.onrender.com` into
the app's **Server settings**.

Render's free tier ([their docs](https://render.com/docs/free)) has limits that
matter here:

- The API **sleeps after 15 minutes** without traffic and takes about a minute
  to wake. The collector runs inside the API, so it stops while asleep.
- The free database **expires after 30 days** (deleted 14 days later unless
  upgraded) and has no backups.
- Render may restart a free service at any time.

Good for trying the app from a phone on any network. For a permanent server use
the Docker route above, or a paid Render plan.

Not run for real: the Blueprint has never been deployed from this project. The
start command (`$PORT`) and the `postgres://` link rewrite are covered by a test
and a local run.

## Notifications

Students are notified about new items that match their interests, even when the
app is closed. The app picks a delivery mode on its own:

| Mode | Delay | Needs |
| --- | --- | --- |
| Background check (default) | About 15 minutes, Android's minimum for repeating background work | Nothing |
| Instant push (Firebase) | Seconds after the server finds the item | A free Firebase project |

A batch of new items becomes one summary instead of several buzzes. A newly
installed app never announces the existing backlog, and a source's first
collection never triggers notifications. **Premium** students also get a
reminder about saved items whose deadline is within 48 hours (once per item).

### Turn on instant push

1. https://console.firebase.google.com: **Create a project**.
2. **Add app > Android**, package name exactly `com.studentpulse.studentpulse`.
   Download `google-services.json`.
3. **Project settings > Service accounts > Generate new private key.** Save it as
   `backend/data/firebase-service-account.json` (or `secrets/` for Docker, see
   `.env.example`). **Keep it secret**: anyone holding it can send notifications
   as your app. It is already git-ignored.
4. Restart the server. `GET /api/status` should show `"push": {"enabled": true}`.
5. Rebuild the app with your settings:
   ```powershell
   cd mobile_app
   powershell -ExecutionPolicy Bypass -File build_apk.ps1 -SupabaseUrl https://<ref>.supabase.co -SupabaseAnonKey <anon key> -FirebaseConfig C:\path\to\google-services.json
   ```

If Firebase is misconfigured nothing breaks: the server logs why push is off,
and the app keeps using its background check.

## Subscriptions (Razorpay)

Free accounts follow up to 3 study domains. **Premium** (₹49 a month, ₹129 a
quarter, ₹499 a year; change them in the admin portal) removes that limit and
adds deadline reminders. Only features that exist and are enforced by the
server are listed.

Rules the code enforces:

- **The server decides who is premium.** The app opens Razorpay's own payment
  page; premium switches on only when Razorpay's signed webhook reaches the
  server. Nothing the app reports can unlock it.
- Every webhook's signature is checked, and every event id is applied once, so
  a repeat delivery cannot extend premium twice.
- Cancelling keeps premium until the period already paid for ends. A failed
  renewal gets a 3-day grace period. A refund ends premium at once.
- Deleting an account cancels billing immediately. If Razorpay can't be
  reached, the subscription id is written to the audit log so you can cancel it
  by hand.
- With no Razorpay keys, nothing pretends to work: the app says payments are
  not switched on.

To switch it on:

1. Create a Razorpay account and finish KYC. Start in **test mode**.
2. In its dashboard, create three **plans** (monthly, 3-monthly, yearly).
3. In the admin portal, **Plans**: paste each plan's id.
4. Set `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET` and `RAZORPAY_WEBHOOK_SECRET`.
5. In Razorpay, add a webhook to `https://your-domain/api/billing/webhook/razorpay`
   with the same secret, for the events `subscription.activated`,
   `.charged`, `.pending`, `.halted`, `.cancelled`, `.completed` and
   `refund.processed`.

**Play Store:** an app published there must use Google Play Billing for digital
subscriptions. Razorpay is for APKs you share directly.

## Security

- Passwords: PBKDF2-SHA256, per-user salt, 240,000 rounds. Never stored,
  logged or shown.
- Login tokens carry no personal data, are checked against a per-user version
  (so disabling an account or changing a password signs out every device), and
  only the HS256 algorithm is accepted.
- Login errors are identical for "no such account" and "wrong password";
  8 failures in 15 minutes lock that email from that address.
- Owner role: granted only from the server's command line, never over the API.
  Every admin action, owner login and failed login is in the audit log.
- All SQL goes through SQLAlchemy with bound parameters. The test suite
  attempts an injection on purpose.
- The admin portal builds its page with `textContent` only (never `innerHTML`)
  under a strict Content-Security-Policy, so a malicious event title cannot run
  code in your session.
- Security headers on every response; HSTS behind HTTPS; request bodies capped.
- The app keeps its token in Android Keystore-backed storage.
- Secrets (`.env`, Firebase keys, keystores, the database) are git-ignored.
  No key is built into the APK; the only values it carries are the server
  address and Firebase's public identifiers.

**Before real students use it:** serve the API over HTTPS (the Docker stack does)
and set `cleartextTrafficPermitted="false"` in
`mobile_app/android/app/src/main/res/xml/network_security_config.xml`. It is
`true` now only so the app can reach `http://` on your own Wi-Fi.

## Add your own sources

Copy `backend/sources.example.json` to `backend/sources.json` and add any RSS
feed: a college notice board, a society's events page. If its links live on a
different host than the feed (a blog served from another domain), list it under
`"trusted_hosts"`. Restart the server. No code changes are needed.

Only add sources whose terms allow automated reading. Every built-in source is
a public API or feed that needs no key.

## Tests and CI

```powershell
# backend: 119 tests, no server or internet needed
cd backend; .venv\Scripts\python.exe -m pytest tests

# the same tests on PostgreSQL
$env:TEST_DATABASE_URL="postgresql+psycopg://user:pass@localhost:5432/testdb"; python -m pytest tests

# app: 47 tests, plus the analyzer
cd mobile_app; flutter analyze; flutter test

# app against a running server
flutter test test/api_integration_test.dart --dart-define=STUDENTPULSE_IT_URL=http://127.0.0.1:8000
```

GitHub Actions (`.github/workflows/`):

- **Backend**: tests on SQLite and on PostgreSQL 16, and a check that the
  migrations match the models.
- **Android app**: analyze and test on every push. Push a tag like `v1.0.0`
  (or "Run workflow") to also build the APK and attach it to the release.
  Required for the APK build: variables `SUPABASE_URL` and
  `SUPABASE_ANON_KEY` (baked into the APK; public by design). Optional:
  variables `FIREBASE_PROJECT_ID`,
  `FIREBASE_SENDER_ID`, `FIREBASE_APP_ID`, `FIREBASE_API_KEY` (instant push);
  secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (release signing; otherwise the
  APK is signed with a debug key, fine for sideloading).

## Rebuild the APK on your PC

```powershell
cd mobile_app
powershell -ExecutionPolicy Bypass -File build_apk.ps1 `
    -SupabaseUrl https://<ref>.supabase.co -SupabaseAnonKey <anon key>
```

The APK is copied to `dist\StudentSphere.apk` (not uploaded to GitHub). If the
build fails with "Could not write file" or "Font subsetting failed", the folder
path is too long: move the project somewhere short, like `D:\StudentSphere`.

## Ship an app update

Push a change under `mobile_app/` to `main`. GitHub Actions (`mobile.yml`)
tests it, builds a signed APK with a higher build number, and publishes it as
the latest GitHub Release with a `version.json` beside it. Installed apps
check that file when they start (and from Profile -> Check for updates) and
offer "Update available"; the button downloads the APK, and Android installs
it over the old one. The release notes are your commit message.

One-time setup:

- The repository must be **public**, or phones cannot download the release.
- Add the signing key and Supabase values to GitHub, in one command
  (signs in to GitHub CLI if needed, then starts the first build):
  `powershell -ExecutionPolicy Bypass -File mobile_app\github_setup.ps1`
  Or by hand:
  `powershell -ExecutionPolicy Bypass -File mobile_app\github_secrets.ps1`
  copies each of the 6 values in turn for you to paste.
- **Back up `C:\Users\HP\StudentPulseKeys`.** Every update must be signed with
  that key; if it is lost, phones have to uninstall the app to get updates.
- Phones that installed an APK signed with the old debug key must uninstall
  it once and install the new one.

## Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `DATABASE_URL` | SQLite file in `backend/data` | `postgresql+psycopg://user:pass@host/db` in production |
| `STUDENTPULSE_SECRET` | generated into `data/secret.key` | Signs login tokens |
| `STUDENTPULSE_DATA_DIR` | `backend/data` | Database file (SQLite) and secret location |
| `SMTP_HOST` / `_PORT` / `_USER` / `_PASSWORD` / `_FROM` | empty (verification off) | Email for sign-up codes. With these set, sign-up requires the code |
| `STUDENTPULSE_REQUIRE_OTP` | `auto` | `auto` = required when SMTP is set; `1` = always; `0` = never |
| `STUDENTPULSE_COLLECTOR` | `1` | `0` runs the API without collecting |
| `STUDENTPULSE_FCM_CREDENTIALS` | empty (push off) | Path to the Firebase service account key |
| `RAZORPAY_KEY_ID` / `_KEY_SECRET` / `_WEBHOOK_SECRET` | empty (payments off) | All three, or payments stay off |
| `STUDENTPULSE_FREE_DOMAIN_LIMIT` | `3` | Domains a free account may follow |
| `STUDENTPULSE_REMINDER_HOURS` | `48` | Premium reminder window before a deadline |
| `STUDENTPULSE_GRACE_DAYS` | `3` | Premium kept after a failed renewal |
| `STUDENTPULSE_HOST_DELAY` | `2.0` | Seconds between requests to one website |
| `STUDENTPULSE_FEED_MAX_AGE_DAYS` | `120` | How far back the feed looks |
| `STUDENTPULSE_CORS` | empty | Browser origins allowed (the app and admin portal need none) |
