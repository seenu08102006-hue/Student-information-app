// Data classes mirroring the API's JSON shapes.

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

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
    this.deadline,
    this.startsAt,
    this.publishedAt,
    this.bookmarked = false,
    this.score,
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
  final String? deadline;
  final String? startsAt;
  final String? publishedAt;
  final bool bookmarked;
  final double? score;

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
        deadline: json['deadline'] as String?,
        startsAt: json['starts_at'] as String?,
        publishedAt: json['published_at'] as String?,
        bookmarked: (json['bookmarked'] ?? false) as bool,
        score: (json['score'] as num?)?.toDouble(),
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
        deadline: deadline,
        startsAt: startsAt,
        publishedAt: publishedAt,
        bookmarked: bookmarked ?? this.bookmarked,
        score: score,
      );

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
  });

  final int id;
  final String email;
  final String name;
  final String institution;
  final List<String> domains;
  final List<String> categories;
  final String createdAt;
  final int? graduationYear;

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: json['id'] as int,
        email: (json['email'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        institution: (json['institution'] ?? '') as String,
        domains: List<String>.from(json['domains'] ?? const []),
        categories: List<String>.from(json['categories'] ?? const []),
        createdAt: (json['created_at'] ?? '') as String,
        graduationYear: json['graduation_year'] as int?,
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
  Taxonomy({required this.domains, required this.categories});

  final List<TaxonomyEntry> domains;
  final List<TaxonomyEntry> categories;

  factory Taxonomy.fromJson(Map<String, dynamic> json) => Taxonomy(
        domains: (json['domains'] as List<dynamic>)
            .map((e) => TaxonomyEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
        categories: (json['categories'] as List<dynamic>)
            .map((e) => TaxonomyEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
