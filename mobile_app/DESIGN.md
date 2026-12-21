# StudentSphere: design system and app structure

The look and the rules every screen follows. The code version of this page
is `lib/ui/` (tokens, theme and components); change both together.

## Brand

- **Logo:** the emblem from the official StudentSphere logo (graduation cap,
  student, orbit, open book). It is used as-is, never redrawn:
  `assets/logo.png` in the app, the launcher icon and the splash.
- **Wordmark:** "Student" in navy, "Sphere" in purple, as on the logo.
- **Tagline:** Discover • Participate • Grow.
- **Description:** Your all-in-one student opportunity hub.

## Colour

| Token | Hex | Use |
|---|---|---|
| `navy` | `#071B49` | Primary buttons, headings on brand surfaces, the wordmark |
| `deepBlue` | `#123B8C` | Research, secondary brand surfaces |
| `electricBlue` | `#2563EB` | Hackathons, informational highlights |
| `purple` | `#6525D9` | The accent: selection, links, the active tab, focus |
| `lightPurple` | `#F0EBFF` | Selected backgrounds, the tab indicator |
| `bg` | `#F7F8FC` | Screen background |
| `surface` | `#FFFFFF` | Cards, sheets, the navigation bar |
| `textPrimary` | `#172033` | Titles and body text |
| `textSecondary` | `#667085` | Supporting text |
| `textMuted` | `#667085` | Hints, timestamps |
| `border` | `#E6E8F0` | Card and input outlines |
| `success` / `warning` / `danger` | `#12B76A` / `#F79009` / `#F04438` | Status only |

Navy and purple carry the brand. Gradients appear only on the logo's orbit
colours (blue to purple), at most once per screen. Every category has its own
colour pair (text on a pale tint) so a list can be scanned without reading.

## Type

Plus Jakarta Sans (bundled in `assets/fonts`, SIL Open Font License).

| Style | Size / line | Weight | Use |
|---|---|---|---|
| `display` | 28 / 34 | 800 | Splash, onboarding titles |
| `headline` | 22 / 28 | 800 | Screen titles, the greeting |
| `title` | 18 / 24 | 700 | Section titles |
| `cardTitle` | 15.5 / 21 | 700 | Card headings |
| `body` | 14 / 21 | 400 | Running text |
| `label` | 13 | 600 | Buttons, chips, tabs |
| `caption` | 12 / 16 | 500 | Metadata, timestamps |
| `overline` | 11 | 700, tracked | Small section labels |

## Spacing, shape, depth

- Spacing steps: 4, 8, 12, 16, 20, 24, 32. Screens use 20 at the sides.
- Radii: 8 (badges), 12 (inputs, buttons, tiles), 16 (cards), 20 (feature
  cards, sheets), pill (chips).
- Shadows are soft and low (`AppShadows.card`); borders do most of the work.
- Motion: 150 ms for taps, 250 ms for state changes, 400 ms for page-level
  transitions, easing out. Nothing loops except loading skeletons.

## Components (`lib/ui/components`)

| Component | What it is |
|---|---|
| `AppLogo`, `BrandMark` | The emblem on a tile; emblem plus wordmark |
| `OpportunityCard` | Full-width card for lists (feed, saved, search) |
| `FeatureCard` | Wide carousel card for "Recommended for you" |
| `CompactOpportunityCard` | Narrow carousel card (hackathons, internships) |
| `NewsCard`, `ResearchCard` | Rows for news and papers |
| `DeadlineRow`, `DeadlineBadge` | Date-led row and the "Closes in 3 days" badge |
| `CategoryChip`, `CategoryShortcut` | Filter chip; icon tile on the home screen |
| `DomainSelectionCard` | Multi-select tile on the domain screen |
| `SearchLauncher`, `AppSearchField` | Tap-to-search bar; the real search input |
| `SectionHeader` | Section title with "See all" |
| `ReasonLine` | Why an item is recommended |
| `LoadingSkeleton` | Shimmering placeholders |
| `EmptyState` | Empty, error and "coming soon" states |
| `AppBottomNav` | The five-tab bar |
| `AuthScaffold`, `FormTitle`, `StepHeader` | Frame, title and step bar of the sign-in and sign-up screens |
| `InlineAlert`, `LoadingButton` | Form messages (error, info, success); the main action with its spinner |
| `PasswordChecklist`, `CodeField`, `ResendButton` | New-password checks; the emailed code; resend with a one-minute wait |
| `ChoiceChipGroup`, `SkillInput` | Single choice (degree, year); free-form skills with suggestions |

## Honest data

Everything on screen comes from the live collector. Nothing is invented:
no sample opportunities, organisations, deadlines or links ship in the app.
A field the source does not give (stipend, team size) is left out, not
guessed. A category with no source yet (internships, quizzes) says so.
Sample data exists only in `test/`.

Recommendations show their reason ("Matches your AI interest", "Closes in
3 days"). The server ranks by domain match, followed categories and recency
(`sp_score` in `supabase/schema.sql`); the app explains that ranking and
orders deadlines by match. Eligibility is not a ranking signal yet: sources
give it as free text only.

## App structure

```
lib/
  main.dart            start-up only
  router.dart          every route and the sign-in/onboarding redirects
  core/                data and business logic, no widgets
    api.dart             Supabase client (auth + sp_* database functions)
    models.dart          Event, User, Taxonomy, ...
    providers.dart       session state (Riverpod)
    repository.dart      OpportunityRepository: what screens may ask for
    recommendations.dart why an item is shown; deadline ordering
    notifications.dart   background check and local notifications
    storage.dart, update.dart, brand.dart, version.dart
  ui/                  design system
    tokens.dart          colours, spacing, radii, shadows, motion
    typography.dart      text styles
    theme.dart           ThemeData built from the tokens
    components/          the widgets in the table above
    widgets.dart         re-exports the components (one import for screens)
  screens/             presentation: one file (or folder) per screen
```

Screens never call the API client directly for content: they go through
`OpportunityRepository`, so a new backend means one new implementation.

## Navigation

Bottom bar: Home, Explore, Saved, Notifications, Profile. The calendar of
dates is reached from Home ("Upcoming deadlines", See all). First launch shows
the three onboarding slides once; signed-out students then reach sign-in.

## Phases

1. Brand foundation: tokens, type, components, navigation. *(done)*
2. Core experience: splash, onboarding, domain selection, home, sign-in,
   three-step registration, email code, password reset, profile setup and
   editing. *(done)*
3. Discovery: Explore with category, domain, date and mode filters.
4. Information: news, research and opportunity detail screens.
5. Personalisation: saved, notifications, profile, preference editing.
6. Quality: sizes, overflow, accessibility, performance.

### Discovery and information refinement (unreleased)
- Explore: a compact search row with a filter sheet for domain, mode and publication date; category chips open the dedicated category feed without duplicating navigation state.
- Detail: category-tinted hero, source provenance notice, full available summary, facts, share and save; safe HTTPS links only.
- Saved: category rail and paginated results. News and research use their specialized cards.
- Quality: 48 dp bookmark targets, stronger muted text contrast, accessible status and retry with previously loaded content. These changes require the release checks in `docs/discovery-release.md`.
