import 'dart:async';

import 'package:http/http.dart' as http;

import '../../domain/services/routing_engine.dart';

/// Turns a transport-level error from an HTTP request into a
/// [RoutingException] with the right [RoutingFailureKind].
RoutingException transportFailure(String serviceName, Object error) {
  if (error is RoutingException) return error;
  if (error is TimeoutException) {
    return RoutingException(
      '$serviceName did not answer in time.',
      kind: RoutingFailureKind.timeout,
      cause: error,
    );
  }
  // http wraps SocketException and browser network errors in
  // ClientException. Anything else thrown by the client is also treated as
  // a connection problem, so it is retried and the next engine is tried.
  return RoutingException(
    error is http.ClientException
        ? 'Could not reach $serviceName. Check your connection.'
        : 'Could not reach $serviceName ($error).',
    kind: RoutingFailureKind.network,
    cause: error,
  );
}

/// Maps a non-success HTTP status to a [RoutingException], or returns
/// `null` when [response] should be parsed normally.
///
/// 429 is a rate limit (honouring `Retry-After` in seconds), 5xx is a
/// temporary service failure. 4xx responses are returned as `null` because
/// OSRM and Google put a machine-readable error code in the JSON body.
RoutingException? httpStatusFailure(String serviceName, http.Response res) {
  if (res.statusCode == 429) {
    final seconds = int.tryParse(res.headers['retry-after'] ?? '');
    return RoutingException(
      '$serviceName is busy (rate limited).',
      kind: RoutingFailureKind.rateLimited,
      retryAfter: seconds == null ? null : Duration(seconds: seconds),
    );
  }
  if (res.statusCode >= 500) {
    return RoutingException(
      '$serviceName is unavailable (HTTP ${res.statusCode}).',
      kind: RoutingFailureKind.serviceUnavailable,
    );
  }
  return null;
}

/// Shortens a response body for logs.
String truncateForLog(String body, [int max = 500]) => body.length <= max
    ? body
    : '${body.substring(0, max)}… (${body.length} chars)';
