import 'dart:typed_data';

import 'package:dio/dio.dart';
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

  group('staging channel', () {
    const stagingApk =
        'https://github.com/seenu08102006-hue/Student-information-app/releases/download/staging-latest/StudentSphere-staging-10042.apk';
    final manifest = {'version': '1.3.0', 'build': 10042, 'apk': stagingApk};

    test('a staging build accepts only its own pre-release download', () {
      expect(
        evaluateManifest(manifest, 10041, channel: 'staging').status,
        UpdateStatus.available,
      );
      expect(
        evaluateManifest(manifest, 10042, channel: 'staging').status,
        UpdateStatus.upToDate,
      );
      for (final link in [
        stagingApk.replaceFirst('10042', '10043'),
        stagingApk.replaceFirst('staging-latest', 'app-build-10042'),
        stagingApk.replaceFirst('StudentSphere-staging', 'StudentSphere'),
        stagingApk.replaceFirst('Student-information-app', 'other-project'),
        '$stagingApk?x=1',
      ]) {
        expect(
          evaluateManifest({...manifest, 'apk': link}, 10041, channel: 'staging')
              .status,
          UpdateStatus.invalid,
          reason: link,
        );
      }
    });

    test('the production app never follows a staging download', () {
      expect(
        evaluateManifest(manifest, 100, channel: 'production').status,
        UpdateStatus.invalid,
      );
    });

    test('the staging app never follows a production release', () {
      final production = {
        'version': '1.3.0',
        'build': 121,
        'apk': apk.replaceFirst('app-build-107', 'app-build-121'),
      };
      expect(
        evaluateManifest(production, 100, channel: 'staging').status,
        UpdateStatus.invalid,
      );
      expect(
        evaluateManifest(production, 100, channel: 'production').status,
        UpdateStatus.available,
      );
    });

    test('the default channel is production', () {
      expect(updateChannel, 'production');
    });
  });

  group('update status tells students what happened', () {
    Dio fakeDio(int status, String body) => Dio(
      BaseOptions(responseType: ResponseType.plain),
    )..httpClientAdapter = _FakeAdapter(status, body);

    final newer =
        '{"version":"1.2.0","build":107,"apk":"$apk","notes":"Faster feed"}';

    test('newer, same, older, broken and disabled manifests', () {
      final offered = evaluateManifest(newer, 106);
      expect(offered.status, UpdateStatus.available);
      expect(offered.update!.build, 107);
      expect(offered.message, isNull);

      final same = evaluateManifest(newer, 107);
      expect(same.status, UpdateStatus.upToDate);
      expect(same.update, isNull);
      expect(same.message, contains('build 107'));
      expect(evaluateManifest(newer, 200).status, UpdateStatus.upToDate);

      expect(evaluateManifest('not json', 1).status, UpdateStatus.invalid);
      expect(evaluateManifest(null, 1).status, UpdateStatus.invalid);
      expect(
        evaluateManifest({'version': '1.2.0', 'apk': apk}, 1).status,
        UpdateStatus.invalid,
      );
      expect(
        evaluateManifest({
          'version': '1.2.0',
          'build': 107,
          'apk': 'https://example.org/a.apk',
        }, 106).status,
        UpdateStatus.invalid,
      );
      expect(evaluateManifest(newer, 0).status, UpdateStatus.disabled);
    });

    test('every status has a message except an available update', () {
      for (final status in UpdateStatus.values) {
        final message = UpdateCheck(status, installedBuild: 5).message;
        expect(message == null, status == UpdateStatus.available);
      }
    });

    test('a reachable release manifest is evaluated', () async {
      final check = await checkUpdateStatus(
        installedBuild: 106,
        dio: fakeDio(200, newer),
        url: 'https://example.test/version.json',
      );
      expect(check.status, UpdateStatus.available);
      expect(check.update!.version, '1.2.0');
    });

    test('a missing release or garbled body is not "up to date"', () async {
      final missing = await checkUpdateStatus(
        installedBuild: 106,
        dio: fakeDio(404, 'Not Found'),
        url: 'https://example.test/version.json',
      );
      expect(missing.status, UpdateStatus.unavailable);

      final garbled = await checkUpdateStatus(
        installedBuild: 106,
        dio: fakeDio(200, '<html>oops</html>'),
        url: 'https://example.test/version.json',
      );
      expect(garbled.status, UpdateStatus.invalid);
    });

    test('an empty address or unknown installed build turns checks off', () async {
      expect(
        (await checkUpdateStatus(installedBuild: 106, url: '')).status,
        UpdateStatus.disabled,
      );
      expect(
        (await checkUpdateStatus(installedBuild: 0)).status,
        UpdateStatus.disabled,
      );
    });

    test('offline is reported as unavailable', () async {
      final check = await checkUpdateStatus(
        installedBuild: 1,
        url: 'https://127.0.0.1:1/version.json',
      );
      expect(check.status, UpdateStatus.unavailable);
      expect(check.message, contains('connection'));
    });
  });
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.status, this.body);

  final int status;
  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(body, status);

  @override
  void close({bool force = false}) {}
}
