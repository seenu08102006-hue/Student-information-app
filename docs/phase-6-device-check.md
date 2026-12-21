# Phase 6 device and release checklist

## Before live testing

Review CI builds a **debug-signed APK**, not an update to the release APK. Use a spare Android device or emulator with no installed production StudentSphere app. Do not uninstall the production app to install the review APK: the keys differ. The review artifact contains only public client configuration (if configured in repository variables). Never distribute a service-role key, signing key, test password or OTP.

The two additive RPCs must be available before testing new filters. The current live collector applies the schema from main on every collect; its old permissions pass can revoke the new RPC grants. Deploy the backend schema separately to main first (a schema-only change does not trigger the Android release), then run the live collection and verify both authenticated grants and anon denials. Do not publish the mobile changes until this is verified. This is an owner-approved deployment step, not a review action.

## On a device (owner controls sign-in)
1. Register a test account; enter the email code privately; choose interests and verify profile fields persist.
2. Sign out, sign in, test password reset and repeat sign-in. Do not share passwords or codes.
3. Browse all five tabs, combine category/domain/mode/date filters and open a real original source; save, unsave and share.
4. With an existing list visible, disable the network; refresh; the previous content stays visible with a retry banner. Enable network and retry.
5. Enable TalkBack and Android's larger text/display settings. Navigate, select filters, save and back out; verify labels, focus and no overflow.
6. On a low-end phone, scroll a long list, refresh several times and open details. Look for lag, excessive battery usage or memory growth. This is observation, not a measured benchmark.
7. Delete only the disposable test account, verify the session ends and the account can no longer sign in.

## Release

After review CI and the live/device checklist pass, ask the owner for explicit approval to merge and publish. Keep applicationId and release signing key unchanged. Verify the signed upgrade on a device with the existing APK. Use the student-facing notes in student-release-notes.md rather than technical commit wording. Firebase push and subscriptions remain separate features.
