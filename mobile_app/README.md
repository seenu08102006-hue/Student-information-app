# StudentSphere Android app

Flutter app for students: sign up, pick interests, and get a ranked feed of
hackathons, contests, papers and news, with notifications for new matches.
See the main [README](../README.md) for the full picture.

## Folders

| Folder | What is in it |
| --- | --- |
| `lib/main.dart` | Start-up: notifications, session restore, first screen |
| `lib/core/` | Everything that isn't drawing: server calls (`api.dart`), data classes (`models.dart`), login state (`store.dart`), encrypted storage (`storage.dart`), notifications (`notifications.dart`) |
| `lib/ui/` | Look and feel: colours and theme (`theme.dart`), reusable pieces like the event card (`widgets.dart`) |
| `lib/screens/` | One file per screen: sign-in, interests, home tabs, event details, profile, server settings |
| `test/` | Unit and widget tests, plus a test against a live server |
| `android/` | Android-only settings: manifest, launcher icon, splash screen |

## Common tasks

```powershell
flutter test                                  # run the tests
flutter analyze                               # check the code
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -SupabaseUrl https://<ref>.supabase.co -SupabaseAnonKey <anon key>
```
