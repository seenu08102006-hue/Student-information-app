import 'models.dart';

/// Categories where a student registers or applies, so a deadline can close.
const registrationCategories = {
  'hackathon', 'internship', 'contest', 'quiz', 'workshop', 'conference', 'scholarship',
};

/// The main button on an opportunity: what it says and whether registration
/// is known to be closed. The button always opens the stored official link;
/// it never fills in or submits anything.
/// Statuses in which nobody can register any more.
const closedStatuses = {'registration_closed', 'completed', 'cancelled'};

({String label, bool closed}) officialAction(Event event, {DateTime? now}) {
  final due = event.deadlineTime;
  final closed = registrationCategories.contains(event.category) &&
      (closedStatuses.contains(event.status) ||
          (due != null && due.isBefore(now ?? DateTime.now())));
  // A closed, paused or unconfirmed item only offers the details, never "Apply".
  if (closed || !event.verified || event.status == 'postponed' || event.status == 'under_review') {
    return (label: 'View official details', closed: closed);
  }
  final label = switch (event.category) {
    'hackathon' => 'Register now',
    'internship' => 'Apply now',
    'contest' => 'Participate now',
    'quiz' => 'Register now',
    'research' => 'Read paper',
    'news' => 'Read full article',
    'workshop' => 'Register now',
    'conference' => 'View conference',
    'scholarship' => 'Apply now',
    _ => 'View official details',
  };
  return (label: label, closed: false);
}

/// "Published 5 min ago · Updated recently · Last checked 2 h ago".
/// Publication time is shown only when the source gave one; otherwise the
/// discovery time is labelled as such, never as a publication time.
String freshnessLine(Event event, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final parts = <String>[];
  final published = DateTime.tryParse(event.publishedAt ?? '');
  final found = DateTime.tryParse(event.firstSeenAt);
  if (published != null) {
    parts.add('Published ${_ago(published, at)}');
  } else if (found != null) {
    parts.add('Found ${_ago(found, at)}');
  }
  final updated = DateTime.tryParse(event.updatedAt ?? '');
  if (updated != null && at.difference(updated).inDays < 3) {
    parts.add('Updated ${_ago(updated, at)}');
  }
  final checked = DateTime.tryParse(event.lastVerifiedAt ?? '');
  if (checked != null) parts.add('Last checked ${_ago(checked, at)}');
  return parts.join(' · ');
}

String _ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inSeconds < 60) return '${d.inSeconds.clamp(0, 59)} s ago';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// A short label for the item's lifecycle, or '' when there is nothing to
/// say beyond the deadline badge.
String statusLabel(Event event) => switch (event.status) {
      'closing_soon' => 'Closing soon',
      'registration_closed' => 'Registration closed',
      'ongoing' => 'Happening now',
      'completed' => 'Completed',
      'postponed' => 'Postponed',
      'cancelled' => 'Cancelled',
      'under_review' => 'Under review',
      'upcoming' => 'Upcoming',
      _ => '',
    };
