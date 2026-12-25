import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/notifications.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/screens/notify_settings_screen.dart';
import 'package:studentpulse/ui/theme.dart';

class _Api extends ApiClient {
  Map<String, dynamic> stored = {'frequency': 'immediate', 'quiet_start': null, 'quiet_end': null};
  Map<String, dynamic>? saved;
  @override
  Future<Map<String, dynamic>> notifySettings() async => stored;
  @override
  Future<Map<String, dynamic>> setNotifySettings(Map<String, dynamic> settings) async {
    saved = settings;
    return settings;
  }
}

Widget _host(_Api api, {double scale = 1.0}) => ProviderScope(
      overrides: [apiProvider.overrideWithValue(api)],
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: app!,
        ),
        home: const NotifySettingsScreen(),
      ),
    );

void main() {
  test('planned notifications read naturally', () {
    final one = buildPlannedMessage([
      {'event_id': 4, 'kind': 'new', 'title': 'Sample AI Hackathon', 'category_label': 'Hackathons'},
    ]);
    expect(one.title, 'New hackathons');
    expect(one.payload, 'event:4');
    final change = buildPlannedMessage([
      {'event_id': 9, 'kind': 'deadline_extended', 'title': 'Sample Workshop'},
    ]);
    expect(change.title, 'Deadline extended');
    final many = buildPlannedMessage([
      for (var i = 0; i < 4; i++) {'event_id': i, 'kind': 'new', 'title': 'Item $i', 'category_label': 'News'},
    ]);
    expect(many.title, '4 updates for you');
    expect(many.body, 'Item 0; Item 1 and 2 more');
    expect(many.payload, 'tab:notifications');
    expect(buildPlannedMessage(const []).payload, 'feed');
    final followed = buildPlannedMessage([
      {'event_id': 12, 'kind': 'category_available', 'title': 'Sample merit scholarship', 'category_label': 'Scholarships'},
    ]);
    expect(followed.title, 'Now available: Scholarships');
    expect(followed.payload, 'event:12');
    final mixed = buildPlannedMessage([
      for (var i = 0; i < 3; i++) {'event_id': i, 'kind': 'new', 'title': 'Paper $i', 'category_label': 'Research papers'},
      {'event_id': 30, 'kind': 'category_available', 'title': 'Sample quiz', 'category_label': 'Quizzes'},
    ]);
    expect(mixed.title, 'Now available: Quizzes');
    expect(mixed.body, 'Sample quiz and 3 more updates');
    expect(mixed.payload, 'event:30');
  });

  testWidgets('choosing a daily digest with quiet hours saves both', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily digest'));
    await tester.tap(find.text('Quiet hours'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.saved, {'frequency': 'daily', 'quiet_start': 22, 'quiet_end': 7, 'modes': [], 'places': []});
  });

  testWidgets('how and where a student can take part are saved', (tester) async {
    final api = _Api()
      ..stored = {'frequency': 'immediate', 'modes': ['online'], 'places': ['Hyderabad']};
    await tester.pumpWidget(_host(api));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Hyderabad'), findsOneWidget);
    await tester.ensureVisible(find.text('In person'));
    await tester.tap(find.text('In person'));
    await tester.enterText(find.byType(TextField), 'Hyd%');
    await tester.tap(find.byTooltip('Add place'));
    await tester.pumpAndSettle();
    expect(find.textContaining('letters only'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hyderabad');
    await tester.tap(find.byTooltip('Add place'));
    await tester.pumpAndSettle();
    expect(find.text('Already added.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  Ranga   Reddy ');
    await tester.tap(find.byTooltip('Add place'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove Hyderabad'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.saved?['modes'], ['offline', 'online']);
    expect(api.saved?['places'], ['Ranga Reddy']);
  });

  testWidgets('settings fit a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _Api()..stored = {'frequency': 'weekly', 'quiet_start': 23, 'quiet_end': 6};
    await tester.pumpWidget(_host(api, scale: 1.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('From'), findsOneWidget);
  });
}
