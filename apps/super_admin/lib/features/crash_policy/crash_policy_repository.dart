/// The caller lacks crash-policy platform permission.
class CrashPolicyAccessDeniedException implements Exception {
  const CrashPolicyAccessDeniedException([
    this.message =
        'A platform operator with crash-policy permission is required.',
  ]);

  final String message;

  @override
  String toString() => 'CrashPolicyAccessDeniedException: $message';
}

/// The console API could not be reached.
class CrashPolicyOfflineException implements Exception {
  const CrashPolicyOfflineException();

  @override
  String toString() => 'CrashPolicyOfflineException';
}

/// Any other server problem, including validation or unavailable policy store.
class CrashPolicyRequestException implements Exception {
  const CrashPolicyRequestException(this.message, {this.code = ''});

  final String message;
  final String code;

  @override
  String toString() => 'CrashPolicyRequestException($code): $message';
}

/// One school's crash-reporting policy.
class CrashPolicy {
  const CrashPolicy({required this.tenantId, required this.allowed});

  final String tenantId;
  final bool allowed;
}

abstract interface class CrashPolicyRepository {
  Future<CrashPolicy> fetch(String tenantId);

  Future<CrashPolicy> setAllowed(String tenantId, {required bool allowed});
}
