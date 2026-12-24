import 'package:campuscore_domain/campuscore_domain.dart';

enum SyncDisposition {
  accepted,
  duplicate,
  rejected,
  conflict,
  retry;

  bool get isFinal =>
      this == SyncDisposition.accepted ||
      this == SyncDisposition.duplicate ||
      this == SyncDisposition.rejected;

  bool get requiresOperatorAttention => this == SyncDisposition.conflict;
}

class SyncOperation {
  SyncOperation({
    required this.operationId,
    required this.tenantId,
    required this.branchId,
    required this.actorId,
    required this.entityType,
    required this.entityId,
    required this.baseRevision,
    required this.schemaVersion,
    required this.payloadHash,
  }) {
    if (operationId.trim().isEmpty) {
      throw ArgumentError.value(operationId, 'operationId', 'must not be empty');
    }
    if (!tenantId.isValid) {
      throw ArgumentError.value(tenantId, 'tenantId', 'must not be empty');
    }
    if (!branchId.isValid) {
      throw ArgumentError.value(branchId, 'branchId', 'must not be empty');
    }
    if (!actorId.isValid) {
      throw ArgumentError.value(actorId, 'actorId', 'must not be empty');
    }
    if (entityType.trim().isEmpty) {
      throw ArgumentError.value(entityType, 'entityType', 'must not be empty');
    }
    if (entityId.trim().isEmpty) {
      throw ArgumentError.value(entityId, 'entityId', 'must not be empty');
    }
    if (baseRevision < 0) {
      throw ArgumentError.value(baseRevision, 'baseRevision', 'must be >= 0');
    }
    if (schemaVersion < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion', 'must be >= 1');
    }
    if (payloadHash.trim().isEmpty) {
      throw ArgumentError.value(payloadHash, 'payloadHash', 'must not be empty');
    }
  }

  final String operationId;
  final TenantId tenantId;
  final BranchId branchId;
  final UserId actorId;
  final String entityType;
  final String entityId;
  final int baseRevision;
  final int schemaVersion;
  final String payloadHash;

  SyncOperation copyWith({
    String? operationId,
    TenantId? tenantId,
    BranchId? branchId,
    UserId? actorId,
    String? entityType,
    String? entityId,
    int? baseRevision,
    int? schemaVersion,
    String? payloadHash,
  }) {
    return SyncOperation(
      operationId: operationId ?? this.operationId,
      tenantId: tenantId ?? this.tenantId,
      branchId: branchId ?? this.branchId,
      actorId: actorId ?? this.actorId,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      baseRevision: baseRevision ?? this.baseRevision,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      payloadHash: payloadHash ?? this.payloadHash,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SyncOperation &&
            other.operationId == operationId &&
            other.tenantId == tenantId &&
            other.branchId == branchId &&
            other.actorId == actorId &&
            other.entityType == entityType &&
            other.entityId == entityId &&
            other.baseRevision == baseRevision &&
            other.schemaVersion == schemaVersion &&
            other.payloadHash == payloadHash;
  }

  @override
  int get hashCode => Object.hash(
        operationId,
        tenantId,
        branchId,
        actorId,
        entityType,
        entityId,
        baseRevision,
        schemaVersion,
        payloadHash,
      );
}

/// Storage, cryptographic signing, HTTP/LAN transport and persistence are injected by
/// platform adapters. Do not implement sync by uploading the raw SQLite database file.
abstract interface class SyncRepository {
  Future<List<SyncOperation>> pendingOutbox({int limit = 100});
  Future<void> persistReceipt(String operationId, String signedReceipt);
  Future<void> applyCanonicalEvent(Map<String, Object?> event);
}
