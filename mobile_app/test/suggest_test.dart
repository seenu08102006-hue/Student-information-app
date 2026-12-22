import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/screens/suggest_screen.dart';
import 'package:studentpulse/ui/theme.dart';

class _Api extends ApiClient {
  Map<String, dynamic>? submitted;
  List<String>? requested;
  @override
  Future<void> submitOpportunity(Map<String, dynamic> data) async => submitted = data;
  @override
  Future<bool> requestPublisher(String organization, String website, String domain) async {
    requested = [organization, website, domain];
    return domain == 'sample-univ.edu';
  }
}

Widget _host(_Api api, Widget child, {double scale = 1.0}) => ProviderScope(
      overrides: [apiProvider.overrideWithValue(api)],
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: app!,
        ),
        home: child,
      ),
    );

void main() {
  testWidgets('an insecure link is refused before anything is sent', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api, const SuggestScreen(category: 'quiz')));
    await tester.enterText(find.byType(TextFormField).at(0), 'Sample National Quiz');
    await tester.enterText(find.byType(TextFormField).at(1), 'http://quiz.example.org');
    await tester.tap(find.text('Send for review'));
    await tester.pump();
    expect(find.text('Use the official https:// link'), findsOneWidget);
    expect(api.submitted, isNull);
  });

  testWidgets('a valid suggestion is sent for review with its category', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api, const SuggestScreen(category: 'quiz')));
    await tester.enterText(find.byType(TextFormField).at(0), 'Sample National Quiz');
    await tester.enterText(find.byType(TextFormField).at(1), 'https://quiz.example.org/2027');
    await tester.ensureVisible(find.text('Send for review'));
    await tester.tap(find.text('Send for review'));
    await tester.pumpAndSettle();
    expect(api.submitted?['category'], 'quiz');
    expect(api.submitted?['url'], 'https://quiz.example.org/2027');
    expect(find.textContaining('after a review'), findsOneWidget);
  });

  testWidgets('organizers learn whether their email matched the domain', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api, const SuggestScreen(organizer: true)));
    await tester.enterText(find.byType(TextFormField).at(0), 'Sample University');
    await tester.enterText(find.byType(TextFormField).at(1), 'https://sample-univ.edu');
    await tester.enterText(find.byType(TextFormField).at(2), 'Sample-Univ.edu');
    await tester.ensureVisible(find.text('Request verification'));
    await tester.tap(find.text('Request verification'));
    await tester.pumpAndSettle();
    expect(api.requested, ['Sample University', 'https://sample-univ.edu', 'sample-univ.edu']);
    expect(find.textContaining('speeds up verification'), findsOneWidget);
  });

  testWidgets('the form fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(_Api(), const SuggestScreen(), scale: 1.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
