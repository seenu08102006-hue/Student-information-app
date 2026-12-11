import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studentpulse/core/version.dart';

void main() {
  test('version shown in the app matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*([^+\s]+)', multiLine: true).firstMatch(pubspec);
    expect(match, isNotNull);
    expect(appVersion, match!.group(1));
  });
}
