import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:peekshot/core/backend/backend_errors.dart';

/// Every error the UI can show, independent of where it came from
/// (the backend, HTTP, platform). Repositories return these inside a `Result`
/// instead of throwing.
@immutable
sealed class AppFailure implements Exception {
  const new([this.cause]);

  /// The original error, for logs and monitoring — never shown to users.
  final Object? cause;

  /// Worth retrying automatically (the device or server may recover).
  bool get isRetryable => false;

  /// Maps any thrown error to a failure.
  static AppFailure from(Object error) => switch (error) {
    AppFailure() => error,
    SocketException() || HttpException() => NetworkFailure(error),
    TimeoutException() => TimeoutFailure(error),
    FormatException() => ValidationFailure(error),
    // REST API errors (Dio): core/api/api_errors.dart.
    // Backend errors (Supabase / Firebase): core/backend/backend_errors.dart.
    _ => backendFailure(error) ?? UnknownFailure(error),
  };
}

/// No internet or the host can't be reached.
final class NetworkFailure extends AppFailure {
  const new([super.cause]);

  @override
  bool get isRetryable => true;
}

final class TimeoutFailure extends AppFailure {
  const new([super.cause]);

  @override
  bool get isRetryable => true;
}

/// Not signed in, session expired, or not allowed (RLS).
final class UnauthorizedFailure extends AppFailure {
  const new([super.cause]);
}

final class NotFoundFailure extends AppFailure {
  const new([super.cause]);
}

/// Invalid input or data in an unexpected shape.
final class ValidationFailure extends AppFailure {
  const new([super.cause]);
}

final class ServerFailure extends AppFailure {
  const new([super.cause]);

  @override
  bool get isRetryable => true;
}

final class UnknownFailure extends AppFailure {
  const new([super.cause]);
}

/// An error that only means "no network right now" or "the server was down
/// for a moment": no connection, a timeout, or a gateway or server that
/// answered 502/503/504. Not a bug: the app already shows offline or
/// retries, so `Monitoring` never reports it (and Sentry's `beforeSend`
/// drops it). A 500, a permission error or anything unexpected is still
/// reported.
bool isOutage(Object error) =>
    backendOutage(error) ||
    switch (AppFailure.from(error)) {
      NetworkFailure() || TimeoutFailure() => true,
      _ => false,
    };
