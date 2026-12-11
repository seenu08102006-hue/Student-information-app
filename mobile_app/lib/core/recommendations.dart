import 'models.dart';

/// Why an item is on a student's screen.
///
/// The server already ranks the feed (sp_score in supabase/schema.sql):
/// matching study domains count most, then followed categories, then how new
/// it is. This file explains that ranking to the student in a few words and
/// orders date lists the same way. It invents nothing: every reason is a fact
/// about the item and the student's own choices.
///
/// Eligibility is not a signal yet. Sources state it as free text ("open to
/// undergraduates"), which cannot be matched to a profile reliably; when
/// profiles gain degree and year, it can join [reasonsFor] here.
enum ReasonKind { domain, category, deadline, fresh, openToAll }

class Reason {
  const Reason(this.kind, this.text);

  final ReasonKind kind;
  final String text;

  @override
  String toString() => text;
}

/// Compact names for the collector's domains, for one-line reasons. Any key
/// not listed keeps the server's label.
const _shortDomainNames = <String, String>{
  'ai': 'AI',
  'data_science': 'Data Science',
  'cse': 'Computer Science',
  'web': 'Web',
  'mobile': 'App Development',
  'cybersecurity': 'Cybersecurity',
  'cloud': 'Cloud',
  'blockchain': 'Blockchain',
  'ece': 'Electronics',
  'eee': 'Electrical',
  'mechanical': 'Mechanical',
  'civil': 'Civil',
  'robotics': 'Robotics',
  'aerospace': 'Aerospace',
  'biotech': 'Biotech',
  'medical': 'Healthcare',
  'commerce': 'Finance',
  'management': 'Business',
  'design': 'Design',
  'law': 'Law',
};

/// The facts behind recommending [event] to [user], strongest first.
List<Reason> reasonsFor(Event event, User user, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final reasons = <Reason>[];

  // Study domains in common, named the way the server labels them.
  for (var i = 0; i < event.domains.length; i++) {
    final key = event.domains[i];
    if (user.domains.contains(key)) {
      final label = _shortDomainNames[key] ??
          (i < event.domainLabels.length ? event.domainLabels[i] : key);
      reasons.add(Reason(ReasonKind.domain, 'Matches your $label interest'));
      break;
    }
  }

  if (user.categories.contains(event.category)) {
    final label = event.categoryLabel.isEmpty ? event.category : event.categoryLabel;
    reasons.add(Reason(ReasonKind.category, 'You follow $label'));
  }

  final due = event.deadlineTime;
  if (due != null) {
    final left = due.difference(at);
    if (!left.isNegative && left.inDays < 7) {
      reasons.add(Reason(ReasonKind.deadline, event.deadlineLabel));
    }
  }

  final seen = event.timestamp;
  if (seen != null && at.difference(seen).inHours < 48 && !at.difference(seen).isNegative) {
    reasons.add(const Reason(ReasonKind.fresh, 'New in the last two days'));
  }

  if (reasons.isEmpty && event.domains.contains('general')) {
    reasons.add(const Reason(ReasonKind.openToAll, 'Open to students of any field'));
  }
  return reasons;
}

/// One short line for a card: the strongest reason, or null when there is
/// nothing to say. Cards show the deadline in their own badge, so it is not
/// repeated here unless it is the only reason.
String? reasonLine(Event event, User user, {DateTime? now}) =>
    reasonsFor(event, user, now: now).firstOrNull?.text;

/// True when the item shares a study domain or a followed category with the
/// student: the server's own test (sp_is_match).
bool matchesStudent(Event event, User user) =>
    event.domains.any(user.domains.contains) || user.categories.contains(event.category);

/// The date that puts an item on a calendar: its deadline, else its start.
DateTime? keyDate(Event event) =>
    event.deadlineTime ??
    (event.startsAt == null ? null : DateTime.tryParse(event.startsAt!)?.toLocal());

/// Upcoming dates for the home screen: the student's matches first (soonest
/// first), then everything else, so a narrow profile still sees something.
List<Event> orderUpcoming(List<Event> events, User user, {DateTime? now, int limit = 5}) {
  final at = now ?? DateTime.now();
  final upcoming = events.where((e) {
    final date = keyDate(e);
    return date != null && date.isAfter(at);
  }).toList()
    ..sort((a, b) => keyDate(a)!.compareTo(keyDate(b)!));
  final matching = upcoming.where((e) => matchesStudent(e, user));
  final others = upcoming.where((e) => !matchesStudent(e, user));
  return [...matching, ...others].take(limit).toList();
}

/// "Good morning" until noon, "Good afternoon" until 5 pm, then evening.
String greetingFor(DateTime time) {
  if (time.hour < 12) return 'Good morning';
  if (time.hour < 17) return 'Good afternoon';
  return 'Good evening';
}
