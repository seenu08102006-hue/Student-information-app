# StudentPulse flowcharts

Charts 1 and 2 describe the code as built and tested. Chart 3 is a **design**
for subscriptions, which are not built yet.

Paste any block into https://mermaid.live to view it, or open this file on
GitHub, which draws Mermaid automatically.

---

## 1. 24/7 collection engine (built)

Source: `backend/app/services/scheduler.py`, `backend/app/collectors/`, `backend/app/processing/`, `backend/app/services/push.py`

```mermaid
flowchart TD
    A["Server starts"] --> B["Create database tables if missing"]
    B --> C{"STUDENTPULSE_COLLECTOR set to 0?"}
    C -->|Yes| C1["Serve the API only, no collecting"]
    C -->|No| D["Load 15 sources:<br/>Devpost, Codeforces, HackerEarth,<br/>8 arXiv fields, RSS feeds from sources.json"]
    D --> E["Stagger first runs 1.5 s apart"]
    E --> F["Wake up every 60 s"]
    F --> G{"Any source due?"}
    G -->|No| F
    G -->|Yes| H["Run due sources, at most 4 at once,<br/>at least 2 s between requests to one website"]
    H --> I{"Fetch succeeded?"}

    I -->|"No: timeout, HTTP error, bad data"| J["Record failed run, failures + 1"]
    J --> K["Next run = interval x 2^failures, max 64x,<br/>plus random jitter"]
    K --> F

    I -->|Yes| L["Take next item"]
    L --> M{"Has a title and a link?"}
    M -->|No| SKIP["Skip item"]
    M -->|Yes| N["Clean text: strip HTML, lowercase"]
    N --> O["Category: the source's own label,<br/>else keyword match, else News"]
    O --> P["Domains: keyword match, best 4,<br/>none matched = General"]
    P --> Q["Fingerprint = cleaned URL + sorted title words"]
    Q --> R{"Fingerprint already stored?"}
    R -->|"Yes: duplicate"| SKIP
    R -->|No| S["Store event, note its id"]
    SKIP --> MORE{"More items?"}
    S --> MORE
    MORE -->|Yes| L
    MORE -->|No| T["Record clean run, reset failures"]

    T --> U{"Any new events?"}
    U -->|No| Z["Next run = normal interval + jitter"]
    U -->|Yes| V{"Has this source had a clean run before?"}
    V -->|"No: first fill of an empty table"| Z
    V -->|Yes| W{"Firebase key configured?"}
    W -->|"No: phones pull instead, see chart 2"| Z
    W -->|Yes| X["For each student with a registered phone:<br/>match = shares a domain OR chose this category"]
    X --> Y{"How many matches?"}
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

How this differs from the original chart:

- **Duplicate detection happens at storage time, after classification.** The
  fingerprint is checked by the database's unique rule, so two collectors
  running at once can never both store the same event.
- **There is no "Review or reject" step.** The only validity check is that an
  item has a title and a link. A manual review queue would be a new feature.
- **Failures back off.** A source that keeps failing waits 2x, 4x, up to 64x
  its normal interval, so a dead website isn't hammered.
- **Notifications are filtered three times:** only new events, never from a
  source's first fill, and only to students they match.
- **Firebase is optional.** Without a key, the server sends nothing; phones
  ask for updates themselves (chart 2).
- **One message per student per cycle.** Several matches become one summary.

---

## 2. Notifications on the phone (built)

Source: `mobile_app/lib/core/notifications.dart`, `backend/app/api/notifications.py`

```mermaid
flowchart TD
    A["App opens, or student signs in"] --> B{"Notifications switched on in Profile?"}
    B -->|No| B1["Nothing scheduled"]
    B -->|Yes| C["Ask permission on Android 13+"]
    C --> D{"Starting point saved?"}
    D -->|No| E["Ask server for latest event id<br/>and save it as the starting point"]
    D -->|Yes| F
    E --> F{"APK built with Firebase settings,<br/>and registration works?"}
    F -->|Yes| G["Send phone token to server,<br/>cancel the background check"]
    G --> G1["Server pushes within seconds, chart 1"]
    F -->|No| H["Schedule background check:<br/>every 15 min, only with internet"]
    H --> I["Android runs the check, even if the app is closed"]
    I --> J["Ask server: new matches after my starting point?"]
    J --> K["Save the new starting point"]
    K --> L{"How many new matches?"}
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

Why the starting point matters: a new install starts from "now", so a student
is never flooded with everything already in the database. Progress is an event
id rather than a time, so nothing is missed or shown twice when two checks
fall in the same second.

---

## 3. Subscriptions (design, not built)

Nothing in this chart exists in the code yet. It is a plan for adding
payments safely.

```mermaid
flowchart TD
    A["Student signs up"] --> B["Free plan by default"]
    B --> C["Taps Upgrade, picks Monthly, Quarterly or Yearly"]
    C --> D["App asks OUR server to start a subscription"]
    D --> E["Server creates it with the payment provider,<br/>gets back a subscription id"]
    E --> F["App opens the provider's checkout:<br/>UPI AutoPay or card"]
    F --> G{"Student completes payment?"}
    G -->|"Cancelled or failed"| H["Nothing changes, still Free"]
    H --> C
    G -->|Yes| I["App sends payment id + signature to server"]
    I --> J{"Server: signature valid?"}
    J -->|No| J1["Reject and log, still Free"]
    J -->|Yes| ACT

    WH["Provider sends a signed webhook:<br/>activated or charged"] --> WV{"Webhook signature valid<br/>and event not seen before?"}
    WV -->|No| WV1["Ignore and log"]
    WV -->|Yes| ACT

    ACT["Set premium_until = end of the paid period,<br/>save the payment record"] --> P["Premium features unlocked.<br/>The server checks the plan on every request"]

    P --> Q["Next billing date: provider charges automatically"]
    Q --> R{"Charge succeeds?"}
    R -->|Yes| WH
    R -->|No| T["Grace period: keep premium,<br/>provider retries, remind the student"]
    T --> U{"Paid within the retries?"}
    U -->|Yes| WH
    U -->|No| V["No renewal"]

    P --> W["Student cancels"] --> V
    P --> RF["Refund issued"] --> RF1["Premium ends now"]
    V --> X["Premium continues until premium_until"]
    X --> Y["Daily job: premium_until passed, set plan to Free"]
    RF1 --> B
    Y --> B
```

What this design adds to the original:

- **The server, not the app, decides who is premium.** The app's "payment
  successful" screen can be faked; only a valid signature from the provider
  counts. Premium features are also checked on the server for every request,
  so a modified APK can't unlock them.
- **Two ways to activate, both safe to repeat.** The checkout signature
  activates at once, and the webhook covers a student who closes the app
  mid-payment. Each event id is recorded, so a webhook delivered twice can't
  extend premium twice.
- **Renewal, failed renewal, cancellation and refunds are separate paths.**
  Cancelling keeps premium until the end of the period already paid for. A
  failed charge gets a grace period before anything is taken away.
- **Distribution decides the payment provider.** For a directly shared APK, a
  provider such as Razorpay works. If you publish on the Google Play Store,
  Google's policy requires Google Play Billing for digital subscriptions, and
  the checkout and webhook steps change accordingly.
