# Automatic GitHub APK updates

Existing StudentPulse 1.1.0 builds 108/109 already check the GitHub latest release manifest on signed-in startup and via Profile → Check for updates. The latest public release before this review was StudentSphere 1.2.0 (build 111).

Starting with the proposed StudentSphere 1.3.0 release:
- On signed-in startup and resume (five-minute request cooldown), the app checks the latest release manifest and offers a newer Android build. One automatic dialog per build per signed-in session; explicit notification taps can offer it again.
- Signed-in students who allow notifications have a separate Android WorkManager job to look for new releases, normally no more often than 15 minutes and subject to Android battery, network and background restrictions. It is independent of opportunity Firebase delivery. A separate App updates notification appears once per newly announced build. Turning notifications off or signing out stops the job. It is not immediate push.
- Update now opens the matching APK from this repository's official GitHub release. Android handles the install/update confirmation. No silent installation and no third-party APK URLs. Release signing key and applicationId stay unchanged.
- The debug review APK disables update checking: it cannot install over a signed production APK. Never use a debug APK to replace the production app.

## Publishing
Only a successful signed APK build on the approved main app changes (or authorized release workflow) publishes a new latest release with version.json. Failed tests or a failed signing build do not change the public release. A collector/database-only push and a review branch do not release an APK. CI's versionCode increases per workflow run; the visible version is updated when a feature release is prepared.

## Device acceptance
On a signed, installed 1.1.0/1.2.0 device, sign in and check Profile → Check for updates. Confirm it shows the newer signed GitHub release and that the Android installer offers Update, not an app conflict. Confirm login and bookmarks after the upgrade. Then test the next signed build notification on 1.3.0, including permission denied / background restrictions. Never uninstall the current app or accept a signature conflict.

## Upgrade compatibility guard

Before publishing, CI verifies the signed APK using Android SDK `apksigner` and `aapt`. It requires the original production signing certificate, the unchanged `com.studentpulse.studentpulse` package, the declared version name and build number, and a build number greater than the latest published manifest. An unreadable or missing manifest blocks the release. The certificate fingerprint is public; the private signing key remains in GitHub Actions secrets. Never change the pinned fingerprint to work around a failed build. Review unit tests cover rejected signing, identity and version mismatches. Review CI also runs the actual SDK tools on the current official APK and requires rejection solely because its version code is already published. The actual new-candidate verification runs in the release job.

A clean install may be necessary for an old APK signed with a different development key. Verify account access and back up local information first; cloud-synchronized data can be restored by signing into the same account, but local data is removed when uninstalling. Production users should only install official GitHub Releases, never review APKs.
