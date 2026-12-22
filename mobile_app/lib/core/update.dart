import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'brand.dart';

/// Where the newest release describes itself. Every push to `main` that
/// changes the app makes GitHub Actions build a signed APK and publish it as
/// the latest GitHub Release, with this small file beside it:
///
///     {"version": "1.1.0", "build": 107,
///      "apk": "https://github.com/.../StudentSphere.apk", "notes": "..."}
///
/// Override with --dart-define=UPDATE_MANIFEST_URL=... (empty turns the
/// check off).
const updateManifestUrl = String.fromEnvironment(
  'UPDATE_MANIFEST_URL',
  defaultValue:
      'https://github.com/seenu08102006-hue/Student-information-app'
      '/releases/latest/download/version.json',
);

/// Which release channel this build follows. Production builds follow the
/// public releases; the separate staging test app follows only the rolling
/// `staging-latest` pre-release (see .github/workflows/personal-ai.yml).
const updateChannel = String.fromEnvironment(
  'UPDATE_CHANNEL',
  defaultValue: 'production',
);

const _releaseBase =
    '/seenu08102006-hue/Student-information-app/releases/download';

/// The only download paths a manifest may point to for [build].
List<String> allowedApkPaths(String channel, int build) => channel == 'staging'
    ? ['$_releaseBase/staging-latest/StudentSphere-staging-$build.apk']
    : [
        '$_releaseBase/app-build-$build/StudentSphere.apk',
        '$_releaseBase/app-build-$build/StudentPulse.apk',
      ];

/// A newer build than the one installed.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.build,
    required this.apk,
    required this.notes,
  });

  final String version;
  final int build;
  final Uri apk;
  final String notes;

  String get label => '$appName $version (build $build)';
}

/// Why a check ended the way it did, so the app can tell a student
/// "you are up to date" apart from "could not check".
enum UpdateStatus { available, upToDate, unavailable, invalid, disabled }

class UpdateCheck {
  const UpdateCheck(this.status, {this.update, this.installedBuild = 0});

  final UpdateStatus status;
  final AppUpdate? update;
  final int installedBuild;

  /// Text for a student who tapped "Check for updates"; null when an update
  /// is available (the update dialog speaks for itself).
  String? get message => switch (status) {
    UpdateStatus.available => null,
    UpdateStatus.upToDate =>
      'You already have the latest version (build $installedBuild).',
    UpdateStatus.unavailable =>
      'Could not reach the update server. Check your connection and try again.',
    UpdateStatus.invalid =>
      'The update information looked wrong, so it was ignored. Try again later.',
    UpdateStatus.disabled => 'Update checks are turned off in this build.',
  };
}

/// Reads a manifest and says what it means for [installedBuild]. The offered
/// download must be an APK from this project's GitHub release, matching the
/// advertised build.
UpdateCheck evaluateManifest(
  Object? data,
  int installedBuild, {
  String channel = updateChannel,
}) {
  if (installedBuild <= 0) return const UpdateCheck(UpdateStatus.disabled);
  UpdateCheck bad() =>
      UpdateCheck(UpdateStatus.invalid, installedBuild: installedBuild);
  if (data is String) {
    try {
      data = jsonDecode(data);
    } on FormatException {
      return bad();
    }
  }
  if (data is! Map) return bad();
  final build = data['build'];
  final version = data['version'];
  if (build is! int || version is! String || version.isEmpty) return bad();
  if (build <= installedBuild) {
    return UpdateCheck(UpdateStatus.upToDate, installedBuild: installedBuild);
  }
  final apk = Uri.tryParse('${data['apk'] ?? ''}');
  if (apk == null ||
      apk.scheme != 'https' ||
      apk.host != 'github.com' ||
      apk.userInfo.isNotEmpty ||
      apk.port != 443 ||
      apk.hasQuery ||
      apk.hasFragment) {
    return bad();
  }
  if (!allowedApkPaths(channel, build).contains(apk.path)) return bad();
  final notes = data['notes'];
  return UpdateCheck(
    UpdateStatus.available,
    installedBuild: installedBuild,
    update: AppUpdate(
      version: version,
      build: build,
      apk: apk,
      notes: notes is String ? notes.trim() : '',
    ),
  );
}

/// The update a manifest offers, or null when it is not newer than
/// [installedBuild] or does not make sense.
AppUpdate? parseUpdateManifest(
  Object? data,
  int installedBuild, {
  String channel = updateChannel,
}) => evaluateManifest(data, installedBuild, channel: channel).update;

/// Asks the release manifest whether a newer build exists. Never throws:
/// being offline or GitHub being slow is reported as [UpdateStatus.unavailable].
Future<UpdateCheck> checkUpdateStatus({
  required int installedBuild,
  Dio? dio,
  String url = updateManifestUrl,
  String channel = updateChannel,
}) async {
  if (url.isEmpty || installedBuild <= 0) {
    return const UpdateCheck(UpdateStatus.disabled);
  }
  final client =
      dio ??
      Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          responseType: ResponseType.plain,
        ),
      );
  try {
    final response = await client.get<Object?>(
      url,
      options: Options(headers: {'Cache-Control': 'no-cache'}),
    );
    return evaluateManifest(response.data, installedBuild, channel: channel);
  } catch (_) {
    return UpdateCheck(UpdateStatus.unavailable, installedBuild: installedBuild);
  } finally {
    if (dio == null) client.close(force: true);
  }
}

/// Like [checkUpdateStatus], for callers that only want the update itself.
Future<AppUpdate?> checkForUpdate({
  required int installedBuild,
  Dio? dio,
  String url = updateManifestUrl,
}) async => (await checkUpdateStatus(
  installedBuild: installedBuild,
  dio: dio,
  url: url,
)).update;

/// In-memory policy for foreground checks. Recheck after a pause, but show
/// each build at most once per session unless the student explicitly asks.
class UpdatePromptGate {
  UpdatePromptGate({this.interval = const Duration(minutes: 5)});
  final Duration interval;
  DateTime? _lastCheck;
  int? _offeredBuild;
  bool _checking = false;

  bool begin(DateTime now, {bool force = false}) {
    if (_checking) return false;
    final last = _lastCheck;
    if (!force && last != null && now.difference(last) < interval) return false;
    _lastCheck = now;
    _checking = true;
    return true;
  }

  bool shouldOffer(int build, {bool force = false}) {
    if (!force && _offeredBuild == build) return false;
    _offeredBuild = build;
    return true;
  }

  void finish() => _checking = false;
}

/// The installed build number (Android versionCode).
final installedBuildProvider = FutureProvider<int>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return int.tryParse(info.buildNumber) ?? 0;
});

/// The update on offer, if any. Automatic foreground checks and Profile
/// invalidate this provider before asking the release manifest.
final updateProvider = FutureProvider<AppUpdate?>((ref) async {
  final installed = await ref.watch(installedBuildProvider.future);
  return checkForUpdate(installedBuild: installed);
});
