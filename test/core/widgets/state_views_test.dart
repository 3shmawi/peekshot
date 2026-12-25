import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:peekshot/core/network/app_failure.dart';
import 'package:peekshot/core/widgets/state_views.dart';

import '../../helpers/pump_app.dart';

void main() {
  group(ErrorView, () {
    testWidgets('shows a friendly message and retries', (tester) async {
      var retried = false;
      await tester.pumpApp(
        Scaffold(
          body: ErrorView(
            failure: const NetworkFailure(),
            onRetry: () => retried = true,
          ),
        ),
      );

      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      await tester.tap(find.text(l10nEn.retry));
      expect(retried, isTrue);
      await tester.expectAccessible();
    });

    testWidgets('never shows technical details', (tester) async {
      await tester.pumpApp(
        Scaffold(
          body: ErrorView(failure: UnknownFailure(StateError('db password'))),
        ),
      );
      expect(find.textContaining('db password'), findsNothing);
      expect(find.text(l10nEn.errorUnknown), findsOneWidget);
    });
  });

  testWidgets('EmptyView shows its message', (tester) async {
    await tester.pumpApp(const Scaffold(body: EmptyView(message: 'Nothing')));
    expect(find.text('Nothing'), findsOneWidget);
  });
}
