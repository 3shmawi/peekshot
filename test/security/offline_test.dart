import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app is offline: no analytics, no hosted backend
/// (docs/decisions/0001).
void main() {
  test('no analytics or hosted-backend package is depended on', () {
    for (final path in ['pubspec.yaml', 'pubspec.lock']) {
      final content = File(path).readAsStringSync().toLowerCase();
      for (final package in [
        'posthog',
        'firebase_analytics',
        'supabase',
        'clarity_flutter',
      ]) {
        expect(content, isNot(contains(package)), reason: '$package in $path');
      }
    }
  });

  test('PostHog is not in the code or native configuration', () {
    final files = [
      ...Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where(
            (file) => file.path.endsWith('.dart') || file.path.endsWith('.arb'),
          ),
      for (final path in [
        'android/app/src/main/AndroidManifest.xml',
        'ios/Runner/Info.plist',
        'ios/Runner/PrivacyInfo.xcprivacy',
        'env/example.json',
      ])
        File(path),
    ];
    for (final file in files) {
      expect(
        file.readAsStringSync().toLowerCase(),
        isNot(contains('posthog')),
        reason: file.path,
      );
    }
  });
}
