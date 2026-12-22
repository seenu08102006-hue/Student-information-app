import 'package:flutter/material.dart';

import 'models.dart';

/// Category-specific rows for an opportunity, built only from what the
/// source stated (Event.details). Missing facts are left out, never guessed.
List<({IconData icon, String label, String value})> categoryFacts(Event event) {
  final d = event.details;
  String text(String key) {
    final v = d[key];
    if (v == null) return '';
    if (v is List) return v.map((x) => '$x').where((x) => x.trim().isNotEmpty).join(', ');
    if (v is bool) return v ? 'Yes' : '';
    return '$v'.trim();
  }

  final rows = <({IconData icon, String label, String value})>[];
  void add(IconData icon, String label, String value) {
    if (value.isNotEmpty) rows.add((icon: icon, label: label, value: value));
  }

  switch (event.category) {
    case 'contest':
      final minutes = d['duration_minutes'];
      if (minutes is num && minutes > 0) {
        final h = minutes ~/ 60, m = (minutes % 60).round();
        add(Icons.timer_outlined, 'Duration', h > 0 ? '$h h${m > 0 ? ' $m min' : ''}' : '$m min');
      }
      add(Icons.layers_outlined, 'Division', text('division'));
      add(Icons.rule_outlined, 'Format', text('format'));
      add(Icons.category_outlined, 'Type', text('challenge_type'));
    case 'hackathon':
      add(Icons.lightbulb_outline, 'Themes', text('themes'));
      add(Icons.groups_outlined, 'Team size', text('team_size'));
      final registrations = d['registrations'];
      if (registrations is num && registrations > 0) {
        add(Icons.how_to_reg_outlined, 'Registered', '${registrations.toInt()} participants');
      }
      if (d['invite_only'] == true) add(Icons.lock_outline, 'Access', 'Invite only');
      add(Icons.payments_outlined, 'Fee', text('registration_fee'));
      add(Icons.category_outlined, 'Type', text('challenge_type'));
    case 'internship':
      add(Icons.work_outline, 'Team', [text('team'), text('department')].where((x) => x.isNotEmpty).toSet().join(' · '));
      add(Icons.home_work_outlined, 'Work mode', text('work_mode'));
      add(Icons.schedule_outlined, 'Commitment', text('commitment').isNotEmpty ? text('commitment') : text('employment_type'));
      add(Icons.payments_outlined, 'Stipend', text('stipend'));
      add(Icons.timelapse_outlined, 'Duration', text('duration'));
      add(Icons.psychology_outlined, 'Skills', text('skills'));
    case 'research':
      final authors = d['authors'];
      if (authors is List && authors.isNotEmpty) {
        final names = authors.map((a) => '$a').toList();
        add(Icons.people_outline, 'Authors', names.length > 6 ? '${names.take(6).join(', ')} et al.' : names.join(', '));
      }
      add(Icons.menu_book_outlined, 'Journal', text('journal'));
      add(Icons.tag_outlined, 'DOI', text('doi'));
      add(Icons.label_outline, 'Category', text('primary_category'));
    case 'conference':
      add(Icons.science_outlined, 'Field', text('field').isNotEmpty ? text('field') : text('topics'));
      add(Icons.military_tech_outlined, 'Ranking', text('ranking'));
      add(Icons.date_range_outlined, 'Dates', text('conference_dates').isNotEmpty ? text('conference_dates') : text('dates'));
      add(Icons.edit_note_outlined, 'Proposals close', text('cfp_closes'));
      add(Icons.view_list_outlined, 'Tracks', text('tracks'));
    case 'workshop':
      add(Icons.person_outline, 'Instructor', text('instructor'));
      add(Icons.topic_outlined, 'Topics', text('topics'));
      add(Icons.timelapse_outlined, 'Duration', text('duration'));
      add(Icons.payments_outlined, 'Fee', text('registration_fee'));
      if (d['certificate'] == true) add(Icons.workspace_premium_outlined, 'Certificate', 'Yes');
    case 'scholarship':
      add(Icons.savings_outlined, 'Benefits', text('benefits'));
      add(Icons.description_outlined, 'Documents', text('documents'));
      add(Icons.school_outlined, 'Years', text('eligible_years'));
      add(Icons.school_outlined, 'Degrees', text('eligible_degrees'));
    case 'quiz':
      add(Icons.topic_outlined, 'Topics', text('topics'));
      add(Icons.emoji_events_outlined, 'Rewards', text('rewards'));
  }
  return rows;
}

/// Extra links: a paper's PDF on arXiv, a conference's call for proposals,
/// and the same item on other sources. HTTPS only.
List<({String label, Uri uri})> extraLinks(Event event) {
  final out = <({String label, Uri uri})>[];
  void add(String label, Object? raw, {String? hostSuffix}) {
    final uri = Uri.tryParse('${raw ?? ''}');
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return;
    if (hostSuffix != null && !(uri.host == hostSuffix || uri.host.endsWith('.$hostSuffix'))) return;
    out.add((label: label, uri: uri));
  }

  add('Read PDF', event.details['pdf_url'], hostSuffix: 'arxiv.org');
  add('Submit a talk proposal', event.details['cfp_url']);
  for (final other in event.alsoListed) {
    add('Also on ${other.label}', other.url);
  }
  return out;
}
