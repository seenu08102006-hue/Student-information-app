import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/brand.dart';
import 'core/notifications.dart';
import 'core/providers.dart';
import 'router.dart';
import 'features/subscriptions/billing_runtime.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(appSystemUi);
  // The bundled font's licence, shown on the app's licences page.
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Plus Jakarta Sans'], text);
  });

  // The container is made by hand so the notification plugin can be wired to
  // the session before the first frame: a tap on a notification that launched
  // the app must reach the session even though no widget exists yet.
  final notifications = Notifications.instance;
  final container = ProviderContainer(overrides: [
    notificationsProvider.overrideWithValue(notifications),
  ]);
  final session = container.read(sessionProvider.notifier);
  BillingRuntime(container).start();

  String? launchedFrom;
  try {
    launchedFrom = await notifications.init(onOpen: session.openFromNotification);
  } catch (e) {
    // The app must open even if the notification system is unavailable.
    debugPrint('notifications unavailable: $e');
  }

  runApp(UncontrolledProviderScope(
    container: container,
    child: const StudentSphereApp(),
  ));
  // Long enough for the splash animation; no longer than the login check.
  await session.bootstrap(minimumSplash: const Duration(milliseconds: 1700));
  if (launchedFrom != null) session.openFromNotification(launchedFrom);
}

class StudentSphereApp extends ConsumerWidget {
  const StudentSphereApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
