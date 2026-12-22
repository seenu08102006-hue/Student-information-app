// Goals, the goal wizard and the assistant at small, common and large phone
// sizes with larger text: no layout overflow, and Android's tap-target and
// label rules. Everything below is SAMPLE DATA for tests only.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/features/ai_assistant/assistant_screen.dart';
import 'package:studentpulse/features/goals/goal_wizard.dart';
import 'package:studentpulse/features/goals/goals_screen.dart';
import 'package:studentpulse/ui/theme.dart';

class _Session extends SessionNotifier {
  @override
  SessionState build() => SessionState(
    ready: true,
    token: 'fixture',
    user: User.fromJson({
      'id': 'u1',
      'name': 'Fixture',
      'email': 'fixture@example.invalid',
      'domains': [],
      'categories': [],
    }),
  );
}

Map<String, dynamic> _goal(String status) => {
  'id': 'g1',
  'domain': 'python',
  'status': status,
  'objective':
      'Build a small Python project and explain the core ideas behind it clearly',
  'duration': 30,
  'start_date': '2026-12-22',
  'daily_minutes': 60,
  'preferences': {
    'course': 'Sample course with a fairly long title',
    'course_platform': 'Sample platform',
    'course_modules': '1. Basics\n2. Loops',
    'course_url': 'https://example.com/course',
  },
  'plan': {
    'outcome': 'Write and explain small programs.',
    'scope_note': 'A short plan builds habits, not mastery.',
    'planned_minutes': 1800,
    'phases': [
      {'topic': 'Basics', 'objective': 'Learn the syntax'},
    ],
    'resources': [
      {
        'id': 'r1',
        'title': 'Official Python tutorial with a long descriptive name',
        'instructor': 'Python Software Foundation',
        'paid': false,
        'verified_at': '2026-12-01',
        'url': 'https://docs.python.org/3/tutorial/',
      },
    ],
    'days': [
      {
        'day_number': 1,
        'date': '2026-12-22',
        'topic': 'Variables and types',
        'learning_objective': 'Use variables and basic types',
        'total_minutes': 60,
        'tasks': [
          {
            'title': 'Read the tutorial chapter on variables',
            'duration_minutes': 30,
            'resource_ids': ['r1'],
            'type': 'study',
          },
          {
            'title': 'Practice exercises',
            'duration_minutes': 30,
            'resource_ids': <String>[],
            'type': 'practice',
          },
        ],
      },
      {
        'day_number': 2,
        'date': '2026-12-23',
        'topic': 'Rest day',
        'learning_objective': 'Rest',
        'total_minutes': 0,
        'tasks': <Map<String, dynamic>>[],
      },
    ],
  },
  'progress': [
    {'day': 1, 'task': 0, 'state': 'completed'},
  ],
};

class _GoalsApi extends ApiClient {
  _GoalsApi({this.goalsList = const [], this.offline = false});

  final List<Map<String, dynamic>> goalsList;
  final bool offline;

  @override
  Future<Map<String, dynamic>> goals() async {
    if (offline) throw ApiException('Offline');
    return {'items': goalsList};
  }

  @override
  Future<Map<String, dynamic>> goalActivity(String id) async => {
    'sessions': <Map<String, dynamic>>[],
    'resources': <Map<String, dynamic>>[],
  };

  @override
  Future<Map<String, dynamic>> goalFile(
    String goal,
    String action, {
    String? id,
    String? name,
    String? mime,
    String? content,
  }) async => {'items': <Map<String, dynamic>>[]};
}

class _AssistantApi extends ApiClient {
  @override
  Future<Map<String, dynamic>> assistantManage(
    String action, [
    Map<String, dynamic> data = const {},
  ]) async {
    switch (action) {
      case 'settings':
        return {
          'enabled': true,
          'configured_provider': 'mock',
          'privacy': {
            'provider': 'mock',
            'adult_confirmed': true,
            'history': true,
            'personalization': true,
          },
          'features': [
            {
              'id': 'ai_assistant',
              'enabled': true,
              'allowed': true,
              'remaining': 5,
              'period': 'day',
            },
          ],
        };
      case 'create':
        return {'id': 'thread', 'title': 'New conversation', ...data};
      case 'messages':
        return {
          'thread': {'id': 'thread', 'title': 'Learning'},
          'items': [],
        };
      default:
        return {'ok': true};
    }
  }
}

Widget _host(Widget child, ApiClient api, double scale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_Session.new),
    apiProvider.overrideWithValue(api),
  ],
  child: MaterialApp(
    theme: buildTheme(),
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: app!,
    ),
    home: child,
  ),
);

Future<void> _size(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

const _phones = {
  'small': Size(320, 640),
  'common': Size(360, 740),
  'large': Size(412, 915),
};

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final entry in _phones.entries) {
    for (final scale in [1.0, 1.3]) {
      final name = '${entry.key} phone at ${(scale * 100).round()}% text';

      testWidgets('goals: every tab fits a $name', (tester) async {
        await _size(tester, entry.value);
        await tester.pumpWidget(
          _host(
            const GoalsScreen(),
            _GoalsApi(goalsList: [_goal('active')]),
            scale,
          ),
        );
        await _settle(tester);
        for (final tab in [
          'Overview',
          'Today',
          'Roadmap',
          'Resources',
          'Calendar',
          'Analytics',
        ]) {
          final chip = find.widgetWithText(ChoiceChip, tab);
          await tester.ensureVisible(chip);
          await tester.tap(chip);
          await _settle(tester);
          expect(tester.takeException(), isNull, reason: '$tab tab');
        }
        await _leave(tester);
      });

      testWidgets('goals: empty and offline states fit a $name', (tester) async {
        await _size(tester, entry.value);
        await tester.pumpWidget(
          _host(const GoalsScreen(), _GoalsApi(), scale),
        );
        await _settle(tester);
        expect(find.text('Create goal'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _leave(tester);

        await tester.pumpWidget(
          _host(const GoalsScreen(), _GoalsApi(offline: true), scale),
        );
        await _settle(tester);
        expect(find.textContaining('Unable to connect'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _leave(tester);
      });

      testWidgets('goal wizard steps fit a $name', (tester) async {
        await _size(tester, entry.value);
        await tester.pumpWidget(
          _host(GoalWizard(onGenerate: (_, _) async {}), _GoalsApi(), scale),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(TextField).first, 'Python');
        await _settle(tester);
        await tester.tap(find.text('Python Programming'));
        await _settle(tester);
        await tester.tap(find.text('Continue'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await _leave(tester);
      });

      testWidgets('assistant fits a $name', (tester) async {
        await _size(tester, entry.value);
        await tester.pumpWidget(
          _host(const AssistantScreen(), _AssistantApi(), scale),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await _leave(tester);
      });
    }
  }

  group('Android accessibility rules', () {
    testWidgets('goals overview and today have labelled 48 dp targets', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _size(tester, _phones['common']!);
      await tester.pumpWidget(
        _host(
          const GoalsScreen(),
          _GoalsApi(goalsList: [_goal('active')]),
          1.0,
        ),
      );
      await _settle(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Today'));
      await _settle(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await _leave(tester);
      semantics.dispose();
    });

    testWidgets('assistant has labelled 48 dp targets', (tester) async {
      final semantics = tester.ensureSemantics();
      await _size(tester, _phones['common']!);
      await tester.pumpWidget(
        _host(const AssistantScreen(), _AssistantApi(), 1.0),
      );
      await _settle(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await _leave(tester);
      semantics.dispose();
    });

    testWidgets('goal wizard has labelled 48 dp targets', (tester) async {
      final semantics = tester.ensureSemantics();
      await _size(tester, _phones['common']!);
      await tester.pumpWidget(
        _host(GoalWizard(onGenerate: (_, _) async {}), _GoalsApi(), 1.0),
      );
      await _settle(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await _leave(tester);
      semantics.dispose();
    });
  });
}
