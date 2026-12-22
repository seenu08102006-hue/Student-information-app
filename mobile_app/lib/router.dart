import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/models.dart';
import 'features/goals/goals_screen.dart';
import 'features/ai_assistant/assistant_screen.dart';
import 'features/ai_assistant/assistant_models.dart';
import 'core/providers.dart';
import 'screens/auth/forgot_password_screen.dart';
import 'screens/admin_screen.dart';
import 'screens/notify_settings_screen.dart';
import 'screens/suggest_screen.dart';
import 'screens/auth/register_screen.dart';
import 'screens/auth/sign_in_screen.dart';
import 'screens/auth/verify_email_screen.dart';
import 'screens/calendar_tab.dart';
import 'screens/event_detail.dart';
import 'screens/explore_tab.dart';
import 'screens/for_you_screen.dart';
import 'screens/home_screen.dart';
import 'screens/interests_screen.dart';
import 'screens/notifications_tab.dart';
import 'screens/onboarding_screen.dart';
import 'screens/premium_screen.dart';
import 'screens/profile_setup_screen.dart';
import 'screens/profile_tab.dart';
import 'screens/saved_tab.dart';
import 'screens/settings_screen.dart';
import 'screens/splash_screen.dart';

export 'screens/splash_screen.dart' show SplashScreen;

/// Screens reachable without an account.
const _publicPaths = {'/login', '/register', '/verify', '/forgot', '/settings', '/interests'};

/// Screens with nothing left to do once signed in.
const _signedOutOnly = {'/splash', '/welcome', '/login', '/register', '/verify', '/forgot'};

/// Where the signed-in/out state sends the app, or null to stay put.
///
/// Pure function of the session and the current path, so it can be tested
/// without any widgets.
String? redirectFor({required SessionState session, required String path}) {
  if (!session.ready) return path == '/splash' ? null : '/splash';
  if (!session.isSignedIn) {
    // First launch on this phone: the onboarding slides, once.
    if (!session.introSeen) return path == '/welcome' ? null : '/welcome';
    // Signed out people may sign in, register (with its code and domains),
    // reset a password, and change the server address. Everything else goes
    // to sign-in.
    return _publicPaths.contains(path) ? null : '/login';
  }
  // Signed in: splash, onboarding, sign-in and sign-up are done with.
  if (_signedOutOnly.contains(path)) return '/home';
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  // GoRouter re-runs its redirect whenever this changes: bump it when the
  // session does, so signing in or out moves the app by itself.
  final refresh = ValueNotifier<int>(0);
  ref.listen<SessionState>(sessionProvider, (previous, next) {
    if (previous?.ready != next.ready ||
        previous?.isSignedIn != next.isSignedIn ||
        previous?.introSeen != next.introSeen) {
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
      GoRoute(
        path: '/splash',
        pageBuilder: (_, _) => const NoTransitionPage(child: SplashScreen()),
      ),
      GoRoute(
        path: '/welcome',
        pageBuilder: (_, state) => _fade(state, const OnboardingScreen()),
      ),
      GoRoute(path: '/login', pageBuilder: (_, state) => _fade(state, const SignInScreen())),
      GoRoute(path: '/register', pageBuilder: (_, state) => _fade(state, const RegisterScreen())),
      GoRoute(
        path: '/verify',
        // Without an address there is nothing to verify: back to sign-in.
        redirect: (_, state) => state.extra is VerifyArgs ? null : '/login',
        builder: (_, state) => VerifyEmailScreen(args: state.extra! as VerifyArgs),
      ),
      GoRoute(
        path: '/forgot',
        builder: (_, state) =>
            ForgotPasswordScreen(initialEmail: state.extra is String ? state.extra! as String : ''),
      ),
      GoRoute(path: '/profile/edit', builder: (_, _) => const ProfileEditScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(
        path: '/interests',
        builder: (_, state) => InterestsScreen(args: state.extra! as InterestsArgs),
      ),
      GoRoute(path: '/assistant', builder: (_, state) => AssistantScreen(initial: state.extra is AssistantContext ? state.extra! as AssistantContext : const AssistantContext())),
      GoRoute(path: '/goals', builder: (_, _) => const GoalsScreen()),
      GoRoute(path: '/premium', builder: (_, _) => const PremiumScreen()),
      GoRoute(
        path: '/suggest',
        builder: (_, state) => SuggestScreen(category: state.extra is String ? state.extra! as String : null),
      ),
      GoRoute(path: '/publish', builder: (_, _) => const SuggestScreen(organizer: true)),
      GoRoute(path: '/notification-settings', builder: (_, _) => const NotifySettingsScreen()),
      GoRoute(path: '/admin', builder: (_, _) => const AdminScreen()),
      GoRoute(path: '/for-you', builder: (_, _) => const ForYouScreen()),
      GoRoute(path: '/calendar', builder: (_, _) => const CalendarTab()),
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
        pageBuilder: (_, state, shell) => _fade(state, AppShell(navigationShell: shell)),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, _) => const HomeTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/explore', builder: (_, _) => const ExploreTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/saved', builder: (_, _) => const SavedTab()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/notifications', builder: (_, _) => const NotificationsTab()),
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

/// Cross-fade for the big moves (splash to onboarding, sign-in to home).
CustomTransitionPage<void> _fade(GoRouterState state, Widget child) => CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 320),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
