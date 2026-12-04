import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/notifications.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'core/store.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.surface,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final notifications = Notifications.instance;
  final state = AppState(notifications: notifications);
  String? launchedFrom;
  try {
    launchedFrom = await notifications.init(onOpen: state.openFromNotification);
  } catch (e) {
    // The app must open even if the notification system is unavailable.
    debugPrint('notifications unavailable: $e');
  }
  runApp(StudentPulseApp(state: state));
  await state.bootstrap();
  if (launchedFrom != null) state.openFromNotification(launchedFrom);
}

class StudentPulseApp extends StatelessWidget {
  const StudentPulseApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StudentPulse',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          if (!state.isReady) return const _Splash();
          // Swapping the whole subtree on sign-in/out guarantees no screen
          // from the previous session survives into the next one.
          return state.isSignedIn
              ? HomeScreen(key: ValueKey(state.user!.id), state: state)
              : AuthScreen(key: const ValueKey('auth'), state: state);
        },
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(19),
              ),
              child: const Icon(Icons.graphic_eq_rounded,
                  color: Colors.white, size: 34),
            ),
            const SizedBox(height: 18),
            const Text(
              'StudentPulse',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 28),
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
          ],
        ),
      ),
    );
  }
}
