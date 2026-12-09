import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/models.dart';
import 'core/providers.dart';
import 'screens/auth_screen.dart';
import 'screens/calendar_tab.dart';
import 'screens/event_detail.dart';
import 'screens/home_screen.dart';
import 'screens/interests_screen.dart';
import 'screens/premium_screen.dart';
import 'screens/profile_tab.dart';
import 'screens/settings_screen.dart';
import 'ui/theme.dart';

/// Screens reachable without an account.
const _publicPaths = {'/login', '/settings', '/interests'};

/// Where the signed-in/out state sends the app, or null to stay put.
///
/// Pure function of the session and the current path, so it can be tested
/// without any widgets.
String? redirectFor({required SessionState session, required String path}) {
  if (!session.ready) return path == '/splash' ? null : '/splash';
  if (!session.isSignedIn) {
    // Signed out people may sign in, change the server address, and pick
    // interests while signing up. Everything else goes to sign-in.
    return _publicPaths.contains(path) ? null : '/login';
  }
  // Signed in: the splash and sign-in screens have nothing left to do.
  if (path == '/splash' || path == '/login') return '/home';
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  // GoRouter re-runs its redirect whenever this changes: bump it when the
  // session does, so signing in or out moves the app by itself.
  final refresh = ValueNotifier<int>(0);
  ref.listen<SessionState>(sessionProvider, (previous, next) {
    if (previous?.ready != next.ready ||
        previous?.isSignedIn != next.isSignedIn) {
      refresh.value++;
    }
  });
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) => redirectFor(
      session: ref.read(sessionProvider),
      path: state.uri.path,
    ),
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const AuthScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(
        path: '/interests',
        builder: (_, state) =>
            InterestsScreen(args: state.extra! as InterestsArgs),
      ),
      GoRoute(path: '/premium', builder: (_, _) => const PremiumScreen()),
      GoRoute(
        path: '/event/:id',
        builder: (_, state) => EventDetailScreen(
          eventId: int.parse(state.pathParameters['id']!),
          // Present when opened from a list; absent when opened from a
          // notification, in which case the screen loads it.
          initial: state.extra is Event ? state.extra! as Event : null,
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, _) => const FeedTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/explore', builder: (_, _) => const ExploreTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/calendar', builder: (_, _) => const CalendarTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/saved', builder: (_, _) => const SavedTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/profile', builder: (_, _) => const ProfileTab()),
          ]),
        ],
      ),
    ],
    // A stale link or a bad path lands somewhere sensible, never on a red screen.
    errorBuilder: (_, _) => const SplashScreen(),
  );
  ref.onDispose(router.dispose);
  return router;
});

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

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
            const SizedBox(height: 6),
            const Text('Never miss an opportunity.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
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
