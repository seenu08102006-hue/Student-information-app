import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/screens/code_dialog.dart';

void main() {
  Future<Future<String?> Function()> open(WidgetTester tester,
      {required Future<String?> Function(String, String) onSubmit,
      Future<String?> Function()? onResend,
      bool askNewPassword = false}) async {
    String? result;
    var closed = false;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showDialog<String>(
              context: context,
              builder: (_) => CodeDialog(
                title: 'Check your email',
                message: 'We sent a code.',
                onSubmit: onSubmit,
                onResend: onResend ?? () async => null,
                askNewPassword: askNewPassword,
              ),
            );
            closed = true;
          },
          child: const Text('open'),
        ),
      ),
    ));
    return () async => closed ? result : '__still_open__';
  }

  testWidgets('wrong code keeps the dialog open and shows the server message',
      (tester) async {
    final read = await open(tester,
        onSubmit: (code, _) async => code == '123456' ? null : 'That code is wrong.');
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('code-field')), '000000');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('That code is wrong.'), findsOneWidget);
    expect(await read(), '__still_open__');

    await tester.enterText(find.byKey(const Key('code-field')), '123456');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.byType(CodeDialog), findsNothing);
    expect(await read(), '123456');
  });

  testWidgets('an 8-digit Supabase code is accepted whole', (tester) async {
    String? sent;
    final read = await open(tester, onSubmit: (code, _) async {
      sent = code;
      return null;
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('code-field')), '81561486');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(sent, '81561486');
    expect(await read(), '81561486');
  });

  testWidgets('short code is refused without calling the server', (tester) async {
    var calls = 0;
    await open(tester, onSubmit: (_, _) async {
      calls++;
      return null;
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('code-field')), '12');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('Enter the whole code from the email.'), findsOneWidget);
  });

  testWidgets('reset mode requires a new password of 8+ characters',
      (tester) async {
    String? sentPassword;
    await open(tester, askNewPassword: true, onSubmit: (_, password) async {
      sentPassword = password;
      return null;
    });
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('code-field')), '123456');
    await tester.enterText(find.byKey(const Key('new-password-field')), 'short');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(sentPassword, isNull);
    await tester.enterText(
        find.byKey(const Key('new-password-field')), 'long-enough-pass');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(sentPassword, 'long-enough-pass');
  });

  testWidgets('resend shows confirmation', (tester) async {
    await open(tester, onSubmit: (_, _) async => null, onResend: () async => null);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send a new code'));
    await tester.pumpAndSettle();
    expect(find.text('A new code is on its way.'), findsOneWidget);
  });
}
