import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/update.dart';

void main() {
  const apk =
      'https://github.com/seenu08102006-hue/Student-information-app/releases/download/app-build-107/StudentSphere.apk';

  test('a newer build is offered with its details', () {
    final update = parseUpdateManifest(
      '{"version":"1.2.0","build":107,"apk":"$apk","notes":" Faster feed "}',
      106,
    );
    expect(update, isNotNull);
    expect(update!.version, '1.2.0');
    expect(update.build, 107);
    expect(update.apk.toString(), apk);
    expect(update.notes, 'Faster feed');
    expect(update.label, 'StudentSphere 1.2.0 (build 107)');
  });

  test('the same or an older build is not offered', () {
    final manifest = {'version': '1.2.0', 'build': 107, 'apk': apk};
    expect(parseUpdateManifest(manifest, 107), isNull);
    expect(parseUpdateManifest(manifest, 200), isNull);
  });

  test('a manifest that does not make sense is ignored', () {
    expect(parseUpdateManifest('not json', 1), isNull);
    expect(parseUpdateManifest(null, 1), isNull);
    expect(parseUpdateManifest({'version': '1.2.0', 'apk': apk}, 1), isNull);
    expect(
        parseUpdateManifest(
            {'version': '1.2.0', 'build': '107', 'apk': apk}, 1),
        isNull);
    expect(parseUpdateManifest({'version': '', 'build': 9, 'apk': apk}, 1),
        isNull);
  });

  test('only an https download link is accepted', () {
    for (final link in [
      'http://example.com/a.apk',
      'javascript:alert(1)',
      'file:///sdcard/a.apk',
      '',
    ]) {
      expect(
          parseUpdateManifest({'version': '1.2.0', 'build': 9, 'apk': link}, 1),
          isNull,
          reason: link);
    }
  });

  test('being offline means no update, not a crash', () async {
    final update = await checkForUpdate(
      installedBuild: 1,
      url: 'https://127.0.0.1:1/version.json',
    );
    expect(update, isNull);
  });
}
