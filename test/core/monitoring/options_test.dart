import 'package:flutter_test/flutter_test.dart';
import 'package:peekshot/core/monitoring/monitoring.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  test('Sentry sends crash and error reports only', () {
    final options = SentryFlutterOptions();
    Monitoring.configure(options);

    expect(options.sendDefaultPii, isFalse);
    expect(options.enableAutoSessionTracking, isFalse);
    expect(options.attachScreenshot, isFalse);
    expect(options.attachViewHierarchy, isFalse);
    expect(options.enablePrintBreadcrumbs, isFalse);
    expect(options.enableUserInteractionBreadcrumbs, isFalse);
    expect(options.enableUserInteractionTracing, isFalse);
    expect(options.enableAutoPerformanceTracing, isFalse);
    expect(options.tracesSampleRate, isNull);
    expect(options.tracesSampler, isNull);
    expect(options.replay.sessionSampleRate, 0);
    expect(options.replay.onErrorSampleRate, 0);
    expect(options.beforeSend, isNotNull);
  });
}
