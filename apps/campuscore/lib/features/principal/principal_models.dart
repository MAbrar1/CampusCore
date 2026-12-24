List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

List<String> _stringList(Object? value) => <String>[
      if (value is List)
        for (final item in value)
          if (item != null) '$item',
    ];

int _intOf(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// One dashboard figure with its definition, source tables, refresh time and
/// derived freshness. A stale figure is never shown as live.
class PrincipalMetric {
  const PrincipalMetric({
    this.key = '',
    this.label = '',
    this.value = 0,
    this.unit = '',
    this.periodDate = '',
    this.definition = '',
    this.sourceTables = const <String>[],
    this.refreshedAt = '',
    this.recordedBy = '',
    this.ageSeconds = 0,
    this.stale = false,
    this.freshness = 'fresh',
    this.id = '',
  });

  final String id;
  final String key;
  final String label;
  final int value;
  final String unit;
  final String periodDate;
  final String definition;
  final List<String> sourceTables;
  final String refreshedAt;
  final String recordedBy;
  final int ageSeconds;
  final bool stale;
  final String freshness;

  factory PrincipalMetric.fromJson(Map<String, Object?> json) => PrincipalMetric(
        id: '${json['id'] ?? ''}',
        key: '${json['key'] ?? ''}',
        label: '${json['label'] ?? ''}',
        value: _intOf(json['value']),
        unit: '${json['unit'] ?? ''}',
        periodDate: '${json['periodDate'] ?? ''}',
        definition: '${json['definition'] ?? ''}',
        sourceTables: _stringList(json['sourceTables']),
        refreshedAt: '${json['refreshedAt'] ?? ''}',
        recordedBy: '${json['recordedBy'] ?? ''}',
        ageSeconds: _intOf(json['ageSeconds']),
        stale: json['stale'] == true,
        freshness: '${json['freshness'] ?? 'fresh'}',
      );
}

/// A class the principal must look at today.
class PrincipalAttentionClass {
  const PrincipalAttentionClass({required this.id, this.className = '', this.reason = '', this.at = '', this.by = ''});

  final String id;
  final String className;
  final String reason;
  final String at;
  final String by;

  factory PrincipalAttentionClass.fromJson(Map<String, Object?> json) => PrincipalAttentionClass(
        id: '${json['id'] ?? ''}',
        className: '${json['className'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class PrincipalRiskEvent {
  const PrincipalRiskEvent({required this.id, this.decision = '', this.note = '', this.at = '', this.by = ''});

  final String id;
  final String decision;
  final String note;
  final String at;
  final String by;

  factory PrincipalRiskEvent.fromJson(Map<String, Object?> json) => PrincipalRiskEvent(
        id: '${json['id'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        note: '${json['note'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

/// One early-risk radar item with an explainable score and suggested action.
class PrincipalRisk {
  const PrincipalRisk({
    required this.id,
    this.category = '',
    this.title = '',
    this.reason = '',
    this.suggestedAction = '',
    this.factors = const <String>[],
    this.score = 0,
    this.subjectType = '',
    this.subjectId = '',
    this.ownerCall = false,
    this.status = 'open',
    this.detectedAt = '',
    this.detectedBy = '',
    this.events = const <PrincipalRiskEvent>[],
  });

  final String id;
  final String category;
  final String title;
  final String reason;
  final String suggestedAction;
  final List<String> factors;
  final int score;
  final String subjectType;
  final String subjectId;
  final bool ownerCall;
  final String status;
  final String detectedAt;
  final String detectedBy;
  final List<PrincipalRiskEvent> events;

  factory PrincipalRisk.fromJson(Map<String, Object?> json) => PrincipalRisk(
        id: '${json['id'] ?? ''}',
        category: '${json['category'] ?? ''}',
        title: '${json['title'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        suggestedAction: '${json['suggestedAction'] ?? ''}',
        factors: _stringList(json['factors']),
        score: _intOf(json['score']),
        subjectType: '${json['subjectType'] ?? ''}',
        subjectId: '${json['subjectId'] ?? ''}',
        ownerCall: json['ownerCall'] == true,
        status: '${json['status'] ?? 'open'}',
        detectedAt: '${json['detectedAt'] ?? ''}',
        detectedBy: '${json['detectedBy'] ?? ''}',
        events: [for (final item in _mapList(json['events'])) PrincipalRiskEvent.fromJson(item)],
      );
}

class PrincipalAnomalyReview {
  const PrincipalAnomalyReview({required this.id, this.decision = '', this.note = '', this.at = '', this.by = ''});

  final String id;
  final String decision;
  final String note;
  final String at;
  final String by;

  factory PrincipalAnomalyReview.fromJson(Map<String, Object?> json) => PrincipalAnomalyReview(
        id: '${json['id'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        note: '${json['note'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

/// One ranked, explained anomaly alert.
class PrincipalAnomaly {
  const PrincipalAnomaly({
    required this.id,
    this.kind = '',
    this.observed = 0,
    this.baseline = 0,
    this.thresholdPercent = 0,
    this.deviationPercent = 0,
    this.score = 0,
    this.explanation = '',
    this.subjectRef = '',
    this.status = 'open',
    this.detectedAt = '',
    this.detectedBy = '',
    this.reviews = const <PrincipalAnomalyReview>[],
  });

  final String id;
  final String kind;
  final int observed;
  final int baseline;
  final int thresholdPercent;
  final int deviationPercent;
  final int score;
  final String explanation;
  final String subjectRef;
  final String status;
  final String detectedAt;
  final String detectedBy;
  final List<PrincipalAnomalyReview> reviews;

  factory PrincipalAnomaly.fromJson(Map<String, Object?> json) => PrincipalAnomaly(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        observed: _intOf(json['observed']),
        baseline: _intOf(json['baseline']),
        thresholdPercent: _intOf(json['thresholdPercent']),
        deviationPercent: _intOf(json['deviationPercent']),
        score: _intOf(json['score']),
        explanation: '${json['explanation'] ?? ''}',
        subjectRef: '${json['subjectRef'] ?? ''}',
        status: '${json['status'] ?? 'open'}',
        detectedAt: '${json['detectedAt'] ?? ''}',
        detectedBy: '${json['detectedBy'] ?? ''}',
        reviews: [for (final item in _mapList(json['reviews'])) PrincipalAnomalyReview.fromJson(item)],
      );
}

class PrincipalOverview {
  const PrincipalOverview({
    this.metrics = const <PrincipalMetric>[],
    this.healthScore = 0,
    this.healthBasis = const <String>[],
    this.attentionClasses = const <PrincipalAttentionClass>[],
    this.risks = const <PrincipalRisk>[],
    this.ownerCallList = const <PrincipalRisk>[],
    this.anomalies = const <PrincipalAnomaly>[],
    this.staleMetrics = 0,
    this.openRisks = 0,
    this.openAnomalies = 0,
    this.generatedAt = '',
    this.auditCount = 0,
  });

  final List<PrincipalMetric> metrics;
  final int healthScore;
  final List<String> healthBasis;
  final List<PrincipalAttentionClass> attentionClasses;
  final List<PrincipalRisk> risks;
  final List<PrincipalRisk> ownerCallList;
  final List<PrincipalAnomaly> anomalies;
  final int staleMetrics;
  final int openRisks;
  final int openAnomalies;
  final String generatedAt;
  final int auditCount;

  factory PrincipalOverview.fromJson(Map<String, Object?> json) => PrincipalOverview(
        metrics: [for (final item in _mapList(json['metrics'])) PrincipalMetric.fromJson(item)],
        healthScore: _intOf(json['healthScore']),
        healthBasis: _stringList(json['healthBasis']),
        attentionClasses: [for (final item in _mapList(json['attentionClasses'])) PrincipalAttentionClass.fromJson(item)],
        risks: [for (final item in _mapList(json['risks'])) PrincipalRisk.fromJson(item)],
        ownerCallList: [for (final item in _mapList(json['ownerCallList'])) PrincipalRisk.fromJson(item)],
        anomalies: [for (final item in _mapList(json['anomalies'])) PrincipalAnomaly.fromJson(item)],
        staleMetrics: _intOf(json['staleMetrics']),
        openRisks: _intOf(json['openRisks']),
        openAnomalies: _intOf(json['openAnomalies']),
        generatedAt: '${json['generatedAt'] ?? ''}',
        auditCount: _intOf(json['auditCount']),
      );
}
