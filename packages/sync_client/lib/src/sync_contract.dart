import 'package:campuscore_domain/campuscore_domain.dart';

enum SyncDisposition { accepted, duplicate, rejected, conflict, retry }

class SyncOperation {
  const SyncOperation({
    required this.operationId,
    required this.tenantId,
    required this.branchId,
    required this.actorId,
    required this.entityType,
    required this.entityId,
    required this.baseRevision,
    required this.schemaVersion,
    required this.payloadHash,
  });

  final String operationId;
  final TenantId tenantId;
  final BranchId branchId;
  final UserId actorId;
  final String entityType;
  final String entityId;
  final int baseRevision;
  final int schemaVersion;
  final String payloadHash;
}

/// Storage, cryptographic signing, HTTP/LAN transport and persistence are injected by
/// platform adapters. Do not implement sync by uploading the raw SQLite database file.
abstract interface class SyncRepository {
  Future<List<SyncOperation>> pendingOutbox({int limit = 100});
  Future<void> persistReceipt(String operationId, String signedReceipt);
  Future<void> applyCanonicalEvent(Map<String, Object?> event);
}
