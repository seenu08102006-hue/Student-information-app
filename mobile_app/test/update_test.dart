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
      parseUpdateManifest({'version': '1.2.0', 'build': '107', 'apk': apk}, 1),
      isNull,
    );
    expect(
      parseUpdateManifest({'version': '', 'build': 9, 'apk': apk}, 1),
      isNull,
    );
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
        reason: link,
      );
    }
  });

  test('manifest can only point to the official matching release', () {
    final manifest = {'version': '1.2.0', 'build': 107, 'apk': apk};
    for (final link in [
      'https://example.org/app.apk',
      apk.replaceFirst('github.com', 'github.com.evil.example'),
      apk.replaceFirst('app-build-107', 'app-build-108'),
      apk.replaceFirst('Student-information-app', 'other-project'),
      apk.replaceFirst('StudentSphere.apk', 'other.apk'),
      '$apk?download=1',
    ]) {
      expect(parseUpdateManifest({...manifest, 'apk': link}, 106), isNull);
    }
    expect(
      parseUpdateManifest({
        ...manifest,
        'apk': apk.replaceFirst('StudentSphere.apk', 'StudentPulse.apk'),
      }, 106),
      isNotNull,
    );
    expect(parseUpdateManifest(manifest, 0), isNull);
  });

  test('foreground checks throttle, suppress repeat prompts and honor explicit requests', () {
    final gate = UpdatePromptGate();
    final now = DateTime.utc(2026, 12, 21);
    expect(gate.begin(now), isTrue);
    expect(gate.begin(now, force: true), isFalse);
    expect(gate.shouldOffer(111), isTrue);
    gate.finish();
    expect(gate.begin(now.add(const Duration(minutes: 1))), isFalse);
    expect(gate.begin(now.add(const Duration(minutes: 6))), isTrue);
    expect(gate.shouldOffer(111), isFalse);
    expect(gate.shouldOffer(112), isTrue);
    gate.finish();
    expect(
      gate.begin(now.add(const Duration(minutes: 7)), force: true),
      isTrue,
    );
    expect(gate.shouldOffer(112, force: true), isTrue);
    gate.finish();
  });

  test('being offline means no update, not a crash', () async {
    final update = await checkForUpdate(
      installedBuild: 1,
      url: 'https://127.0.0.1:1/version.json',
    );
    expect(update, isNull);
  });
}
