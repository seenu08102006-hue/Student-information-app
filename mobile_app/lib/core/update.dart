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
  defaultValue: 'https://github.com/seenu08102006-hue/Student-information-app'
      '/releases/latest/download/version.json',
);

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

/// Reads a manifest and returns the update it offers, or null when it is not
/// newer than [installedBuild] or does not make sense. Only an https link is
/// accepted, so a bad manifest can never point the phone at something else.
AppUpdate? parseUpdateManifest(Object? data, int installedBuild) {
  if (data is String) {
    try {
      data = jsonDecode(data);
    } on FormatException {
      return null;
    }
  }
  if (data is! Map) return null;
  final build = data['build'];
  final version = data['version'];
  final apk = Uri.tryParse('${data['apk'] ?? ''}');
  if (build is! int || version is! String || version.isEmpty) return null;
  if (apk == null || apk.scheme != 'https' || apk.host.isEmpty) return null;
  if (build <= installedBuild) return null;
  final notes = data['notes'];
  return AppUpdate(
    version: version,
    build: build,
    apk: apk,
    notes: notes is String ? notes.trim() : '',
  );
}

/// Asks the release manifest whether a newer build exists. Never throws:
/// being offline or GitHub being slow just means "no update right now".
Future<AppUpdate?> checkForUpdate({
  required int installedBuild,
  Dio? dio,
  String url = updateManifestUrl,
}) async {
  if (url.isEmpty) return null;
  final client = dio ??
      Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        responseType: ResponseType.plain,
      ));
  try {
    final response = await client.get<Object?>(url);
    return parseUpdateManifest(response.data, installedBuild);
  } catch (_) {
    return null;
  }
}

/// The installed build number (Android versionCode).
final installedBuildProvider = FutureProvider<int>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return int.tryParse(info.buildNumber) ?? 0;
});

/// The update on offer, if any. Checked once per app start; Profile ->
/// "Check for updates" refreshes it.
final updateProvider = FutureProvider<AppUpdate?>((ref) async {
  final installed = await ref.watch(installedBuildProvider.future);
  return checkForUpdate(installedBuild: installed);
});
