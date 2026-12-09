# StudentPulse flowcharts

These describe the code as built. Where a part has only been tested against
fakes (payments, Firebase), the chart says so.

Paste any block into https://mermaid.live to view it, or open this file on
GitHub, which draws Mermaid automatically.

---

## 1. 24/7 collection engine

Source: `backend/app/services/scheduler.py`, `pipeline.py`, `push.py`,
`backend/app/collectors/`, `backend/app/processing/`

```mermaid
flowchart TD
    A["Server starts"] --> B["Run database migrations (Alembic)"]
    B --> C{"STUDENTPULSE_COLLECTOR set to 0?"}
    C -->|Yes| C1["Serve the API only, no collecting"]
    C -->|No| D["Load 15 sources:<br/>Devpost, Codeforces, HackerEarth,<br/>8 arXiv fields, RSS feeds from sources.json"]
    D --> E["Start 2 queue workers, stagger first runs 1.5 s apart"]
    E --> F["Wake up every 60 s"]
    F --> RM{"30 minutes since the last<br/>reminder check?"}
    RM -->|Yes| RM1["Premium deadline reminders, see chart 2"]
    RM -->|No| G
    RM1 --> G{"Any source due?"}
    G -->|No| F
    G -->|Yes| H["Fetch due sources, at most 4 at once,<br/>at least 2 s between requests to one website"]
    H --> I{"Fetch succeeded?"}

    I -->|"No: timeout, HTTP error, bad data"| J["Record failed run, failures + 1"]
    J --> K["Next run = interval x 2^failures, max 64x,<br/>plus random jitter"]
    K --> F

    I -->|Yes| Q["Put the batch on the processing queue<br/>(bounded: fetching waits if it is full)"]
    Q --> L["A worker takes the next item"]
    L --> M{"Has a title and a link?"}
    M -->|No| SKIP["Skip item"]
    M -->|Yes| N["Clean text: strip HTML, lowercase"]
    N --> O["Category: the source's own label,<br/>else keyword match, else News"]
    O --> P["Domains: keyword match, best 4,<br/>none matched = General"]
    P --> X{"Category is an opportunity?<br/>hackathon, contest, quiz, internship,<br/>scholarship, workshop, conference"}
    X -->|Yes| X1["Quote eligibility from the description,<br/>take a deadline only if the text calls<br/>a future date a deadline"]
    X -->|"No: news or research"| X2["No eligibility or text deadline"]
    X1 --> V
    X2 --> V["Verify: is the link HTTPS and on the<br/>source's own website? Record why"]
    V --> FP["Fingerprint = cleaned URL + sorted title words"]
    FP --> R{"Fingerprint already stored?"}
    R -->|"Yes: duplicate"| SKIP
    R -->|No| S["Insert event (a unique rule in the database<br/>settles races between workers)"]
    SKIP --> MORE{"More items?"}
    S --> MORE
    MORE -->|Yes| L
    MORE -->|No| T["Record clean run, reset failures"]

    T --> U{"Any new events?"}
    U -->|No| Z["Next run = normal interval + jitter"]
    U -->|Yes| W0{"Has this source had a clean run before?"}
    W0 -->|"No: first fill of an empty table"| Z
    W0 -->|Yes| W{"Firebase key configured?"}
    W -->|"No: phones pull instead, see chart 2"| Z
    W -->|Yes| XX["For each active student with a registered phone:<br/>match = shares a domain OR chose this category"]
    XX --> Y{"How many matches?"}
    Y -->|0| Z
    Y -->|1| Y1["New hackathon · Organiser<br/>tapping opens that event"]
    Y -->|"2 or more"| Y2["N new opportunities for you<br/>tapping opens the feed"]
    Y1 --> FCM["Send through Firebase, high priority"]
    Y2 --> FCM
    FCM --> FR{"Firebase response"}
    FR -->|Delivered| Z
    FR -->|"Token gone: app uninstalled"| FD["Delete that phone's token"]
    FR -->|"Server error"| FE["Log it, keep the token"]
    FD --> Z
    FE --> Z
    Z --> F
```

Notes:

- **Verification checks where a link points, not whether the announcement is
  true.** The app says so. Items whose link leaves the source's website are
  kept, marked "Link not checked", and the owner can review them in the admin
  portal.
- **There is no manual review queue.** The only gate is "has a title and a
  link". The owner can hide anything afterwards.
- Failures back off, so a dead website isn't hammered.
- Notifications are filtered three ways: only new events, never from a source's
  first fill, and only to students they match.
- Firebase is optional. Without a key the server sends nothing and phones ask
  for updates themselves (chart 2).

---

## 2. Notifications and reminders

Source: `mobile_app/lib/core/notifications.dart`,
`backend/app/api/notifications.py`, `backend/app/services/push.py`

```mermaid
flowchart TD
    A["App opens, or student signs in"] --> B{"Notifications switched on in Profile?"}
    B -->|No| B1["Nothing scheduled"]
    B -->|Yes| C["Ask permission on Android 13+"]
    C --> D{"Starting point saved?"}
    D -->|No| E["Ask server for the latest event id<br/>and save it as the starting point"]
    D -->|Yes| F0
    E --> F0["Schedule the background check:<br/>every 15 min, only with internet"]
    F0 --> F{"APK built with Firebase settings?"}
    F -->|No| H
    F -->|Yes| G["Register for push. When Firebase hands back<br/>a token and the server accepts it,<br/>cancel the background check"]
    G --> G1{"Registered?"}
    G1 -->|"Yes"| G2["Server pushes within seconds, chart 1"]
    G1 -->|"No or silent: wrong key"| H["Background check keeps running"]
    H --> I["Android runs it, even if the app is closed"]
    I --> J["Ask server: anything new after my starting point?"]
    J --> K["Save the new starting point"]
    K --> RM{"Premium, and a saved item's deadline<br/>is within 48 hours, not yet reminded?"}
    RM -->|Yes| RM1["Show 'Deadline in N hours',<br/>mark that item as reminded"]
    RM -->|No| L
    RM1 --> L{"How many new matches?"}
    L -->|0| H
    L -->|1| M["New hackathon · Organiser"]
    L -->|"2 or more"| N["N new opportunities for you"]
    M --> O["Show notification,<br/>replacing any older one"]
    N --> O
    O --> P{"Student taps it?"}
    P -->|"Single item"| Q["Open that event"]
    P -->|Summary| R["Open the feed"]
    P -->|Ignored| H

    S["Sign out or delete account"] --> T["Cancel background check,<br/>unregister phone, forget starting point"]
```

Why the starting point matters: a new install starts from "now", so a student is
never flooded with everything already stored. Progress is an event id, not a
time, so nothing is missed or shown twice when two checks fall in the same
second.

Firebase is built and tested on each side separately (server planning and
sending with a faked Firebase; the app's fallback with a deliberately wrong key),
but has never been connected to a real Firebase project.

---

## 3. Subscriptions

Source: `backend/app/services/billing.py`, `backend/app/api/billing.py`,
`mobile_app/lib/screens/premium_screen.dart`

**Built and tested against a fake payment provider. No real payment has ever
gone through it; start in Razorpay's test mode.**

```mermaid
flowchart TD
    A["Student signs up"] --> B["Free plan: 3 study domains,<br/>feed, calendar, bookmarks, notifications"]
    B --> C["Profile > Upgrade to Premium"]
    C --> D{"Payments switched on<br/>(all 3 Razorpay keys set)?"}
    D -->|No| D1["Screen says so, plans show prices only"]
    D -->|Yes| E["Student picks Monthly, Quarterly or Yearly"]
    E --> F["App asks OUR server to start a subscription"]
    F --> G{"Plan has a Razorpay plan id,<br/>and no subscription already running?"}
    G -->|No| G1["Refused with a clear message"]
    G -->|Yes| H["Server creates the subscription at Razorpay,<br/>stores it as 'created'"]
    H --> I["App opens Razorpay's hosted payment page<br/>in the browser"]
    I --> J{"Student pays?"}
    J -->|"Cancelled or failed"| J1["Nothing changes: still Free"]
    J -->|Yes| K["Razorpay sends a signed webhook to the server"]

    K --> L{"Signature valid?"}
    L -->|No| L1["400, logged, nothing applied"]
    L -->|Yes| M{"Event id seen before?"}
    M -->|"Yes: repeat delivery"| M1["Ignored: premium cannot be extended twice"]
    M -->|No| N["Record the event id, then apply it"]

    N --> N1{"Event type"}
    N1 -->|"activated / charged"| O["premium_until = end of the paid period<br/>(only ever moves later), record the payment"]
    N1 -->|"pending: renewal failed"| P["Grace period of 3 days while Razorpay retries"]
    N1 -->|"halted"| Q["Premium ends when the period ends"]
    N1 -->|"cancelled"| Q
    N1 -->|"refund.processed"| R["premium_until = now: ends immediately"]

    O --> S["Server checks premium on every request.<br/>Unlimited domains, deadline reminders unlock"]
    P --> S
    S --> T["App: 'Check again' or return to the app<br/>refreshes the account from the server"]

    S --> U{"Student taps Stop renewing?"}
    U -->|Yes| V["Server cancels at the end of the cycle at Razorpay.<br/>Premium continues until the paid period ends"]
    S --> W{"Student deletes their account?"}
    W -->|Yes| X["Server cancels at Razorpay immediately.<br/>If Razorpay can't be reached, the subscription id<br/>goes in the audit log for manual cancellation.<br/>Payment records stay, detached from the person"]
    Q --> Y["premium_until passes: back to Free"]
    V --> Y
    R --> Y
    Y --> B
```

Why this shape:

- **The server, not the app, decides who is premium.** An app's "payment
  successful" screen can be faked. Only a valid signature from the provider
  counts, and the server checks the plan on every request, so a modified APK
  cannot unlock anything.
- The hosted payment page means the app never handles card or UPI details.
- The server also has `POST /api/billing/confirm`, which verifies a checkout
  signature. The current app doesn't use it (the hosted page confirms through
  the webhook); it is there for an in-app payment SDK later.
- **Google Play:** an app published on the Play Store must use Google Play
  Billing for digital subscriptions instead of Razorpay.
