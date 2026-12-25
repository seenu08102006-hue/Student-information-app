// Renders the redesigned screens at small, common and large phone sizes, and
// with larger text, and fails on any layout overflow. With SCREENSHOT_DIR set
// it also saves a PNG of each, for looking at the real UI:
//
//   $env:SCREENSHOT_DIR="C:\temp\shots"; flutter test test/ui_screens_test.dart
//
// Everything below is SAMPLE DATA for tests only. The app never shows it.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/models.dart';
import 'package:studentpulse/core/api.dart';
import 'package:studentpulse/core/coverage.dart';
import 'package:studentpulse/screens/explore_tab.dart';
import 'package:studentpulse/screens/saved_tab.dart';
import 'package:studentpulse/screens/event_detail.dart';
import 'package:studentpulse/core/providers.dart';
import 'package:studentpulse/core/repository.dart';
import 'package:studentpulse/screens/auth/forgot_password_screen.dart';
import 'package:studentpulse/screens/auth/register_screen.dart';
import 'package:studentpulse/screens/auth/sign_in_screen.dart';
import 'package:studentpulse/screens/auth/verify_email_screen.dart';
import 'package:studentpulse/screens/home_screen.dart';
import 'package:studentpulse/screens/interests_screen.dart';
import 'package:studentpulse/screens/notifications_tab.dart';
import 'package:studentpulse/screens/onboarding_screen.dart';
import 'package:studentpulse/screens/profile_setup_screen.dart';
import 'package:studentpulse/screens/premium_screen.dart';
import 'package:studentpulse/screens/splash_screen.dart';
import 'package:studentpulse/ui/theme.dart';
import 'package:studentpulse/ui/widgets.dart';

final _shot = GlobalKey();

Event _sample(
  int id,
  String category,
  String title, {
  List<String> domains = const ['ai'],
  List<String> labels = const ['Artificial Intelligence'],
  Duration? closesIn,
  Duration age = const Duration(hours: 20),
  String organizer = 'Sample organiser',
  String mode = '',
  String prize = '',
  bool saved = false,
}) => Event.fromJson({
  'id': id,
  'title': title,
  'summary':
      'Sample description used only by the UI tests to check that '
      'long text wraps and truncates cleanly on every screen size.',
  'url': 'https://example.com/$id',
  'source': 'sample',
  'source_label': 'Sample source',
  'category': category,
  'category_label': {
    'hackathon': 'Hackathons',
    'contest': 'Coding contests',
    'research': 'Research papers',
    'news': 'Tech news',
  }[category],
  'domains': domains,
  'domain_labels': labels,
  'organizer': organizer,
  'mode': mode,
  'prize': prize,
  'verified': true,
  'first_seen_at': DateTime.now().subtract(age).toUtc().toIso8601String(),
  'deadline': closesIn == null
      ? null
      : DateTime.now().add(closesIn).toUtc().toIso8601String(),
  'bookmarked': saved,
});

FeedPage _page(List<Event> items) => FeedPage(
  items: items,
  page: 1,
  pageSize: 20,
  total: items.length + 40,
  hasMore: false,
);

class _SampleRepository implements OpportunityRepository {
  @override
  Future<FeedPage> recommended({
    String? category,
    int page = 1,
    int pageSize = 20,
  }) async => _page(switch (category) {
    null => [
      _sample(
        1,
        'hackathon',
        'Sample AI Hackathon for Students',
        closesIn: const Duration(days: 3),
        mode: 'online',
      ),
      _sample(
        2,
        'contest',
        'Sample Weekly Coding Contest',
        closesIn: const Duration(hours: 30),
      ),
      _sample(3, 'research', 'Sample paper on efficient language models'),
    ],
    'hackathon' => [
      _sample(
        4,
        'hackathon',
        'Sample Climate Tech Hackathon',
        mode: 'online',
        closesIn: const Duration(days: 12),
      ),
      _sample(
        5,
        'hackathon',
        'Sample Campus Build Weekend with a long name',
        prize: r'$1,000',
        domains: const ['web'],
        labels: const ['Web Development'],
      ),
    ],
    'news' => [
      _sample(
        6,
        'news',
        'Sample headline about a new open-source developer tool',
        domains: const ['cse'],
        labels: const ['Computer Science'],
      ),
      _sample(
        7,
        'news',
        'Sample headline about robotics research',
        age: const Duration(days: 2),
      ),
    ],
    'research' => [
      _sample(
        8,
        'research',
        'Sample paper: a study of graph neural networks for chemistry',
        organizer: 'A. Author, B. Author, C. Author',
      ),
    ],
    _ => const [],
  });

  @override
  Future<FeedPage> upcoming({int days = 30, int pageSize = 50}) async => _page([
    _sample(
      9,
      'hackathon',
      'Sample deadline this week',
      closesIn: const Duration(days: 2),
    ),
    _sample(
      10,
      'contest',
      'Sample contest registration closes',
      closesIn: const Duration(days: 6),
      domains: const ['cse'],
      labels: const ['Computer Science'],
    ),
  ]);

  @override
  Future<FeedPage> saved({
    String? category,
    int page = 1,
    int pageSize = 20,
  }) async => _page([
    _sample(
      11,
      'hackathon',
      'Sample saved hackathon',
      closesIn: const Duration(days: 1),
      saved: true,
    ),
  ]);

  @override
  Future<FeedPage> search({
    String? query,
    String? category,
    String? domain,
    String? mode,
    DateTime? from,
    DateTime? to,
    int page = 1,
    int pageSize = 20,
  }) => recommended(category: category, page: page, pageSize: pageSize);

  @override
  Future<void> setSaved(int eventId, bool saved) async {}
}

class _SignedIn extends SessionNotifier {
  @override
  SessionState build() => SessionState(
    ready: true,
    token: 't',
    introSeen: true,
    user: User.fromJson({
      'id': 'u1',
      'email': 'student@example.com',
      'name': 'Asha Sample',
      'domains': ['ai', 'data_science'],
      'categories': <String>[],
    }),
  );
}

/// The collector's real domain list (backend/app/processing/taxonomy.py).
final _taxonomy = Taxonomy(
  freeDomainLimit: 3,
  domains: [
    for (final (key, label) in const [
      ('ai', 'Artificial Intelligence'),
      ('data_science', 'Data Science'),
      ('cse', 'Computer Science'),
      ('web', 'Web Development'),
      ('mobile', 'Mobile Development'),
      ('cybersecurity', 'Cybersecurity'),
      ('cloud', 'Cloud & DevOps'),
      ('blockchain', 'Blockchain'),
      ('ece', 'Electronics & Communication'),
      ('eee', 'Electrical Engineering'),
      ('mechanical', 'Mechanical Engineering'),
      ('civil', 'Civil Engineering'),
      ('robotics', 'Robotics & IoT'),
      ('aerospace', 'Aerospace & Space'),
      ('biotech', 'Biotechnology'),
      ('medical', 'Medical & Healthcare'),
      ('commerce', 'Commerce & Finance'),
      ('management', 'Business & Management'),
      ('design', 'Design & UI/UX'),
      ('law', 'Law'),
      ('general', 'General / Open to all'),
    ])
      TaxonomyEntry(key, label),
  ],
  categories: [
    for (final (key, label) in const [
      ('hackathon', 'Hackathons'),
      ('quiz', 'Quizzes'),
      ('contest', 'Coding contests'),
      ('internship', 'Internships'),
      ('scholarship', 'Scholarships'),
      ('research', 'Research papers'),
      ('workshop', 'Workshops'),
      ('conference', 'Conferences'),
      ('news', 'Tech news'),
    ])
      TaxonomyEntry(key, label),
  ],
);

class _DiscoveryApi extends ApiClient {
  @override
  Future<Taxonomy> taxonomy() async => _taxonomy;

  @override
  Future<void> markSeen(int id) async {}
}

/// Scholarships connected but empty; records "Notify me" requests.
class _WatchApi extends _DiscoveryApi {
  final requests = <String>[];
  final watching = <String>{};
  @override
  Future<List<CategoryStatus>> categoryStatus() async => const [
        CategoryStatus(category: 'scholarship', sources: 1, healthy: 1, failing: 0, pending: 3, items: 0),
      ];
  @override
  Future<Set<String>> myCategoryWatches() async => {...watching};
  @override
  Future<void> watchCategory(String category, {bool on = true}) async {
    requests.add('$category:$on');
    on ? watching.add(category) : watching.remove(category);
  }
}

class _SubscriptionApi extends ApiClient {
  @override
  Future<Map<String,dynamic>> entitlementStatus() async => {
    'account_binding':'opaque-test-binding','verified_at':DateTime.now().toIso8601String(),
    'is_premium':false,'payments_enabled':false,'premium_until':null,
    'features':[{'id':'learning_reports','name':'Learning reports','description':'Weekly and monthly study summaries','available':false}],
  };
}

Future<void> _loadFonts() async {
  final manifest = json.decode(
    await rootBundle.loadString('FontManifest.json'),
  ) as List<dynamic>;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font
        in (family['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

const _sizes = <(String, Size)>[
  ('small', Size(320, 640)),
  ('common', Size(360, 800)),
  ('large', Size(412, 915)),
];

Future<void> _show(
  WidgetTester tester,
  Widget screen, {
  required Size size,
  double textScale = 1,
  List overrides = const [],
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  await tester.pumpWidget(
    ProviderScope(
      // A fresh scope per render: overrides may differ between calls.
      key: UniqueKey(),
      overrides: [
        opportunityRepositoryProvider.overrideWithValue(_SampleRepository()),
        ...overrides.cast(),
      ],
      child: RepaintBoundary(
        key: _shot,
        child: MaterialApp(
          theme: buildTheme(),
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: screen,
        ),
      ),
    ),
  );
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage('assets/logo.png'),
      tester.element(find.byKey(_shot)),
    );
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _capture(WidgetTester tester, String name) async {
  final dir = Platform.environment['SCREENSHOT_DIR'];
  if (dir == null || dir.isEmpty) return;
  final boundary =
      tester.renderObject(find.byKey(_shot)) as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(_loadFonts);
  tearDown(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  for (final (name, size) in _sizes) {
    testWidgets('splash fits a $name phone', (tester) async {
      await _show(tester, const SplashScreen(), size: size);
      await tester.pump(const Duration(seconds: 3));
      await _capture(tester, 'splash_$name');
    });

    testWidgets('onboarding fits a $name phone', (tester) async {
      await _show(tester, const OnboardingScreen(), size: size);
      await tester.pump(const Duration(seconds: 1));
      await _capture(tester, 'onboarding_1_$name');
      for (final slide in [2, 3]) {
        await tester.tap(find.text('Next'));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await _capture(tester, 'onboarding_${slide}_$name');
      }
      expect(find.text('Get started'), findsOneWidget);
    });

    testWidgets('domain selection fits a $name phone', (tester) async {
      await _show(
        tester,
        InterestsScreen(
          args: InterestsArgs(
            taxonomy: _taxonomy,
            initialDomains: const ['ai', 'data_science'],
            initialCategories: const ['hackathon'],
            actionLabel: 'Continue',
            title: 'Your interests',
            domainLimit: 3,
          ),
        ),
        size: size,
      );
      await _capture(tester, 'domains_$name');
      // A third pick reaches the free limit; the rest dim.
      await tester.tap(find.text('Web Development'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.text('3 of 3 selected'),
        findsOneWidget,
      );
      await _capture(tester, 'domains_full_$name');
    });

    testWidgets('subscription preview fits a $name phone with commerce off', (tester) async {
      await _show(tester,const PremiumScreen(),size:size,overrides:[
        sessionProvider.overrideWith(_SignedIn.new),
        apiProvider.overrideWithValue(_SubscriptionApi()),
      ]);
      await tester.pump();
      expect(find.text('Student Free'),findsOneWidget);
      expect(find.text('Price unavailable'),findsOneWidget);
      expect(find.text('Subscribe via Google Play'),findsNothing);
      expect(find.text('AI Tutor'),findsNothing);
      await _capture(tester,'subscription_$name');
    });

    testWidgets('home dashboard fits a $name phone', (tester) async {
      await _show(
        tester,
        const HomeTab(),
        size: size,
        overrides: [sessionProvider.overrideWith(_SignedIn.new)],
      );
      expect(find.text('Recommended for you'), findsOneWidget);
      expect(find.text('Sample AI Hackathon for Students'), findsOneWidget);
      await _capture(tester, 'home_top_$name');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'home_middle_$name');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1100));
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'home_bottom_$name');
    });

    testWidgets('sign-in fits a $name phone', (tester) async {
      await _show(tester, const SignInScreen(), size: size);
      expect(find.text('Welcome back'), findsOneWidget);
      await _capture(tester, 'signin_$name');
      await tester.ensureVisible(find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Enter your email'), findsOneWidget);
      expect(find.text('Enter your password'), findsOneWidget);
      await _capture(tester, 'signin_errors_$name');
    });

    testWidgets('registration fits a $name phone', (tester) async {
      await _show(tester, const RegisterScreen(), size: size);
      await _capture(tester, 'register_1_$name');
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Asha Sample');
      await tester.enterText(fields.at(1), 'student@example.com');
      await tester.enterText(fields.at(2), 'sample-pass-1');
      FocusManager.instance.primaryFocus?.unfocus();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await _capture(tester, 'register_1_filled_$name');
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Tell us about you'), findsOneWidget);
      await _capture(tester, 'register_2_$name');
    });

    testWidgets('email code fits a $name phone', (tester) async {
      await _show(
        tester,
        const VerifyEmailScreen(args: VerifyArgs(email: 'student@example.com')),
        size: size,
      );
      await _capture(tester, 'verify_$name');
      await tester.pumpWidget(const SizedBox()); // stops the resend countdown
    });

    testWidgets('password reset fits a $name phone', (tester) async {
      await _show(
        tester,
        const ForgotPasswordScreen(initialEmail: 'student@example.com'),
        size: size,
      );
      await _capture(tester, 'forgot_1_$name');
    });

    testWidgets('profile editing fits a $name phone', (tester) async {
      await _show(
        tester,
        const ProfileEditScreen(),
        size: size,
        overrides: [sessionProvider.overrideWith(_SignedIn.new)],
      );
      expect(find.text('Edit profile'), findsOneWidget);
      await _capture(tester, 'profile_edit_$name');
      await tester.tap(find.text('B.Tech / B.E.'));
      await tester.tap(find.text('3rd year'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await tester.pump(const Duration(milliseconds: 300));
      await _capture(tester, 'profile_edit_lower_$name');
    });

    testWidgets('discovery filters fit a $name phone', (tester) async {
      await _show(
        tester,
        const ExploreTab(),
        size: size,
        textScale: 1.3,
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          apiProvider.overrideWithValue(_DiscoveryApi()),
        ],
      );
      await _capture(tester, 'explore_$name');
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('Participation mode'), findsOneWidget);
      await _capture(tester, 'explore_filters_$name');
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Online'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Online'));
      await tester.ensureVisible(find.text('Apply filters'));
      await tester.tap(find.text('Apply filters'));
      await tester.pumpAndSettle();
      expect(find.text('Clear filters'), findsOneWidget);
    });

    testWidgets('saved and detail fit a $name phone', (tester) async {
      await _show(
        tester,
        const SavedTab(),
        size: size,
        textScale: 1.3,
        overrides: [sessionProvider.overrideWith(_SignedIn.new)],
      );
      expect(find.text('Sample saved hackathon'), findsOneWidget);
      await _capture(tester, 'saved_$name');
      await _show(
        tester,
        EventDetailScreen(
          eventId: 1,
          initial: _sample(
            1,
            'hackathon',
            'Sample AI Hackathon for Students',
            closesIn: const Duration(days: 3),
            mode: 'online',
          ),
        ),
        size: size,
        textScale: 1.3,
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          apiProvider.overrideWithValue(_DiscoveryApi()),
        ],
      );
      expect(find.byTooltip('Share official link'), findsOneWidget);
      await _capture(tester, 'detail_$name');
    });

    testWidgets('notifications fit a $name phone', (tester) async {
      await _show(
        tester,
        const NotificationsTab(),
        size: size,
        overrides: [sessionProvider.overrideWith(_SignedIn.new)],
      );
      expect(find.text('Closing soon'), findsOneWidget);
      await _capture(tester, 'notifications_$name');
    });
  }

  testWidgets('a paper lists its authors once, not again as organiser', (tester) async {
    final paper = Event.fromJson({
      'id': 7,
      'title': 'Sample paper',
      'summary': 'Abstract.',
      'url': 'https://arxiv.org/abs/2501.00001',
      'source': 'arxiv_cs_ai',
      'source_label': 'arXiv cs.AI',
      'category': 'research',
      'category_label': 'Research papers',
      'domains': const ['ai'],
      'domain_labels': const ['Artificial Intelligence'],
      'organizer': 'Ada Lovelace, Alan Turing',
      'verified': true,
      'first_seen_at': DateTime.now().toUtc().toIso8601String(),
      'details': {
        'authors': ['Ada Lovelace', 'Alan Turing'],
      },
    });
    await _show(
      tester,
      EventDetailScreen(eventId: 7, initial: paper),
      size: const Size(411, 891),
      overrides: [
        sessionProvider.overrideWith(_SignedIn.new),
        apiProvider.overrideWithValue(_DiscoveryApi()),
      ],
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Authors'), findsOneWidget);
    expect(find.text('Organiser'), findsNothing);
  });

  testWidgets('home survives large accessibility text', (tester) async {
    await _show(
      tester,
      const HomeTab(),
      size: const Size(360, 800),
      textScale: 1.3,
      overrides: [sessionProvider.overrideWith(_SignedIn.new)],
    );
    await _capture(tester, 'home_text130');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 400));
    await _capture(tester, 'home_text130_middle');
  });

  testWidgets(
    'sign-in, registration and profile survive large accessibility text',
    (tester) async {
      await _show(
        tester,
        const SignInScreen(),
        size: const Size(360, 800),
        textScale: 1.3,
      );
      await _capture(tester, 'signin_text130');
      await _show(
        tester,
        const RegisterScreen(),
        size: const Size(360, 800),
        textScale: 1.3,
      );
      await _capture(tester, 'register_text130');
      await _show(
        tester,
        const ProfileEditScreen(),
        size: const Size(360, 800),
        textScale: 1.3,
        overrides: [sessionProvider.overrideWith(_SignedIn.new)],
      );
      await _capture(tester, 'profile_edit_text130');
      await _show(
        tester,
        const VerifyEmailScreen(args: VerifyArgs(email: 'student@example.com')),
        size: const Size(320, 640),
        textScale: 1.3,
      );
      await _capture(tester, 'verify_text130_small');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('domain grid survives large accessibility text', (tester) async {
    await _show(
      tester,
      InterestsScreen(
        args: InterestsArgs(
          taxonomy: _taxonomy,
          initialDomains: const ['ai'],
          initialCategories: const [],
          actionLabel: 'Continue',
          domainLimit: 3,
        ),
      ),
      size: const Size(360, 800),
      textScale: 1.3,
    );
    await _capture(tester, 'domains_text130');
  });

  testWidgets('the bottom bar fits five tabs on a small phone', (tester) async {
    await _show(
      tester,
      Scaffold(
        body: const SizedBox.expand(),
        bottomNavigationBar: AppBottomNav(
          items: const [
            NavItem(
              icon: Icons.home_outlined,
              activeIcon: Icons.home_rounded,
              label: 'Home',
            ),
            NavItem(
              icon: Icons.explore_outlined,
              activeIcon: Icons.explore_rounded,
              label: 'Explore',
            ),
            NavItem(
              icon: Icons.bookmark_border_rounded,
              activeIcon: Icons.bookmark_rounded,
              label: 'Saved',
            ),
            NavItem(
              icon: Icons.notifications_none_rounded,
              activeIcon: Icons.notifications_rounded,
              label: 'Notifications',
            ),
            NavItem(
              icon: Icons.person_outline_rounded,
              activeIcon: Icons.person_rounded,
              label: 'Profile',
            ),
          ],
          currentIndex: Tabs.notifications,
          onTap: (_) {},
        ),
      ),
      size: const Size(320, 640),
    );
    await _capture(tester, 'nav_small');
  });

  testWidgets('an empty category can be followed and unfollowed', (tester) async {
    final api = _WatchApi();
    await _show(
      tester,
      const ExploreTab(),
      size: const Size(390, 844),
      overrides: [sessionProvider.overrideWith(_SignedIn.new), apiProvider.overrideWithValue(api)],
    );
    // As Home's category shortcuts do: open Explore on Scholarships.
    ProviderScope.containerOf(tester.element(find.byType(ExploreTab)))
        .read(exploreRequestProvider.notifier)
        .open(category: 'scholarship');
    await tester.pumpAndSettle();
    expect(find.text('No open scholarships right now'), findsOneWidget);
    await tester.tap(find.text('Notify me when available'));
    await tester.pumpAndSettle();
    expect(find.textContaining('You will get a notification when new ones arrive'), findsOneWidget);
    await tester.tap(find.text('Stop notifying me'));
    await tester.pumpAndSettle();
    expect(api.requests, ['scholarship:true', 'scholarship:false']);
    expect(find.text('Notify me when available'), findsOneWidget);
  });
}
