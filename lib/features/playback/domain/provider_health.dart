import '../../../core/errors/app_failure.dart';

/// Operational health classification for a streaming provider.
enum ProviderHealthStatus {
  unknown,
  healthy,
  degraded,
  unavailable,
}

/// Structured health and diagnostics snapshot for a registered provider.
class ProviderStatusReport {
  const ProviderStatusReport({
    required this.providerId,
    required this.providerName,
    required this.enabled,
    this.status = ProviderHealthStatus.unknown,
    this.lastCheckedAt,
    this.lastLatency,
    this.lastError,
    this.consecutiveFailures = 0,
    this.sourcesResolvedLastRun = 0,
  });

  final String providerId;
  final String providerName;
  final bool enabled;
  final ProviderHealthStatus status;
  final DateTime? lastCheckedAt;
  final Duration? lastLatency;
  final AppFailure? lastError;
  final int consecutiveFailures;
  final int sourcesResolvedLastRun;

  ProviderStatusReport copyWith({
    bool? enabled,
    ProviderHealthStatus? status,
    DateTime? lastCheckedAt,
    Duration? lastLatency,
    AppFailure? lastError,
    bool clearError = false,
    int? consecutiveFailures,
    int? sourcesResolvedLastRun,
  }) {
    return ProviderStatusReport(
      providerId: providerId,
      providerName: providerName,
      enabled: enabled ?? this.enabled,
      status: status ?? this.status,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      lastLatency: lastLatency ?? this.lastLatency,
      lastError: clearError ? null : (lastError ?? this.lastError),
      consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
      sourcesResolvedLastRun:
          sourcesResolvedLastRun ?? this.sourcesResolvedLastRun,
    );
  }
}
