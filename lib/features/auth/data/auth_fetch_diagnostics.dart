import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../core/logging/app_logger.dart';

enum AuthNetworkErrorCategory {
  dns,
  socketConnection,
  tlsHandshake,
  certificateValidation,
  timeout,
  otherClientError,
}

/// Sanitized debug-only diagnostic captured when an auth HTTP request fails
/// before receiving an HTTP response.
class AuthFetchDiagnostic {
  const AuthFetchDiagnostic({
    required this.category,
    required this.exceptionType,
    required this.sanitizedMessage,
    this.stackTraceSummary,
    required this.timestamp,
  });

  final AuthNetworkErrorCategory category;
  final String exceptionType;
  final String sanitizedMessage;
  final String? stackTraceSummary;
  final DateTime timestamp;

  String formatSummary() {
    final base = '[${category.name}] $exceptionType: $sanitizedMessage';
    if (stackTraceSummary == null || stackTraceSummary!.isEmpty) {
      return base;
    }
    return '$base\n$stackTraceSummary';
  }
}

class AuthFetchDiagnosticsClassifier {
  static final RegExp _emailPattern = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );

  static String sanitize(String input) {
    final redacted = StructuredAppLogger.redact(input);
    return redacted.replaceAll(_emailPattern, '***@***');
  }

  static AuthNetworkErrorCategory classify(
    Object error, {
    String? fallbackMessage,
  }) {
    final msg = (fallbackMessage ?? error.toString()).toLowerCase();

    if (error is TimeoutException ||
        msg.contains('timed out') ||
        msg.contains('timeoutexception') ||
        msg.contains('connection timeout')) {
      return AuthNetworkErrorCategory.timeout;
    }

    if (error is CertificateException ||
        msg.contains('certificate') ||
        msg.contains('x509') ||
        msg.contains('unable to get local issuer') ||
        msg.contains('self signed')) {
      return AuthNetworkErrorCategory.certificateValidation;
    }

    if (error is HandshakeException ||
        error is TlsException ||
        msg.contains('handshake') ||
        msg.contains('tls') ||
        msg.contains('ssl') ||
        msg.contains('wrong version number')) {
      return AuthNetworkErrorCategory.tlsHandshake;
    }

    if (msg.contains('failed host lookup') ||
        msg.contains('no such host') ||
        msg.contains('getaddrinfo') ||
        msg.contains('name or service not known') ||
        msg.contains('nodename nor servname')) {
      return AuthNetworkErrorCategory.dns;
    }

    if (error is SocketException ||
        msg.contains('socketexception') ||
        msg.contains('connection refused') ||
        msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('network is unreachable') ||
        msg.contains('semaphore timeout')) {
      return AuthNetworkErrorCategory.socketConnection;
    }

    return AuthNetworkErrorCategory.otherClientError;
  }

  static AuthFetchDiagnostic fromException(
    Object error,
    StackTrace? stackTrace, {
    String? overrideMessage,
  }) {
    final rawMessage = overrideMessage ?? error.toString();
    final sanitizedMsg = sanitize(rawMessage);
    final category = classify(error, fallbackMessage: rawMessage);

    String? traceSummary;
    if (stackTrace != null) {
      final lines = stackTrace
          .toString()
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(5)
          .map(sanitize)
          .toList();
      if (lines.isNotEmpty) {
        traceSummary = lines.join('\n');
      }
    }

    return AuthFetchDiagnostic(
      category: category,
      exceptionType: error.runtimeType.toString(),
      sanitizedMessage: sanitizedMsg,
      stackTraceSummary: traceSummary,
      timestamp: DateTime.now().toUtc(),
    );
  }
}

/// Debug-only HTTP client wrapper that captures the original underlying
/// exception and stack trace before `gotrue` wraps it into
/// `AuthRetryableFetchException`.
class DiagnosticHttpClient extends http.BaseClient {
  DiagnosticHttpClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  static AuthFetchDiagnostic? latestDiagnostic;

  static void clearLatest() {
    latestDiagnostic = null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (kDebugMode) {
      debugPrint(
        '[Flixora][AuthHTTP] ${request.method} '
        '${request.url.scheme}://${request.url.host}${request.url.path}',
      );
    }

    try {
      final response = await _inner.send(request);
      if (kDebugMode && response.statusCode >= 400) {
        debugPrint(
          '[Flixora][AuthHTTP] HTTP ${response.statusCode} '
          'for ${request.method} ${request.url.path}',
        );
      }
      return response;
    } catch (e, st) {
      final diagnostic = AuthFetchDiagnosticsClassifier.fromException(e, st);
      latestDiagnostic = diagnostic;
      if (kDebugMode) {
        debugPrint('[Flixora][AuthHTTP][ERROR] ${diagnostic.formatSummary()}');
      }
      rethrow;
    }
  }

  @override
  void close() {
    _inner.close();
  }
}
