// The sign-in, registration, code and password-reset screens, with the server
// replaced by fakes. Sample data for tests only.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/screens/auth/forgot_password_screen.dart';
import 'package:studentpulse/screens/auth/register_screen.dart';
import 'package:studentpulse/screens/auth/verify_email_screen.dart';
import 'package:studentpulse/ui/theme.dart';
import 'package:studentpulse/ui/widgets.dart';

class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'https://example.supabase.co', anonKey: 'anon');

  int resends = 0;
  final forgot = <String>[];

  @override
  Future<void> resendSignupCode(String email) async => resends++;

  @override
  Future<String> forgotPassword(String email) async {
    forgot.add(email);
    return 'If an account exists for that email, we sent it a code.';
  }
}

class _FakeSession extends SessionNotifier {
  final calls = <String>[];

  @override
  SessionState build() => const SessionState(ready: true, introSeen: true);

  @override
  Future<void> verifySignupCode(String email, String code) async {
    calls.add('verify $email $code');
    if (code != '81561486') throw ApiException('That code is wrong or has expired.');
  }

  @override
  Future<void> resetPassword(String email, String code, String next) async {
    calls.add('reset $email $code $next');
  }
}

late _FakeApi _api;
late _FakeSession _session;

Future<void> _open(WidgetTester tester, Widget screen) async {
  _api = _FakeApi();
  _session = _FakeSession();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      apiProvider.overrideWithValue(_api),
      sessionProvider.overrideWith(() => _session),
    ],
    child: MaterialApp.router(
      theme: buildTheme(),
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('start'))),
        GoRoute(path: '/screen', builder: (_, _) => screen),
        GoRoute(path: '/login', builder: (_, _) => const Scaffold(body: Text('sign in'))),
      ], initialLocation: '/screen'),
    ),
  ));
  await tester.pump();
}

/// Scrolls [text] into view first: the forms are taller than the test screen.
Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pump();
  await tester.tap(find.text(text));
}

/// Ends the test cleanly: the resend countdown is a live timer.
Future<void> _close(WidgetTester tester) => tester.pumpWidget(const SizedBox());

void main() {
  group('email code', () {
    const args = VerifyArgs(email: 'student@example.com');

    testWidgets('a wrong code keeps the screen open with the server reason', (tester) async {
      await _open(tester, const VerifyEmailScreen(args: args));
      await tester.enterText(find.byKey(const Key('code-field')), '00000000');
      await _tap(tester, 'Verify email');
      await tester.pump();
      expect(find.text('That code is wrong or has expired.'), findsOneWidget);
      expect(find.text('Check your email'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('an 8-digit code is sent whole and confirms the account', (tester) async {
      await _open(tester, const VerifyEmailScreen(args: args));
      await tester.enterText(find.byKey(const Key('code-field')), '81561486');
      await _tap(tester, 'Verify email');
      await tester.pump();
      expect(_session.calls, ['verify student@example.com 81561486']);
      expect(find.text('Email confirmed'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('a short code is refused without asking the server', (tester) async {
      await _open(tester, const VerifyEmailScreen(args: args));
      await tester.enterText(find.byKey(const Key('code-field')), '12');
      await _tap(tester, 'Verify email');
      await tester.pump();
      expect(_session.calls, isEmpty);
      expect(find.text('Enter the whole code from the email.'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('a new code can be sent after a minute, then waits again', (tester) async {
      await _open(tester, const VerifyEmailScreen(args: args));
      expect(find.text('Send a new code in 1:00'), findsOneWidget);
      await _tap(tester, 'Send a new code in 1:00');
      await tester.pump();
      expect(_api.resends, 0, reason: 'disabled while counting down');

      await tester.pump(const Duration(seconds: 61));
      await _tap(tester, 'Send a new code');
      await tester.pump();
      expect(_api.resends, 1);
      expect(find.text('A new code is on its way.'), findsOneWidget);
      expect(find.text('Send a new code in 1:00'), findsOneWidget);
      await _close(tester);
    });
  });

  group('password reset', () {
    Future<void> toCodeStep(WidgetTester tester) async {
      await _open(tester, const ForgotPasswordScreen(initialEmail: 'student@example.com'));
      await _tap(tester, 'Send code');
      await tester.pump();
      expect(_api.forgot, ['student@example.com']);
      expect(find.text('Enter the code'), findsOneWidget);
    }

    testWidgets('a bad email is caught before anything is sent', (tester) async {
      await _open(tester, const ForgotPasswordScreen());
      await tester.enterText(find.byType(TextFormField), 'not-an-email');
      await _tap(tester, 'Send code');
      await tester.pump();
      expect(find.text('That does not look like an email address'), findsOneWidget);
      expect(_api.forgot, isEmpty);
      await _close(tester);
    });

    testWidgets('needs the whole code, 8+ characters and a matching repeat', (tester) async {
      await toCodeStep(tester);
      await tester.enterText(find.byKey(const Key('code-field')), '12345678');
      await tester.enterText(find.byKey(const Key('new-password-field')), 'short');
      await tester.enterText(find.byKey(const Key('confirm-password-field')), 'short');
      await _tap(tester, 'Reset password');
      await tester.pump();
      expect(find.text('Use at least 8 characters for the new password.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('new-password-field')), 'long-enough-1');
      await tester.enterText(find.byKey(const Key('confirm-password-field')), 'long-enough-2');
      await _tap(tester, 'Reset password');
      await tester.pump();
      expect(find.text('The two passwords do not match.'), findsOneWidget);
      expect(_session.calls, isEmpty);

      await tester.enterText(find.byKey(const Key('confirm-password-field')), 'long-enough-1');
      await _tap(tester, 'Reset password');
      await tester.pump();
      expect(_session.calls, ['reset student@example.com 12345678 long-enough-1']);
      expect(find.text('Password changed'), findsOneWidget);
      await _close(tester);
    });
  });

  group('registration', () {
    Future<void> fillAccount(WidgetTester tester) async {
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Asha Sample');
      await tester.enterText(fields.at(1), 'student@example.com');
      await tester.enterText(fields.at(2), 'sample-pass-1');
    }

    testWidgets('the account step explains what is missing', (tester) async {
      await _open(tester, const RegisterScreen());
      await _tap(tester, 'Continue');
      await tester.pump();
      expect(find.text('Enter your name'), findsOneWidget);
      expect(find.text('Enter your email'), findsOneWidget);
      expect(find.text('Choose a password'), findsOneWidget);
      expect(find.text('STEP 1 OF 3'), findsOneWidget);
    });

    testWidgets('going back keeps what was typed; skip only while empty', (tester) async {
      await _open(tester, const RegisterScreen());
      await fillAccount(tester);
      await _tap(tester, 'Continue');
      await tester.pumpAndSettle();
      expect(find.text('Tell us about you'), findsOneWidget);
      expect(find.text('STEP 2 OF 3'), findsOneWidget);
      expect(find.text('Skip for now'), findsOneWidget);

      await _tap(tester, '3rd year');
      await tester.pump();
      expect(find.text('Skip for now'), findsNothing, reason: 'something was entered');

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);
      expect(find.text('student@example.com'), findsOneWidget);

      await _tap(tester, 'Continue');
      await tester.pumpAndSettle();
      expect(tester.widget<CategoryChip>(find.widgetWithText(CategoryChip, '3rd year')).selected, isTrue);
    });
  });

  group('skills', () {
    test('blank, repeated (any case) and extra skills are not added', () {
      expect(SkillInput.added(const [], '  '), isEmpty);
      expect(SkillInput.added(const ['Python'], ' python '), ['Python']);
      expect(SkillInput.added(const ['Python'], 'Flutter'), ['Python', 'Flutter']);
      expect(SkillInput.added(const [], 'x' * 60).single.length, 40);
      final full = [for (var i = 0; i < 20; i++) 'skill $i'];
      expect(SkillInput.added(full, 'one more'), full);
    });
  });
}
