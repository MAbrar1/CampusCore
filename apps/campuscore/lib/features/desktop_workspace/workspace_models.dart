/// Wire models for SLC-002 desktop workspace sign-in and relocation.
library;

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

class WorkspaceStage {
  const WorkspaceStage({
    required this.key,
    required this.entityTypes,
    required this.estimatedBytes,
  });

  final String key;
  final List<String> entityTypes;
  final int estimatedBytes;

  factory WorkspaceStage.fromJson(Map<String, Object?> json) => WorkspaceStage(
    key: '${json['key'] ?? ''}',
    entityTypes: (json['entityTypes'] is List)
        ? (json['entityTypes'] as List)
              .map((item) => '$item')
              .where((item) => item.isNotEmpty)
              .toList(growable: false)
        : const <String>[],
    estimatedBytes: _asInt(json['estimatedBytes']),
  );
}

class WorkspaceSignInSession {
  const WorkspaceSignInSession({
    required this.id,
    required this.deviceId,
    required this.actorId,
    required this.roleKey,
    required this.stages,
    required this.stageIndex,
    required this.bytesTotal,
    required this.bytesDone,
    required this.cursor,
    required this.status,
    required this.revision,
    required this.updatedAt,
  });

  final String id;
  final String deviceId;
  final String actorId;
  final String roleKey;
  final List<WorkspaceStage> stages;
  final int stageIndex;
  final int bytesTotal;
  final int bytesDone;
  final int cursor;
  final String status;
  final int revision;
  final DateTime updatedAt;

  bool get isComplete => status == 'completed';
  int get remainingBytes {
    final remaining = bytesTotal - bytesDone;
    return remaining < 0 ? 0 : remaining;
  }

  factory WorkspaceSignInSession.fromJson(Map<String, Object?> json) {
    final stages = json['stages'];
    return WorkspaceSignInSession(
      id: '${json['id'] ?? ''}',
      deviceId: '${json['deviceId'] ?? ''}',
      actorId: '${json['actorId'] ?? ''}',
      roleKey: '${json['roleKey'] ?? 'general'}',
      stages: stages is List
          ? stages
                .whereType<Map>()
                .map(
                  (item) => WorkspaceStage.fromJson(
                    Map<String, Object?>.from(item),
                  ),
                )
                .toList(growable: false)
          : const <WorkspaceStage>[],
      stageIndex: _asInt(json['stageIndex']),
      bytesTotal: _asInt(json['bytesTotal']),
      bytesDone: _asInt(json['bytesDone']),
      cursor: _asInt(json['cursor']),
      status: '${json['status'] ?? 'active'}',
      revision: _asInt(json['revision']),
      updatedAt:
          DateTime.tryParse('${json['updatedAt'] ?? ''}')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

class WorkspaceSignInResult {
  const WorkspaceSignInResult({required this.session, required this.resumed});

  final WorkspaceSignInSession session;
  final bool resumed;
}

class WorkspaceRelocationReport {
  const WorkspaceRelocationReport({
    required this.id,
    required this.workspaceId,
    required this.deviceId,
    required this.operationId,
    required this.manifestSha256,
    required this.state,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final String workspaceId;
  final String deviceId;
  final String operationId;
  final String manifestSha256;
  final String state;
  final String note;
  final DateTime createdAt;

  factory WorkspaceRelocationReport.fromJson(Map<String, Object?> json) =>
      WorkspaceRelocationReport(
        id: '${json['id'] ?? ''}',
        workspaceId: '${json['workspaceId'] ?? ''}',
        deviceId: '${json['deviceId'] ?? ''}',
        operationId: '${json['operationId'] ?? ''}',
        manifestSha256: '${json['manifestSha256'] ?? ''}',
        state: '${json['state'] ?? ''}',
        note: '${json['note'] ?? ''}',
        createdAt:
            DateTime.tryParse('${json['createdAt'] ?? ''}')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
}

class WorkspaceRelocationReportResult {
  const WorkspaceRelocationReportResult({
    required this.report,
    required this.replayed,
  });

  final WorkspaceRelocationReport report;
  final bool replayed;
}
