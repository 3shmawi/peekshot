/// No backend: the app keeps its data on the device. Core code only uses
/// the backend-neutral calls below; add Supabase, Firebase or your REST API
/// (`scripts/add_module.sh api`) when the app needs a server.
abstract final class Backend {
  static const name = 'none';

  /// Nothing to configure: the version-update gate stays off.
  static bool get isConfigured => false;

  static Future<void> init() async {}

  static Future<Map<String, dynamic>?> appVersion(String platform) async =>
      null;
}
