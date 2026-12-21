import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// One storage definition shared by the app and the background check.
///
/// The background check runs in a separate isolate with no access to the
/// app's memory, so everything it needs (server, session, progress) has to
/// live here. All of it is encrypted with a key held in the Android Keystore.
const appStorage = FlutterSecureStorage(
  // If the keystore entry becomes unreadable (OS restore, key rotation),
  // wipe and sign in again rather than crash.
  aOptions: AndroidOptions(resetOnError: true),
);

class StoreKeys {
  static const token = 'auth_token';
  static const baseUrl = 'base_url';

  /// Highest event id the student has already been told about.
  static const notifyCursor = 'notify_cursor';

  /// '1' or '0'. Missing means on.
  static const notifyEnabled = 'notify_enabled';

  /// Newest signed APK build already announced in an OS notification.
  static const updateNotifiedBuild = 'update_notified_build';

  /// '1' once the onboarding slides were shown (or the student signed in).
  static const introSeen = 'intro_seen';
}
