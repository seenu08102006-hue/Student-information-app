import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:workmanager/workmanager.dart';

import 'api.dart';
import 'brand.dart';
import 'models.dart';
import 'storage.dart';
import 'update.dart';

/// Two ways a student hears about something new:
///
/// 1. Instant push through Firebase Cloud Messaging, when the APK was built
///    with Firebase settings (see build_apk.ps1). The server pushes within
///    seconds of finding a matching item.
/// 2. Otherwise, a background check every ~15 minutes (Android's minimum for
///    periodic work) that asks the server what is new and shows it. Needs no
///    account anywhere, and works while the app is closed.
///
/// Only one runs at a time, so a student never gets the same item twice.

const _newItemsNotificationId = 1001;
const _reminderNotificationId = 1002;
const channelId = 'opportunities'; // must match the server's FCM channel_id
const _periodicTaskName = 'studentpulse-check';
const _goalTaskName = 'studentsphere-goal-reminder';
const _goalNotificationId = 1004;
const _goalReminderKey = 'goal_reminder_last';
const _updateTaskName = 'studentsphere-update-check';
const _updateNotificationId = 1003;
const _updateChannelId = 'app_updates';

// Filled in at build time by build_apk.ps1 from google-services.json.
const _fbAppId = String.fromEnvironment('FIREBASE_APP_ID');
const _fbApiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _fbSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _fbProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

bool get firebaseConfigured =>
    _fbAppId.isNotEmpty &&
    _fbApiKey.isNotEmpty &&
    _fbSenderId.isNotEmpty &&
    _fbProjectId.isNotEmpty;

/// What a notification says. Kept pure so it can be tested, and worded the
/// same way as the server's Firebase messages.
/// One notification for server-planned rows (sp_my_notifications).
({String title, String body, String payload}) buildPlannedMessage(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) return (title: '', body: '', payload: 'feed');
  String headline(Map<String, dynamic> row) => switch ('${row['kind']}') {
        'deadline_extended' => 'Deadline extended',
        'cancelled' => 'Cancelled',
        'postponed' => 'Postponed',
        'reopened' => 'Registration reopened',
        'category_available' => 'Now available: ${row['category_label'] ?? 'opportunities'}',
        _ => 'New ${'${row['category_label'] ?? 'opportunity'}'.toLowerCase()}',
      };
  if (rows.length == 1) {
    final row = rows.single;
    return (title: headline(row), body: '${row['title'] ?? ''}', payload: 'event:${row['event_id']}');
  }
  // Something the student asked about (a followed category, a change to a
  // saved item) is the headline, not one of "20 updates".
  final asked = rows.where((r) => '${r['kind']}' != 'new').firstOrNull;
  if (asked != null) {
    final others = rows.length - 1;
    return (
      title: headline(asked),
      body: '${asked['title'] ?? ''} and $others more ${others == 1 ? 'update' : 'updates'}',
      payload: 'event:${asked['event_id']}',
    );
  }
  final names = rows.take(2).map((r) => '${r['title'] ?? ''}').join('; ');
  final more = rows.length - 2;
  return (
    title: '${rows.length} updates for you',
    body: more > 0 ? '$names and $more more' : names,
    payload: 'tab:notifications',
  );
}

({String title, String body, String payload}) buildMessage(
  int count,
  List<Event> items,
) {
  if (items.isEmpty) return (title: '', body: '', payload: 'feed');
  final top = items.first;
  if (count <= 1) {
    const singular = {
      'hackathon': 'hackathon',
      'quiz': 'quiz',
      'contest': 'coding contest',
      'internship': 'internship',
      'scholarship': 'scholarship',
      'research': 'research paper',
      'workshop': 'workshop',
      'conference': 'conference',
      'news': 'update',
    };
    var title = 'New ${singular[top.category] ?? 'update'}';
    if (top.organizer.isNotEmpty) {
      final org = top.organizer.length > 40
          ? top.organizer.substring(0, 40)
          : top.organizer;
      title += ' · $org';
    }
    return (title: title, body: top.title, payload: 'event:${top.id}');
  }
  final names = items.take(2).map((e) => e.title).join('; ');
  final more = count - 2;
  return (
    title: '$count new opportunities for you',
    body: more > 0 ? '$names and $more more' : names,
    payload: 'feed',
  );
}

/// Entry point Android calls from the background, in its own isolate.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      if (task == _goalTaskName) {
        await Notifications.instance.checkGoalReminder();
      } else if (task == _updateTaskName) {
        await Notifications.instance.checkForAppUpdate();
      } else {
        await Notifications.instance.checkForNew();
      }
    } catch (e) {
      debugPrint('background check failed: $e');
    }
    // Always "success": the task is periodic anyway, and reporting failure
    // only makes Android retry sooner and drain the battery.
    return true;
  });
}

class Notifications {
  Notifications._();
  static final instance = Notifications._();

  final _local = FlutterLocalNotificationsPlugin();
  bool _localReady = false;
  bool _pushReady = false;
  void Function(String payload)? _onOpen;
  StreamSubscription<String>? _tokenRefresh;

  /// True when this build delivers instant Firebase pushes.
  bool get usesInstantPush => _pushReady;

  // --- setup ---------------------------------------------------------------

  Future<void> _initLocal() async {
    if (_localReady) return;
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_notification'),
      ),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null) _onOpen?.call(payload);
      },
    );
    await _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            channelId,
            'New opportunities',
            description: 'Hackathons, contests, scholarships and papers that match your interests',
            importance: Importance.high,
          ),
        );
    _localReady = true;
  }

  /// Call once from main(). Returns the payload if a notification tap is what
  /// launched the app, so it can open straight onto that event.
  Future<String?> init({required void Function(String payload) onOpen}) async {
    _onOpen = onOpen;
    await _initLocal();

    String? launchPayload;
    final launch = await _local.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      launchPayload = launch!.notificationResponse?.payload;
    }

    if (firebaseConfigured) {
      try {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: _fbApiKey,
            appId: _fbAppId,
            messagingSenderId: _fbSenderId,
            projectId: _fbProjectId,
          ),
        );
        _pushReady = true;
        // Firebase does not display messages that arrive while the app is
        // open, so show those ourselves.
        FirebaseMessaging.onMessage.listen((message) {
          final n = message.notification;
          if (n == null) return;
          _show(n.title ?? appName, n.body ?? '', _payloadFrom(message.data));
        });
        FirebaseMessaging.onMessageOpenedApp.listen(
          (message) => onOpen(_payloadFrom(message.data)),
        );
        final initial = await FirebaseMessaging.instance.getInitialMessage();
        if (initial != null) launchPayload ??= _payloadFrom(initial.data);
      } catch (e) {
        // Bad settings must not break the app: fall back to the background check.
        debugPrint('Firebase unavailable, using background check: $e');
        _pushReady = false;
      }
    }

    await Workmanager().initialize(backgroundDispatcher);
    return launchPayload;
  }

  static String _payloadFrom(Map<String, dynamic> data) {
    final id = data['event_id'];
    return id != null ? 'event:$id' : 'feed';
  }

  // --- on / off --------------------------------------------------------------

  Future<bool> isEnabled() async =>
      (await appStorage.read(key: StoreKeys.notifyEnabled)) != '0';

  /// Asks Android 13+ for permission. Returns whether we may notify.
  Future<bool> requestPermission() async {
    await _initLocal();
    final android = _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return true;
    final granted = await android.requestNotificationsPermission();
    return granted ?? true;
  }

  /// Turn delivery on for the signed-in student.
  Future<void> start(ApiClient api) async {
    if (!await isEnabled()) return;
    final permission = await requestPermission();
    if (permission && updateManifestUrl.isNotEmpty) {
      try {
        await Workmanager().registerPeriodicTask(
          _updateTaskName,
          _updateTaskName,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } catch (e) {
        debugPrint('Background app updates unavailable: $e');
      }
    }

    if (permission) {
      try {
        await Workmanager().registerPeriodicTask(
          _goalTaskName, _goalTaskName,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } catch (_) { /* Android may delay background work. */ }
    }
    // Set the starting point now, so the first check does not announce the
    // whole existing database.
    if (await appStorage.read(key: StoreKeys.notifyCursor) == null) {
      try {
        final start = await api.newForMe();
        await appStorage.write(
          key: StoreKeys.notifyCursor,
          value: '${start.cursor}',
        );
      } on ApiException {
        // Offline right now; the background check will set it later.
      }
    }

    // The background check is always scheduled first. Firebase with a wrong
    // key neither fails nor delivers a token, it just goes quiet, so waiting
    // for an error before falling back would leave the student with nothing.
    await _schedulePeriodicCheck();

    if (!_pushReady) return;
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      // onRegistered delivers the first token and every later refresh. Only
      // once the server has accepted a real token is push proven to work,
      // and only then is the background check switched off.
      await _tokenRefresh?.cancel();
      _tokenRefresh = messaging.onRegistered.listen((token) async {
        try {
          await api.registerDevice(token);
          await Workmanager().cancelByUniqueName(_periodicTaskName);
          debugPrint('instant push active; background check off');
        } catch (e) {
          debugPrint(
            'could not register phone for push, keeping background check: $e',
          );
        }
      });
      await messaging.register().timeout(const Duration(seconds: 30));
    } catch (e) {
      debugPrint('push registration failed, keeping background check: $e');
    }
  }

  Future<void> _schedulePeriodicCheck() => Workmanager().registerPeriodicTask(
    _periodicTaskName,
    _periodicTaskName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    // Keep the existing schedule across app launches instead of
    // resetting the 15-minute clock every time the app opens.
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );

  /// Stop all delivery. Used on sign-out, account deletion and the switch.
  Future<void> stop() async {
    await Workmanager().cancelByUniqueName(_goalTaskName);
    await cancelGoalReminder();
    await appStorage.delete(key: _goalReminderKey);
    await Workmanager().cancelByUniqueName(_updateTaskName);
    await Workmanager().cancelByUniqueName(_periodicTaskName);
    await _tokenRefresh?.cancel();
    _tokenRefresh = null;
    if (_pushReady) {
      try {
        // Invalidates this phone's token, so the server's next send fails as
        // "gone" and it deletes the device record.
        await FirebaseMessaging.instance.unregister();
      } catch (_) {}
    }
  }

  Future<void> setEnabled(bool enabled, ApiClient api) async {
    await appStorage.write(
      key: StoreKeys.notifyEnabled,
      value: enabled ? '1' : '0',
    );
    if (enabled) {
      await start(api);
    } else {
      await stop();
    }
  }

  /// Forget progress on sign-out, so the next student starts fresh.
  Future<void> reset() async {
    await stop();
    await appStorage.delete(key: StoreKeys.notifyCursor);
  }

  // --- the check -------------------------------------------------------------

  /// Ask the server what is new and show it. Safe to call from the background
  /// isolate: it reads everything it needs from storage.
  Future<int> checkForNew() async {
    if (!await isEnabled()) return 0;
    final token = await appStorage.read(key: StoreKeys.token);
    if (token == null || token.isEmpty) return 0;
    final cursorText = await appStorage.read(key: StoreKeys.notifyCursor);

    // A renewed login must be saved, or the app would be signed out the next
    // time it opens (refresh tokens work once).
    final api = ApiClient(
      token: token,
      onSessionChanged: (renewed) =>
          appStorage.write(key: StoreKeys.token, value: renewed),
      // The open app may have renewed the login since this check started.
      readStoredSession: () => appStorage.read(key: StoreKeys.token),
    );
    // Server-planned notifications first: they respect the student's
    // frequency and quiet hours. An older server without them falls back to
    // the client-side "new for me" check below.
    List<Map<String, dynamic>>? planned;
    try {
      planned = await api.myNotifications();
    } on ApiException catch (e) {
      if (e.code != 'PGRST202') rethrow;
    }
    final result = await api.newForMe(afterId: int.tryParse(cursorText ?? ''));
    final activeToken=AuthSession.decode(await appStorage.read(key: StoreKeys.token));
    if(activeToken?.subject==null||activeToken?.subject!=AuthSession.decode(token)?.subject)return 0;
    await appStorage.write(
      key: StoreKeys.notifyCursor,
      value: '${result.cursor}',
    );

    // Independent Pro reminder RPC; basic discovery continues even when
    // the new endpoint is unavailable on an older server.
    try {
      final reminders=await api.dueDeadlineReminders();
      // Do not display if the account switched during the request.
      final current=AuthSession.decode(await appStorage.read(key: StoreKeys.token));
      if(current?.subject != null && current?.subject==AuthSession.decode(token)?.subject) {
        for(final raw in reminders['items'] as List? ?? []) {
          final item=Map<String,dynamic>.from(raw as Map);
          final event=item['event_id'] as int;
          await _show('Upcoming deadline', '${item['title']} · ${item['deadline']} UTC', 'event:$event',
            id: 100000+(event*7+(item['offset_minutes'] as int)).abs()%1000000000);
        }
      }
    }catch(_){}
    // Premium deadline reminders ride along. Shown separately (own id) so
    // a reminder never replaces a "new opportunities" notification.
    final reminder = result.reminder;
    if (reminder != null) {
      await _show(
        reminder.title,
        reminder.body,
        reminder.payload,
        id: _reminderNotificationId,
      );
    }

    if (planned != null) {
      if (planned.isEmpty) return reminder == null ? 0 : 1;
      final message = buildPlannedMessage(planned);
      await _show(message.title, message.body, message.payload);
      return planned.length;
    }
    if (result.count == 0 || result.items.isEmpty) {
      return reminder == null ? 0 : 1;
    }
    final message = buildMessage(result.count, result.items);
    await _show(message.title, message.body, message.payload);
    return result.count;
  }

  /// App releases are independent of opportunity delivery and Firebase.
  /// Android schedules this check when connected (not at precise intervals).
  Future<void> checkForAppUpdate() async {
    if (updateManifestUrl.isEmpty || !await isEnabled()) return;
    final token = await appStorage.read(key: StoreKeys.token);
    if (token == null || token.isEmpty) return;
    final info = await PackageInfo.fromPlatform();
    final installed = int.tryParse(info.buildNumber) ?? 0;
    final update = await checkForUpdate(installedBuild: installed);
    if (update == null) return;
    final announced =
        int.tryParse(
          await appStorage.read(key: StoreKeys.updateNotifiedBuild) ?? '',
        ) ??
        0;
    if (update.build <= announced) return;
    await _initLocal();
    final android = _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (await android?.areNotificationsEnabled() == false) return;
    await _local.show(
      id: _updateNotificationId,
      title: 'Update available',
      body:
          'StudentSphere ${update.version} is ready. Tap to update from GitHub.',
      payload: 'app-update',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _updateChannelId,
          'App updates',
          channelDescription: 'New signed versions of StudentSphere',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
    );
    await appStorage.write(
      key: StoreKeys.updateNotifiedBuild,
      value: '${update.build}',
    );
  }

  Future<void> cancelGoalReminder() async {
    await _initLocal();
    await _local.cancel(id: _goalNotificationId);
  }

  Future<void> checkGoalReminder() async {
    if (!await isEnabled()) return;
    final token = await appStorage.read(key: StoreKeys.token);
    if (token == null || token.isEmpty) return;
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${now.year}-${two(now.month)}-${two(now.day)}';
    final time = '${two(now.hour)}:${two(now.minute)}:00';
    final api = ApiClient(token: token,
      readStoredSession: () => appStorage.read(key: StoreKeys.token),
      onSessionChanged: (renewed) => appStorage.write(key: StoreKeys.token, value: renewed));
    final result = await api.goalReminder(date, time);
    final key = result['key'] as String?;
    if (result['due'] != true || key == null || await appStorage.read(key: _goalReminderKey) == key) return;
    if (await appStorage.read(key: StoreKeys.token) == null) return;
    await _initLocal();
    final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (await android?.areNotificationsEnabled() == false) return;
    await _local.show(id: _goalNotificationId, title: 'Study reminder',
      body: 'You have a learning session planned. Open StudentSphere when ready.',
      payload: 'goals', notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('goal_reminders', 'Study reminders',
          importance: Importance.defaultImportance, priority: Priority.defaultPriority)));
    await appStorage.write(key: _goalReminderKey, value: key);
  }

  /// A sample built from a real item, so a student can confirm notifications
  /// reach them and that tapping one opens the event.
  Future<void> showTest(Event event) async {
    final message = buildMessage(1, [event]);
    await _show(message.title, message.body, message.payload);
  }

  Future<void> _show(
    String title,
    String body,
    String payload, {
    int id = _newItemsNotificationId,
  }) async {
    await _initLocal();
    await _local.show(
      // Same id each time: a newer summary replaces the older one instead of
      // stacking up a pile of notifications.
      id: id,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          'New opportunities',
          importance: Importance.high,
          priority: Priority.high,
          color: Color(0xFF6C8CFF),
          styleInformation: BigTextStyleInformation(''),
        ),
      ),
    );
  }
}
