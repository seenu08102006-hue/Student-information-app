import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/brand.dart';
import 'core/notifications.dart';
import 'core/providers.dart';
import 'router.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.surface,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  // The container is made by hand so the notification plugin can be wired to
  // the session before the first frame: a tap on a notification that launched
  // the app must reach the session even though no widget exists yet.
  final notifications = Notifications.instance;
  final container = ProviderContainer(overrides: [
    notificationsProvider.overrideWithValue(notifications),
  ]);
  final session = container.read(sessionProvider.notifier);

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
  await session.bootstrap();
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
