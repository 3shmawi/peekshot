import 'package:flutter/foundation.dart';

/// Every app-wide redirect, in order (first match wins). The router calls
/// this on each navigation and again when [redirectChanges] fires.
String? appRedirect(Uri uri) {
  return null;
}

/// What [appRedirect] depends on.
Listenable get redirectChanges => Listenable.merge([]);
