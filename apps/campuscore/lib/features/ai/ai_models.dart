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

/// AI status with the fallback level shown when AI is switched off or offline.
class AiStatus {
  const AiStatus({this.enabled = false, this.killSwitch = false, this.fallback = 'none', this.message = ''});

  final bool enabled;
  final bool killSwitch;
  final String fallback;
  final String message;

  factory AiStatus.fromJson(Map<String, Object?> json) => AiStatus(
        enabled: json['enabled'] == true,
        killSwitch: json['killSwitch'] == true,
        fallback: '${json['fallback'] ?? 'none'}',
        message: '${json['message'] ?? ''}',
      );
}

/// Branch AI governance settings: kill switch, budget caps and redaction rules.
class AiSettings {
  const AiSettings({
    this.killSwitch = false,
    this.monthlyCapMinor = 0,
    this.userMonthlyCapMinor = 0,
    this.redactionRules = const <String>[],
  });

  final bool killSwitch;
  final int monthlyCapMinor;
  final int userMonthlyCapMinor;
  final List<String> redactionRules;

  factory AiSettings.fromJson(Map<String, Object?> json) => AiSettings(
        killSwitch: json['killSwitch'] == true,
        monthlyCapMinor: _intOf(json['monthlyCapMinor']),
        userMonthlyCapMinor: _intOf(json['userMonthlyCapMinor']),
        redactionRules: _stringList(json['redactionRules']),
      );
}

class AiProvider {
  const AiProvider({
    this.id = '',
    this.name = '',
    this.mode = 'local',
    this.adapter = 'local-rules',
    this.model = '',
    this.inputMinorPer1k = 0,
    this.outputMinorPer1k = 0,
    this.enabled = true,
  });

  final String id;
  final String name;
  final String mode;
  final String adapter;
  final String model;
  final int inputMinorPer1k;
  final int outputMinorPer1k;
  final bool enabled;

  factory AiProvider.fromJson(Map<String, Object?> json) => AiProvider(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        mode: '${json['mode'] ?? 'local'}',
        adapter: '${json['adapter'] ?? 'local-rules'}',
        model: '${json['model'] ?? ''}',
        inputMinorPer1k: _intOf(json['inputMinorPer1k']),
        outputMinorPer1k: _intOf(json['outputMinorPer1k']),
        enabled: json['enabled'] == true,
      );
}

/// One skill policy: allowed roles, data scopes, provider and monthly budget.
class AiSkill {
  const AiSkill({
    this.key = '',
    this.name = '',
    this.roles = const <String>[],
    this.dataScopes = const <String>[],
    this.providerId = '',
    this.monthlyBudgetMinor = 0,
    this.enabled = true,
    this.private = false,
  });

  final String key;
  final String name;
  final List<String> roles;
  final List<String> dataScopes;
  final String providerId;
  final int monthlyBudgetMinor;
  final bool enabled;
  final bool private;

  factory AiSkill.fromJson(Map<String, Object?> json) => AiSkill(
        key: '${json['key'] ?? ''}',
        name: '${json['name'] ?? ''}',
        roles: _stringList(json['roles']),
        dataScopes: _stringList(json['dataScopes']),
        providerId: '${json['providerId'] ?? ''}',
        monthlyBudgetMinor: _intOf(json['monthlyBudgetMinor']),
        enabled: json['enabled'] == true,
        private: json['private'] == true,
      );
}

class AiSource {
  const AiSource({this.kind = '', this.ref = ''});

  final String kind;
  final String ref;

  factory AiSource.fromJson(Map<String, Object?> json) => AiSource(
        kind: '${json['kind'] ?? ''}',
        ref: '${json['ref'] ?? ''}',
      );
}

Map<String, int> _countMap(Object? value) => <String, int>{
      if (value is Map)
        for (final entry in value.entries) '${entry.key}': _intOf(entry.value),
    };

/// One AI draft in the review queue with its "why this" evidence. It never
/// leaves the school until a person approves it.
class AiDraft {
  const AiDraft({
    required this.id,
    this.skill = '',
    this.requestedBy = '',
    this.providerId = '',
    this.model = '',
    this.mode = '',
    this.prompt = '',
    this.output = '',
    this.sources = const <AiSource>[],
    this.confidence = 0,
    this.plan = const <String>[],
    this.redactionCounts = const <String, int>{},
    this.documentsRead = 0,
    this.injectionDetected = false,
    this.trainingUsed = false,
    this.status = 'pending',
    this.createdAt = '',
    this.reviewedBy = '',
    this.reviewedAt = '',
    this.reviewNote = '',
    this.edited = false,
    this.editedOutput = '',
  });

  final String id;
  final String skill;
  final String requestedBy;
  final String providerId;
  final String model;
  final String mode;
  final String prompt;
  final String output;
  final List<AiSource> sources;
  final int confidence;
  final List<String> plan;
  final Map<String, int> redactionCounts;
  final int documentsRead;
  final bool injectionDetected;
  final bool trainingUsed;
  final String status;
  final String createdAt;
  final String reviewedBy;
  final String reviewedAt;
  final String reviewNote;
  final bool edited;
  final String editedOutput;

  factory AiDraft.fromJson(Map<String, Object?> json) => AiDraft(
        id: '${json['id'] ?? ''}',
        skill: '${json['skill'] ?? ''}',
        requestedBy: '${json['requestedBy'] ?? ''}',
        providerId: '${json['providerId'] ?? ''}',
        model: '${json['model'] ?? ''}',
        mode: '${json['mode'] ?? ''}',
        prompt: '${json['prompt'] ?? ''}',
        output: '${json['output'] ?? ''}',
        sources: [for (final item in _mapList(json['sources'])) AiSource.fromJson(item)],
        confidence: _intOf(json['confidence']),
        plan: _stringList(json['plan']),
        redactionCounts: _countMap(json['redactionCounts']),
        documentsRead: _intOf(json['documentsRead']),
        injectionDetected: json['injectionDetected'] == true,
        trainingUsed: json['trainingUsed'] == true,
        status: '${json['status'] ?? 'pending'}',
        createdAt: '${json['createdAt'] ?? ''}',
        reviewedBy: '${json['reviewedBy'] ?? ''}',
        reviewedAt: '${json['reviewedAt'] ?? ''}',
        reviewNote: '${json['reviewNote'] ?? ''}',
        edited: json['edited'] == true,
        editedOutput: '${json['editedOutput'] ?? ''}',
      );
}

class AiUsageEntry {
  const AiUsageEntry({
    this.id = '',
    this.draftId = '',
    this.skill = '',
    this.actorId = '',
    this.providerId = '',
    this.month = '',
    this.at = '',
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.costMinor = 0,
  });

  final String id;
  final String draftId;
  final String skill;
  final String actorId;
  final String providerId;
  final String month;
  final String at;
  final int inputTokens;
  final int outputTokens;
  final int costMinor;

  factory AiUsageEntry.fromJson(Map<String, Object?> json) => AiUsageEntry(
        id: '${json['id'] ?? ''}',
        draftId: '${json['draftId'] ?? ''}',
        skill: '${json['skill'] ?? ''}',
        actorId: '${json['actorId'] ?? ''}',
        providerId: '${json['providerId'] ?? ''}',
        month: '${json['month'] ?? ''}',
        at: '${json['at'] ?? ''}',
        inputTokens: _intOf(json['inputTokens']),
        outputTokens: _intOf(json['outputTokens']),
        costMinor: _intOf(json['costMinor']),
      );
}

/// Usage ledger summary. Private finance usage is counted as a number only.
class AiUsageSummary {
  const AiUsageSummary({
    this.calls = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.costMinor = 0,
    this.privateCalls = 0,
    this.privateCostMinor = 0,
    this.entries = const <AiUsageEntry>[],
  });

  final int calls;
  final int inputTokens;
  final int outputTokens;
  final int costMinor;
  final int privateCalls;
  final int privateCostMinor;
  final List<AiUsageEntry> entries;

  factory AiUsageSummary.fromJson(Map<String, Object?> json) => AiUsageSummary(
        calls: _intOf(json['calls']),
        inputTokens: _intOf(json['inputTokens']),
        outputTokens: _intOf(json['outputTokens']),
        costMinor: _intOf(json['costMinor']),
        privateCalls: _intOf(json['privateCalls']),
        privateCostMinor: _intOf(json['privateCostMinor']),
        entries: [for (final item in _mapList(json['entries'])) AiUsageEntry.fromJson(item)],
      );
}

class AiBudgetMeter {
  const AiBudgetMeter({
    this.month = '',
    this.spentMinor = 0,
    this.monthlyCapMinor = 0,
    this.userMonthlyCapMinor = 0,
    this.remainingMinor = 0,
    this.exceeded = false,
  });

  final String month;
  final int spentMinor;
  final int monthlyCapMinor;
  final int userMonthlyCapMinor;
  final int remainingMinor;
  final bool exceeded;

  factory AiBudgetMeter.fromJson(Map<String, Object?> json) => AiBudgetMeter(
        month: '${json['month'] ?? ''}',
        spentMinor: _intOf(json['spentMinor']),
        monthlyCapMinor: _intOf(json['monthlyCapMinor']),
        userMonthlyCapMinor: _intOf(json['userMonthlyCapMinor']),
        remainingMinor: _intOf(json['remainingMinor']),
        exceeded: json['exceeded'] == true,
      );
}

class AiQueueStats {
  const AiQueueStats({this.pending = 0, this.approved = 0, this.rejected = 0, this.edited = 0, this.approvalRateX100 = 0});

  final int pending;
  final int approved;
  final int rejected;
  final int edited;
  final int approvalRateX100;

  factory AiQueueStats.fromJson(Map<String, Object?> json) => AiQueueStats(
        pending: _intOf(json['pending']),
        approved: _intOf(json['approved']),
        rejected: _intOf(json['rejected']),
        edited: _intOf(json['edited']),
        approvalRateX100: _intOf(json['approvalRateX100']),
      );
}

class AiSkillStat {
  const AiSkillStat({
    this.skill = '',
    this.drafts = 0,
    this.approved = 0,
    this.rejected = 0,
    this.edited = 0,
    this.approvalRateX100 = 0,
  });

  final String skill;
  final int drafts;
  final int approved;
  final int rejected;
  final int edited;
  final int approvalRateX100;

  factory AiSkillStat.fromJson(Map<String, Object?> json) => AiSkillStat(
        skill: '${json['skill'] ?? ''}',
        drafts: _intOf(json['drafts']),
        approved: _intOf(json['approved']),
        rejected: _intOf(json['rejected']),
        edited: _intOf(json['edited']),
        approvalRateX100: _intOf(json['approvalRateX100']),
      );
}

class AiOverview {
  const AiOverview({
    this.status = const AiStatus(),
    this.settings = const AiSettings(),
    this.providers = const <AiProvider>[],
    this.skills = const <AiSkill>[],
    this.drafts = const <AiDraft>[],
    this.queue = const AiQueueStats(),
    this.skillStats = const <AiSkillStat>[],
    this.usage = const AiUsageSummary(),
    this.budget = const AiBudgetMeter(),
    this.generatedAt = '',
    this.auditCount = 0,
  });

  final AiStatus status;
  final AiSettings settings;
  final List<AiProvider> providers;
  final List<AiSkill> skills;
  final List<AiDraft> drafts;
  final AiQueueStats queue;
  final List<AiSkillStat> skillStats;
  final AiUsageSummary usage;
  final AiBudgetMeter budget;
  final String generatedAt;
  final int auditCount;

  factory AiOverview.fromJson(Map<String, Object?> json) => AiOverview(
        status: json['status'] is Map ? AiStatus.fromJson(Map<String, Object?>.from(json['status'] as Map)) : const AiStatus(),
        settings: json['settings'] is Map ? AiSettings.fromJson(Map<String, Object?>.from(json['settings'] as Map)) : const AiSettings(),
        providers: [for (final item in _mapList(json['providers'])) AiProvider.fromJson(item)],
        skills: [for (final item in _mapList(json['skills'])) AiSkill.fromJson(item)],
        drafts: [for (final item in _mapList(json['drafts'])) AiDraft.fromJson(item)],
        queue: json['queue'] is Map ? AiQueueStats.fromJson(Map<String, Object?>.from(json['queue'] as Map)) : const AiQueueStats(),
        skillStats: [for (final item in _mapList(json['skillStats'])) AiSkillStat.fromJson(item)],
        usage: json['usage'] is Map ? AiUsageSummary.fromJson(Map<String, Object?>.from(json['usage'] as Map)) : const AiUsageSummary(),
        budget: json['budget'] is Map ? AiBudgetMeter.fromJson(Map<String, Object?>.from(json['budget'] as Map)) : const AiBudgetMeter(),
        generatedAt: '${json['generatedAt'] ?? ''}',
        auditCount: _intOf(json['auditCount']),
      );
}
