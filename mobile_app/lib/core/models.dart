// Data classes mirroring the API's JSON shapes.

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;

  /// Machine-readable reason from the server, e.g. `email_not_confirmed`.
  final String? code;

  bool get isAuthError => statusCode == 401;

  @override
  String toString() => message;
}

class Event {
  Event({
    required this.id,
    required this.title,
    required this.summary,
    required this.url,
    required this.source,
    required this.sourceLabel,
    required this.category,
    required this.categoryLabel,
    required this.domains,
    required this.domainLabels,
    required this.organizer,
    required this.location,
    required this.mode,
    required this.prize,
    required this.firstSeenAt,
    this.shortSummary = '',
    this.eligibility = '',
    this.verified = false,
    this.verificationNote = '',
    this.deadline,
    this.startsAt,
    this.publishedAt,
    this.bookmarked = false,
    this.score,
    this.updatedAt,
    this.lastVerifiedAt,
    this.status = '',
    this.applicationUrl = '',
    this.details = const {},
    this.alsoListed = const [],
  });

  final int id;
  final String title;
  final String summary;
  final String url;
  final String source;
  final String sourceLabel;
  final String category;
  final String categoryLabel;
  final List<String> domains;
  final List<String> domainLabels;
  final String organizer;
  final String location;
  final String mode;
  final String prize;
  final String firstSeenAt;
  final String shortSummary;

  /// Who may take part, quoted from the source. Empty when it doesn't say.
  final String eligibility;

  /// The link is on the website of the source that reported it. This checks
  /// where the announcement came from, not whether it is accurate.
  final bool verified;
  final String verificationNote;
  final String? deadline;
  final String? startsAt;
  final String? publishedAt;
  final bool bookmarked;
  final double? score;

  /// When the source last changed this item's facts (deadline, prize...).
  final String? updatedAt;

  /// When a collection last confirmed the item still exists at its source.
  final String? lastVerifiedAt;

  /// Lifecycle from the server: registration_open, closing_soon,
  /// registration_closed, upcoming, ongoing, completed, postponed,
  /// cancelled, under_review, open or published. Empty from older servers.
  final String status;

  /// The official application or registration page, when the source gives
  /// one separately from the announcement. Empty otherwise.
  final String applicationUrl;

  /// Category-specific facts exactly as the source states them (contest
  /// duration, paper authors and DOI, internship team...). Empty when none.
  final Map<String, dynamic> details;

  /// The same item as other sources list it: (source label, HTTPS link).
  final List<({String label, String url})> alsoListed;

  factory Event.fromJson(Map<String, dynamic> json) => Event(
        id: json['id'] as int,
        title: (json['title'] ?? '') as String,
        summary: (json['summary'] ?? '') as String,
        url: (json['url'] ?? '') as String,
        source: (json['source'] ?? '') as String,
        sourceLabel:
            (json['source_label'] ?? json['source'] ?? '') as String,
        category: (json['category'] ?? 'news') as String,
        categoryLabel: (json['category_label'] ?? '') as String,
        domains: List<String>.from(json['domains'] ?? const []),
        domainLabels: List<String>.from(json['domain_labels'] ?? const []),
        organizer: (json['organizer'] ?? '') as String,
        location: (json['location'] ?? '') as String,
        mode: (json['mode'] ?? '') as String,
        prize: (json['prize'] ?? '') as String,
        firstSeenAt: (json['first_seen_at'] ?? '') as String,
        shortSummary: (json['short_summary'] ?? '') as String,
        eligibility: (json['eligibility'] ?? '') as String,
        verified: (json['verified'] ?? false) as bool,
        verificationNote: (json['verification_note'] ?? '') as String,
        deadline: json['deadline'] as String?,
        startsAt: json['starts_at'] as String?,
        publishedAt: json['published_at'] as String?,
        bookmarked: (json['bookmarked'] ?? false) as bool,
        score: (json['score'] as num?)?.toDouble(),
        updatedAt: json['updated_at'] as String?,
        lastVerifiedAt: json['last_verified_at'] as String?,
        status: (json['status'] ?? '') as String,
        applicationUrl: (json['application_url'] ?? '') as String,
        details: json['details'] is Map ? Map<String, dynamic>.from(json['details'] as Map) : const {},
        alsoListed: [
          for (final a in (json['also_listed'] as List? ?? const []))
            if (a is Map && '${a['url'] ?? ''}'.startsWith('https://'))
              (label: '${a['source_label'] ?? a['source'] ?? 'another source'}', url: '${a['url']}'),
        ],
      );

  Event copyWith({bool? bookmarked}) => Event(
        id: id,
        title: title,
        summary: summary,
        url: url,
        source: source,
        sourceLabel: sourceLabel,
        category: category,
        categoryLabel: categoryLabel,
        domains: domains,
        domainLabels: domainLabels,
        organizer: organizer,
        location: location,
        mode: mode,
        prize: prize,
        firstSeenAt: firstSeenAt,
        shortSummary: shortSummary,
        eligibility: eligibility,
        verified: verified,
        verificationNote: verificationNote,
        deadline: deadline,
        startsAt: startsAt,
        publishedAt: publishedAt,
        bookmarked: bookmarked ?? this.bookmarked,
        score: score,
        updatedAt: updatedAt,
        lastVerifiedAt: lastVerifiedAt,
        status: status,
        applicationUrl: applicationUrl,
        details: details,
        alsoListed: alsoListed,
      );

  DateTime? get deadlineTime =>
      deadline == null ? null : DateTime.tryParse(deadline!)?.toLocal();

  /// "Closes in 3 days", "Closes in 5 hours", "Closed", or '' with no deadline.
  String get deadlineLabel {
    final due = deadlineTime;
    if (due == null) return '';
    final diff = due.difference(DateTime.now());
    if (diff.isNegative) return 'Closed';
    if (diff.inHours < 1) return 'Closes within the hour';
    if (diff.inHours < 48) return 'Closes in ${diff.inHours} hours';
    return 'Closes in ${diff.inDays} days';
  }

  /// Within 48 hours: worth showing in a warning colour.
  bool get deadlineIsUrgent {
    final due = deadlineTime;
    if (due == null) return false;
    final diff = due.difference(DateTime.now());
    return !diff.isNegative && diff.inHours < 48;
  }

  /// What a card should show as its blurb: the short summary when there is
  /// one, otherwise the full text.
  String get blurb => shortSummary.isNotEmpty ? shortSummary : summary;

  /// When the item entered the system, for the "2 minutes ago" line.
  DateTime? get timestamp {
    final raw = publishedAt ?? firstSeenAt;
    return DateTime.tryParse(raw)?.toLocal();
  }

  String get relativeTime {
    final then = timestamp;
    if (then == null) return '';
    final diff = DateTime.now().difference(then);
    if (diff.isNegative) return 'Just announced';
    if (diff.inSeconds < 90) return 'Just announced';
    if (diff.inMinutes < 60) return '${diff.inMinutes} minutes ago';
    if (diff.inHours < 24) {
      return '${diff.inHours} hour${diff.inHours == 1 ? '' : 's'} ago';
    }
    if (diff.inDays < 30) {
      return '${diff.inDays} day${diff.inDays == 1 ? '' : 's'} ago';
    }
    final months = (diff.inDays / 30).floor();
    return '$months month${months == 1 ? '' : 's'} ago';
  }

  /// "online" -> "Online". Hidden when it would only repeat the location.
  String get modeLabel {
    if (mode.isEmpty) return '';
    if (mode.toLowerCase() == location.toLowerCase()) return '';
    return mode[0].toUpperCase() + mode.substring(1);
  }

  /// Top line of a card: "Hackathon · Artificial Intelligence".
  String get subtitle {
    final domain = domainLabels.isNotEmpty ? domainLabels.first : '';
    if (domain.isEmpty) return categoryLabel;
    return '$categoryLabel · $domain';
  }
}

class FeedPage {
  FeedPage({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.total,
    required this.hasMore,
  });

  final List<Event> items;
  final int page;
  final int pageSize;
  final int total;
  final bool hasMore;

  factory FeedPage.fromJson(Map<String, dynamic> json) => FeedPage(
        items: (json['items'] as List<dynamic>)
            .map((e) => Event.fromJson(e as Map<String, dynamic>))
            .toList(),
        page: json['page'] as int,
        pageSize: json['page_size'] as int,
        total: json['total'] as int,
        hasMore: json['has_more'] as bool,
      );

  static final empty =
      FeedPage(items: const [], page: 1, pageSize: 20, total: 0, hasMore: false);
}

class User {
  User({
    required this.id,
    required this.email,
    required this.name,
    required this.institution,
    required this.domains,
    required this.categories,
    required this.createdAt,
    this.graduationYear,
    this.role = 'student',
    this.isPremium = false,
    this.premiumUntil,
    this.domainLimit,
    this.degree = '',
    this.department = '',
    this.academicYear = '',
    this.skills = const [],
  });

  /// Supabase account id (a UUID).
  final String id;
  final String email;
  final String name;
  final String institution;
  final List<String> domains;
  final List<String> categories;
  final String createdAt;
  final int? graduationYear;
  final String role;
  final bool isPremium;
  final String? premiumUntil;

  /// How many study domains this account may follow. Null means unlimited.
  final int? domainLimit;

  /// From the profile setup; empty until the student fills them in.
  final String degree;
  final String department;

  /// "3rd year", "Postgraduate", ... as chosen in the app.
  final String academicYear;
  final List<String> skills;

  /// Nothing about the student's studies yet: worth a gentle prompt.
  bool get profileIncomplete => degree.isEmpty && academicYear.isEmpty && skills.isEmpty;

  /// "B.Tech · 3rd year · Computer Science", skipping what is missing.
  String get studySummary =>
      [degree, academicYear, department].where((s) => s.isNotEmpty).join(' · ');

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: '${json['id']}',
        email: (json['email'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        institution: (json['institution'] ?? '') as String,
        domains: List<String>.from(json['domains'] ?? const []),
        categories: List<String>.from(json['categories'] ?? const []),
        createdAt: (json['created_at'] ?? '') as String,
        graduationYear: json['graduation_year'] as int?,
        role: (json['role'] ?? 'student') as String,
        isPremium: (json['is_premium'] ?? false) as bool,
        premiumUntil: json['premium_until'] as String?,
        domainLimit: json['domain_limit'] as int?,
        degree: (json['degree'] ?? '') as String,
        department: (json['department'] ?? '') as String,
        academicYear: (json['academic_year'] ?? '') as String,
        skills: List<String>.from(json['skills'] ?? const []),
      );

  String get displayName => name.trim().isEmpty ? email.split('@').first : name;

  String get initials {
    final source = displayName.trim();
    if (source.isEmpty) return '?';
    final parts = source.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }
}

class TaxonomyEntry {
  TaxonomyEntry(this.key, this.label);

  final String key;
  final String label;

  factory TaxonomyEntry.fromJson(Map<String, dynamic> json) =>
      TaxonomyEntry(json['key'] as String, json['label'] as String);
}

class Taxonomy {
  Taxonomy({
    required this.domains,
    required this.categories,
    this.freeDomainLimit,
  });

  final List<TaxonomyEntry> domains;
  final List<TaxonomyEntry> categories;
  final int? freeDomainLimit;

  factory Taxonomy.fromJson(Map<String, dynamic> json) => Taxonomy(
        freeDomainLimit: json['free_domain_limit'] as int?,
        domains: (json['domains'] as List<dynamic>)
            .map((e) => TaxonomyEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
        categories: (json['categories'] as List<dynamic>)
            .map((e) => TaxonomyEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}


/// A reminder the server attaches to a notification check (premium).
class Reminder {
  Reminder({required this.title, required this.body, required this.payload});

  final String title;
  final String body;

  /// `event:<id>` or `saved`, the same form notifications open with.
  final String payload;

  factory Reminder.fromJson(Map<String, dynamic> json) => Reminder(
        title: (json['title'] ?? '') as String,
        body: (json['body'] ?? '') as String,
        payload: (json['payload'] ?? 'saved') as String,
      );
}

class NewItems {
  NewItems({
    required this.cursor,
    required this.count,
    required this.items,
    this.reminder,
  });

  final int cursor;
  final int count;
  final List<Event> items;
  final Reminder? reminder;

  factory NewItems.fromJson(Map<String, dynamic> json) => NewItems(
        cursor: json['cursor'] as int,
        count: json['count'] as int,
        items: (json['items'] as List<dynamic>)
            .map((e) => Event.fromJson(e as Map<String, dynamic>))
            .toList(),
        reminder: json['reminder'] == null
            ? null
            : Reminder.fromJson(json['reminder'] as Map<String, dynamic>),
      );
}

class Plan {
  Plan({
    required this.code,
    required this.name,
    required this.priceRupees,
    required this.periodMonths,
  });

  final String code;
  final String name;
  final double priceRupees;
  final int periodMonths;

  factory Plan.fromJson(Map<String, dynamic> json) => Plan(
        code: json['code'] as String,
        name: json['name'] as String,
        priceRupees: (json['price_rupees'] as num).toDouble(),
        periodMonths: json['period_months'] as int,
      );

  /// "₹49" or "₹49.50".
  String get priceLabel => priceRupees == priceRupees.roundToDouble()
      ? '₹${priceRupees.round()}'
      : '₹${priceRupees.toStringAsFixed(2)}';

  String get periodLabel => periodMonths == 1
      ? 'per month'
      : periodMonths == 12
          ? 'per year'
          : 'every $periodMonths months';
}

class PlanCatalog {
  PlanCatalog({
    required this.paymentsEnabled,
    required this.plans,
    required this.freeFeatures,
    required this.premiumFeatures,
  });

  final bool paymentsEnabled;
  final List<Plan> plans;
  final List<String> freeFeatures;
  final List<String> premiumFeatures;

  factory PlanCatalog.fromJson(Map<String, dynamic> json) => PlanCatalog(
        paymentsEnabled: (json['payments_enabled'] ?? false) as bool,
        plans: (json['plans'] as List<dynamic>)
            .map((e) => Plan.fromJson(e as Map<String, dynamic>))
            .toList(),
        freeFeatures: List<String>.from(json['free_features'] ?? const []),
        premiumFeatures: List<String>.from(json['premium_features'] ?? const []),
      );
}

class SubscriptionStatus {
  SubscriptionStatus({
    required this.paymentsEnabled,
    required this.isPremium,
    this.premiumUntil,
    this.plan,
    this.status,
    this.renewsOrEnds,
    this.willCancel = false,
  });

  final bool paymentsEnabled;
  final bool isPremium;
  final String? premiumUntil;
  final String? plan;
  final String? status;
  final String? renewsOrEnds;
  final bool willCancel;

  bool get hasRunningSubscription => status != null;

  factory SubscriptionStatus.fromJson(Map<String, dynamic> json) {
    final sub = json['subscription'] as Map<String, dynamic>?;
    return SubscriptionStatus(
      paymentsEnabled: (json['payments_enabled'] ?? false) as bool,
      isPremium: (json['is_premium'] ?? false) as bool,
      premiumUntil: json['premium_until'] as String?,
      plan: sub?['plan'] as String?,
      status: sub?['status'] as String?,
      renewsOrEnds: sub?['renews_or_ends'] as String?,
      willCancel: (sub?['will_cancel_at_period_end'] ?? false) as bool,
    );
  }
}
