import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/screens/admin_screen.dart';
import 'package:studentpulse/ui/theme.dart';

class _Api extends ApiClient {
  _Api({this.refuse = false});
  final bool refuse;
  final calls = <String>[];

  @override
  Future<Map<String, dynamic>> adminOverview() async {
    if (refuse) throw ApiException('Only an administrator can do this.', statusCode: 403);
    return {
      'sources': {'active': 33, 'failing': 1, 'awaiting': 16},
      'items': {'discovered_today': 12, 'updated_today': 3, 'expired': 2},
      'alerts': ['Source failing: Codeforces contests'],
      'coverage': [{'category': 'internship', 'items': 40, 'sources': 14}],
      'source_list': [
        {'id': 'codeforces', 'name': 'Codeforces contests', 'permission_status': 'permitted',
         'health': 'failing', 'enabled': true, 'availability_7d': 70, 'last_success_at': null},
        {'id': 'kaggle', 'name': 'Kaggle competitions', 'permission_status': 'awaiting_credentials',
         'permission_note': 'Official API requires an account API key.', 'enabled': false},
      ],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> adminReports() async => [];
  @override
  Future<Map<String, dynamic>> adminQueue() async => {
        'submissions': [],
        'publisher_requests': [
          {'id': 5, 'organization': 'Sample College', 'domain': 'sample-college.ac.in', 'email_domain_match': true},
        ],
        'category_checks': [
          {'id': 77, 'title': 'Sample Quiz and Scholarship notice', 'category': 'quiz',
           'category_label': 'Quizzes', 'source': 'aicte_notices',
           'reason': 'Notice mentions quiz and scholarship; filed as quiz'},
        ],
      };
  @override
  Future<void> adminReviewCategory(int eventId, {String? category}) async =>
      calls.add('category:$eventId:$category');
  @override
  Future<void> adminSetSource(String id, {bool? enabled, bool retry = false}) async =>
      calls.add('source:$id:$enabled:$retry');
  @override
  Future<Map<String, dynamic>> adminReviewPublisher(int id, {required bool approve}) async {
    calls.add('publisher:$id:$approve');
    return {'id': 'pub-uuid', 'signing_secret': 'f' * 64};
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
        home: const AdminScreen(),
      ),
    );

void main() {
  testWidgets('overview shows alerts and counts', (tester) async {
    await tester.pumpWidget(_host(_Api()));
    await tester.pumpAndSettle();
    expect(find.text('Source failing: Codeforces contests'), findsOneWidget);
    expect(find.text('Found today'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('sources can be switched off and permission notes are shown', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sources'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Official API requires an account API key'), findsOneWidget);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(api.calls, contains('source:codeforces:false:false'));
  });

  testWidgets('verifying an organization shows its secret once', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review queue'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Verify organization'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('publisher:5:true'));
    expect(find.textContaining('f' * 64), findsOneWidget);
  });

  testWidgets('a refused account sees "Not available"', (tester) async {
    await tester.pumpWidget(_host(_Api(refuse: true)));
    await tester.pumpAndSettle();
    expect(find.text('Not available'), findsOneWidget);
  });

  testWidgets('admin fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(_Api(), scale: 1.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('uncertain categories can be confirmed or re-filed', (tester) async {
    final api = _Api();
    await tester.pumpWidget(_host(api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review queue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Notice mentions quiz and scholarship'), findsOneWidget);
    await tester.tap(find.byTooltip('Category is right'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('File under another category'));
    await tester.pumpAndSettle();
    expect(find.text('Quizzes'), findsNothing); // its current category is not offered
    await tester.tap(find.text('Scholarships'));
    await tester.pumpAndSettle();
    expect(api.calls, containsAllInOrder(['category:77:null', 'category:77:scholarship']));
  });
}
