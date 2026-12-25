import 'package:flutter/widgets.dart';
import 'package:peekshot/core/backend/backend.dart';
import 'package:peekshot/core/device/test_device.dart';
import 'package:peekshot/core/di/dependencies.dart';
import 'package:peekshot/core/monitoring/monitoring.dart';
import 'package:peekshot/core/theme/app_fonts.dart';
import 'package:peekshot/core/ui/app_ui.dart';

/// Starts monitoring first, then initialises every core service and runs
/// the app. Anything that fails during start-up is reported.
Future<void> bootstrap(Widget Function() builder) async {
  WidgetsFlutterBinding.ensureInitialized();
  AppFonts.registerLicenses();
  // Before monitoring: it stays off on Google's test devices.
  await TestDevice.detect();
  await Monitoring.run(() async {
    await Backend.init();
    await Dependencies.init();
    await AppUi.initialize();
    return AppUi.wrap(builder());
  });
}
