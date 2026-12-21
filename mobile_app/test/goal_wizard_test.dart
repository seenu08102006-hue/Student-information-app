import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/features/goals/goal_wizard.dart';

void main() {
  test('goal keys are UUID-shaped and unique', () {
    final keys = List.generate(50, (_) => goalRequestKey());
    expect(keys.toSet().length, 50);
    expect(keys.every((v) => RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(v)), isTrue);
    expect(goalDate(DateTime(2026, 12, 4)), '2026-12-04');
  });

  testWidgets('wizard requires a single domain before continuing', (tester) async {
    await tester.pumpWidget(MaterialApp(home: GoalWizard(aiAllowed: false, onGenerate: (_, _, _) async {})));
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.text('Check the required fields and allowed range.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Python');
    await tester.pump();
    await tester.tap(find.text('Python Programming'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.text('What do you want to achieve?'), findsOneWidget);
  });
}
