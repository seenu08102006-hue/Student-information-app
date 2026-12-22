import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/details.dart';
import 'package:studentpulse/core/models.dart';

Event _event(String category, Map<String, dynamic> details) => Event.fromJson({
      'id': 1, 'title': 'Sample', 'url': 'https://example.com/a', 'category': category,
      'first_seen_at': '2026-12-22T09:00:00Z', 'details': details,
    });

Map<String, String> _rows(Event e) => {for (final r in categoryFacts(e)) r.label: r.value};

void main() {
  test('contests show duration, division and format', () {
    expect(_rows(_event('contest', {'duration_minutes': 135, 'division': 'Div. 2', 'format': 'CF'})),
        {'Duration': '2 h 15 min', 'Division': 'Div. 2', 'Format': 'CF'});
  });

  test('papers list a few authors then et al., with DOI', () {
    final rows = _rows(_event('research', {
      'authors': ['A', 'B', 'C', 'D', 'E', 'F', 'G'], 'doi': '10.1/sample', 'journal': '',
    }));
    expect(rows['Authors'], 'A, B, C, D, E, F et al.');
    expect(rows['DOI'], '10.1/sample');
    expect(rows.containsKey('Journal'), isFalse); // empty facts are left out
  });

  test('internships combine team and department and show a stated stipend only', () {
    expect(_rows(_event('internship', {'team': 'Search', 'department': 'Search', 'work_mode': 'remote'})),
        {'Team': 'Search', 'Work mode': 'remote'});
    expect(_rows(_event('internship', {'stipend': 'Rs 10,000 a month'}))['Stipend'], 'Rs 10,000 a month');
  });

  test('hackathons and conferences use their own facts', () {
    expect(_rows(_event('hackathon', {'themes': ['AI', 'Health'], 'registrations': 120, 'invite_only': true})),
        {'Themes': 'AI, Health', 'Registered': '120 participants', 'Access': 'Invite only'});
    expect(_rows(_event('conference', {'field': 'Security', 'ranking': 'CCF A, CORE A*', 'cfp_closes': '2027-01-05'})),
        {'Field': 'Security', 'Ranking': 'CCF A, CORE A*', 'Proposals close': '2027-01-05'});
  });

  test('extra links are HTTPS, and a PDF must be on arXiv', () {
    final paper = _event('research', {'pdf_url': 'https://arxiv.org/pdf/2612.00001'});
    expect(extraLinks(paper).single.label, 'Read PDF');
    expect(extraLinks(_event('research', {'pdf_url': 'https://evil.example/paper.pdf'})), isEmpty);
    expect(extraLinks(_event('conference', {'cfp_url': 'http://cfp.example.org'})), isEmpty);
    expect(extraLinks(_event('conference', {'cfp_url': 'https://cfp.example.org/2027'})).single.label,
        'Submit a talk proposal');
    expect(categoryFacts(_event('news', {'anything': 'x'})), isEmpty);
  });

  test('the same item on other sources becomes extra links', () {
    final e = Event.fromJson({
      'id': 2, 'title': 'Sample', 'url': 'https://devpost.example/a', 'category': 'hackathon',
      'first_seen_at': '2026-12-22T09:00:00Z',
      'also_listed': [
        {'source': 'hackerearth', 'source_label': 'HackerEarth challenges', 'url': 'https://hackerearth.example/a'},
        {'source': 'x', 'source_label': 'Insecure', 'url': 'http://insecure.example/a'},
      ],
    });
    expect(extraLinks(e).map((l) => l.label), ['Also on HackerEarth challenges']);
  });
}
