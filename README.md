# StudentPulse

A live feed of hackathons, coding contests, research papers and tech news,
ranked for each student by what they study. A server collects 24/7 from
public sources, and an Android app shows each student the items matched to
their interests.

```
 Devpost  Codeforces  HackerEarth  arXiv (8 fields)  RSS feeds
     \        |            |            |              /
      +-------+------------+------------+-------------+
                            |
        backend/app/collectors/   fetch, politely, on a schedule
        backend/app/services/     24/7 scheduler, Firebase push
        backend/app/processing/   classify -> de-duplicate -> store
                            |
        backend/app/api/          the URLs the phone calls
                            |
        mobile_app/               the Android app (Flutter)
```

## Where everything is

```
Student-information-app/
│
├── backend/                     The server (Python, FastAPI)
│   ├── app/
│   │   ├── main.py              Starts the server and the 24/7 collector
│   │   ├── core/                Foundations
│   │   │   ├── config.py          All settings (environment variables)
│   │   │   ├── db.py              Database tables and connections (SQLite)
│   │   │   └── security.py        Password hashing and login tokens
│   │   ├── collectors/          Where the data comes from
│   │   │   ├── base.py            Shared fetching, rate limiting, registry
│   │   │   └── sources.py         Devpost, Codeforces, HackerEarth, arXiv, RSS
│   │   ├── processing/          Turning raw items into events
│   │   │   ├── taxonomy.py        Domains, categories and their keywords
│   │   │   ├── classifier.py      Classify, fingerprint, match, rank
│   │   │   └── ingest.py          De-duplicate and store new events
│   │   ├── services/            Things that run in the background
│   │   │   ├── scheduler.py       The 24/7 loop: when each source is due
│   │   │   └── push.py            Instant Firebase notifications
│   │   └── api/                 Every URL the app calls
│   │       ├── auth.py            Sign up, log in, profile, delete account
│   │       ├── feed.py            Personal feed, search, bookmarks
│   │       ├── notifications.py   "What's new for me?" check
│   │       ├── meta.py            Domains list, status, admin
│   │       ├── deps.py            Who is logged in; JSON shaping
│   │       └── schemas.py         Request and response formats
│   ├── tests/                   test_api.py (live server), test_push.py
│   ├── deploy/                  studentpulse.service (24/7 on Linux)
│   ├── start_server.ps1         Start the server on Windows
│   ├── requirements.txt         Python packages
│   └── sources.example.json     Template for adding your own RSS feeds
│
├── mobile_app/                  The Android app (Flutter)
│   ├── lib/
│   │   ├── main.dart            App start-up
│   │   ├── core/                Talking to the server, data, notifications
│   │   │   ├── api.dart           Every server call
│   │   │   ├── models.dart        Event, User, FeedPage
│   │   │   ├── store.dart         Login session state
│   │   │   ├── storage.dart       Encrypted on-phone storage
│   │   │   └── notifications.dart Background check and Firebase push
│   │   ├── ui/                  Look and feel
│   │   │   ├── theme.dart         Colours, fonts, dark theme
│   │   │   └── widgets.dart       Event card, chips, empty states
│   │   └── screens/             One file per screen
│   ├── test/                    App tests
│   ├── android/                 Android settings (manifest, icon, splash)
│   └── build_apk.ps1            Build the APK (optionally with Firebase)
│
└── docs/
    ├── flowcharts.md            How collection, notifications and payments flow
    └── flowcharts.html          The same charts, drawn in a browser
```

## What works today

| Part | Where | Status |
| --- | --- | --- |
| 24/7 collector, 15 live sources | `backend/app/collectors/` | Working against the live sites |
| Domain + category classifier | `backend/app/processing/` | Rule based, no paid AI |
| Duplicate removal | `processing/classifier.py` (`content_hash`) | Same event from two feeds becomes one row |
| Personalised ranking | `processing/classifier.py` (`relevance_score`) | Domain match + category + freshness |
| Accounts | `backend/app/api/auth.py` | Register, login, edit, delete |
| Feed, search, bookmarks | `backend/app/api/feed.py` | Paged, gzip-compressed |
| Notifications | `backend/app/services/push.py`, `mobile_app/lib/core/notifications.dart` | 15-minute background check works now; instant push once Firebase is added |
| Android app | `mobile_app/lib/` | Login, interests, feed, explore, saved, profile |
| APK | GitHub **Releases** page | Built, installed and tested on Android 14 |

Everything runs at a cost of ₹0: SQLite, FastAPI, free public APIs, and no AI API calls.

## Run it on your PC

**1. Start the backend**

```powershell
cd backend
powershell -ExecutionPolicy Bypass -File start_server.ps1
```

It prints the address your phone should use. Open `http://127.0.0.1:8000/docs`
in a browser to try every endpoint. The collector starts on its own and the
first items arrive within a minute.

**2. Install the app**

Download `StudentPulse.apk` from this repository's **Releases** page (or build
it, below), copy it to your phone and open it. Android asks you to allow
installs from that source once. The APK isn't stored in the code itself: at
50 MB it would make every download of the project slow.

The APK was built pointing at `http://172.29.0.47:8000`, this PC's Wi-Fi
address when it was built. If the app says it cannot reach the server, tap
**Server settings** on the sign-in screen, enter the address
`start_server.ps1` printed, and tap **Test connection**.

The phone and the PC must be on the same Wi-Fi. Some college networks block
devices from talking to each other. If yours does, use a phone hotspot, or
deploy the server (below).

## Rebuild the APK

```powershell
cd mobile_app
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Server http://YOUR-PC-IP:8000
```

The APK is copied to `dist\StudentPulse.apk` (not uploaded to GitHub). Add `-FirebaseConfig` for
instant push (see Notifications).

If the build fails with "Could not write file" or "Font subsetting failed",
the folder path is too long. Windows tools stop at 260 characters, and
Flutter's build paths are deep. Move the project somewhere short, like
`D:\StudentPulse`, and build again.

## Tests

```powershell
# backend: 56 end-to-end checks (server must be running)
cd backend; .\.venv\Scripts\python.exe tests\test_api.py

# backend: 26 push-notification checks (no Firebase project needed)
cd backend; .\.venv\Scripts\python.exe tests\test_push.py

# app: model, widget and list tests
cd mobile_app; flutter test

# app client against the live server
cd mobile_app; flutter test test/api_integration_test.dart --dart-define=STUDENTPULSE_IT_URL=http://127.0.0.1:8000
```

## Security

- Passwords are stored as PBKDF2-SHA256 with a per-user salt (240,000
  rounds). The plaintext is never saved, never logged, and no endpoint can
  return it. **Not even an admin can see a password, by design.** If a
  student forgets one, the fix is a reset, not a lookup. Storing readable
  passwords would put every student's other accounts at risk the day the
  server leaks.
- Login gives the same error for "no such account" and "wrong password", so
  it does not reveal who is registered.
- Eight failed logins in 15 minutes locks that email from that address.
- The app keeps its session token in Android Keystore-encrypted storage.
- Deleting an account removes the account, saved items, read history and
  device tokens immediately.
- SQL is always parameterised. The test suite tries an injection on purpose.
- Admin endpoints are off unless `STUDENTPULSE_ADMIN_TOKEN` is set.

**Before real students use it:** serve the API over HTTPS and set
`cleartextTrafficPermitted="false"` in
`mobile_app/android/app/src/main/res/xml/network_security_config.xml`. It is `true`
now only so the app can reach `http://` on your own Wi-Fi.

## Add your own sources

Copy `backend/sources.example.json` to `backend/sources.json` and add any RSS
feed, such as your college notice board or a society's events page. Restart
the server and it is polled on its own schedule. No code changes are needed.

Only add sources whose terms allow automated reading. Every built-in source
is a public API or feed that needs no key.

## Deploy for 24/7 (free)

1. Create an Oracle Cloud Always Free VM (Ubuntu). Free instances can be
   reclaimed when idle or full, so keep backups of `data/`.
2. Copy this repo to `/opt/studentpulse`. Run
   `python3 -m venv backend/.venv && backend/.venv/bin/pip install -r backend/requirements.txt`.
3. Install `backend/deploy/studentpulse.service` (instructions are inside
   it). Set `STUDENTPULSE_SECRET` to a long random value.
4. Put Caddy or nginx in front for HTTPS, then point the app at
   `https://your-domain`.

## Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `STUDENTPULSE_SECRET` | generated into `data/secret.key` | Signs login tokens |
| `STUDENTPULSE_DATA_DIR` | `backend/data` | Database and secret location |
| `STUDENTPULSE_COLLECTOR` | `1` | `0` runs the API without collecting |
| `STUDENTPULSE_ADMIN_TOKEN` | empty (admin off) | Enables `/api/admin/collect` |
| `STUDENTPULSE_FCM_CREDENTIALS` | empty (push off) | Path to the Firebase service account key |
| `STUDENTPULSE_HOST_DELAY` | `2.0` | Seconds between hits to one site |
| `STUDENTPULSE_FEED_MAX_AGE_DAYS` | `120` | How far back the feed looks |

## Notifications

Students are notified about new items that match their interests, even when
the app is closed. There are two delivery modes, and the app picks one on
its own:

| Mode | Delay | Needs |
| --- | --- | --- |
| Background check (default) | About 15 minutes, Android's minimum for repeating background work | Nothing extra |
| Instant push (Firebase) | Seconds after the server finds the item | A free Firebase project (steps below) |

Both use the same matching rule as the feed, so a student is only notified
about things their feed would show. A batch of new items becomes one summary
("3 new opportunities for you") instead of several buzzes. A newly installed
app never announces the existing backlog, and a brand-new source's first
collection never triggers notifications.

Students control this under **Profile > Notifications**: an on/off switch,
and **Send a test notification** to check it reaches their phone. Tapping a
notification opens that event, or the feed for a summary.

### Turn on instant push

Firebase Cloud Messaging is free. The project must be created in your own
Google account:

1. Go to https://console.firebase.google.com and click **Create a project**.
   Analytics is optional; you can turn it off.
2. In the project, click **Add app > Android**. For the package name enter
   exactly `com.studentpulse.studentpulse`. Download **google-services.json**.
3. Open **Project settings > Service accounts** and click
   **Generate new private key**. Save the file as
   `backend\data\firebase-service-account.json`.
   **Keep this file secret.** Anyone who has it can send notifications as
   your app. It is already in `.gitignore`; never share it or commit it.
4. Restart the server with `start_server.ps1`. It prints
   `Instant push: ON`, and `http://127.0.0.1:8000/api/status` shows
   `"push": {"enabled": true, ...}`.
5. Rebuild the app with your settings:
   ```powershell
   cd mobile_app
   powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Server http://YOUR-PC-IP:8000 -FirebaseConfig C:\path\to\google-services.json
   ```
   Install the new `dist\StudentPulse.apk`. Under **Profile >
   Notifications** it now says *Instantly, as soon as the server finds one*.

If Firebase is misconfigured, nothing breaks: the server logs why push is off,
and the app falls back to the background check.

## Not built yet

- **Play Store release.** The APK is signed with the debug key, which is fine
  for sideloading. The Play Store needs your own upload keystore.
- **Internships, scholarships and quizzes** have categories and filters but
  no dedicated source yet. Add feeds for them in `sources.json`.
