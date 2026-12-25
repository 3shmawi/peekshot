import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Native configuration that must stay secure in every release.
void main() {
  group('Android', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();

    test('does not allow cleartext (http) traffic', () {
      expect(manifest, isNot(contains('usesCleartextTraffic="true"')));
    });

    test('release builds may open sockets (matches need them)', () {
      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.INTERNET"/>',
        ),
      );
    });

    test('release builds are not debuggable', () {
      expect(manifest, isNot(contains('android:debuggable="true"')));
    });

    test('only the launcher activity is exported', () {
      final exported = RegExp('android:exported="true"').allMatches(manifest);
      expect(exported.length, 1);
    });
  });

  group('iOS', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();

    test('App Transport Security is not disabled', () {
      final arbitraryLoads = RegExp(
        r'<key>NSAllowsArbitraryLoads</key>\s*<true/>',
      );
      expect(arbitraryLoads.hasMatch(plist), isFalse);
    });

    // new_project.sh adds these; its patch once failed silently on
    // flavorizr's indented Info.plist, so they are checked here.
    bool has(String key, String value) =>
        RegExp('<key>${RegExp.escape(key)}</key>\\s*${RegExp.escape(value)}')
            .hasMatch(plist);

    test('explains the local network prompt', () {
      expect(
        RegExp(r'<key>NSLocalNetworkUsageDescription</key>\s*<string>[^<]{20,}')
            .hasMatch(plist),
        isTrue,
      );
    });

    test('declares exempt encryption (no export question per build)', () {
      expect(has('ITSAppUsesNonExemptEncryption', '<false/>'), isTrue);
    });

    test('the custom scheme opens the app (deep links)', () {
      expect(has('FlutterDeepLinkingEnabled', '<true/>'), isTrue);
      expect(plist, contains('<string>peekshot</string>'));
    });

    test('ships a privacy manifest in the Runner target', () {
      final manifest = File('ios/Runner/PrivacyInfo.xcprivacy');
      expect(manifest.existsSync(), isTrue);
      final xml = manifest.readAsStringSync();
      // No tracking (no ad SDKs); add NSPrivacyTrackingDomains if that changes.
      expect(
        RegExp(r'<key>NSPrivacyTracking</key>\s*<false/>').hasMatch(xml),
        isTrue,
      );
      // Crash and error reports are the only data collected.
      expect(xml, contains('NSPrivacyCollectedDataTypeCrashData'));
      expect(
        xml,
        isNot(contains('NSPrivacyCollectedDataTypeProductInteraction')),
      );
      expect(xml, contains('NSPrivacyAccessedAPICategoryUserDefaults'));
      // Only files in the Resources build phase reach the app bundle.
      final project = File('ios/Runner.xcodeproj/project.pbxproj')
          .readAsStringSync();
      expect(project, contains('PrivacyInfo.xcprivacy in Resources'));
    });

    test('declares English and Arabic', () {
      expect(
        RegExp(
          r'<key>CFBundleLocalizations</key>\s*<array>\s*<string>en</string>'
          r'\s*<string>ar</string>',
        ).hasMatch(plist),
        isTrue,
      );
    });
  });
}
