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

/// One role-scoped copilot skill: the prompt shortcut, allowed metrics and
/// optionally an action kind it may prepare for human approval.
class CopilotSkill {
  const CopilotSkill({
    this.key = '',
    this.name = '',
    this.description = '',
    this.prompt = '',
    this.roles = const <String>[],
    this.metrics = const <String>[],
    this.actions = const <String>[],
    this.enabled = true,
    this.builtIn = false,
    this.version = 1,
    this.confidenceThreshold = 0,
  });

  final String key;
  final String name;
  final String description;
  final String prompt;
  final List<String> roles;
  final List<String> metrics;
  final List<String> actions;
  final bool enabled;
  final bool builtIn;
  final int version;
  final int confidenceThreshold;

  factory CopilotSkill.fromJson(Map<String, Object?> json) => CopilotSkill(
        key: '${json['key'] ?? ''}',
        name: '${json['name'] ?? ''}',
        description: '${json['description'] ?? ''}',
        prompt: '${json['prompt'] ?? ''}',
        roles: _stringList(json['roles']),
        metrics: _stringList(json['metrics']),
        actions: _stringList(json['actions']),
        enabled: json['enabled'] == true,
        builtIn: json['builtIn'] == true,
        version: _intOf(json['version']),
        confidenceThreshold: _intOf(json['confidenceThreshold']),
      );
}

/// One saved conversation owned by the signed-in user.
class CopilotThread {
  const CopilotThread({
    this.id = '',
    this.title = '',
    this.language = 'en',
    this.messageCount = 0,
    this.createdAt = '',
    this.updatedAt = '',
  });

  final String id;
  final String title;
  final String language;
  final int messageCount;
  final String createdAt;
  final String updatedAt;

  factory CopilotThread.fromJson(Map<String, Object?> json) => CopilotThread(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        language: '${json['language'] ?? 'en'}',
        messageCount: _intOf(json['messageCount']),
        createdAt: '${json['createdAt'] ?? ''}',
        updatedAt: '${json['updatedAt'] ?? ''}',
      );
}

/// One citation on an answer card.
class CopilotSource {
  const CopilotSource({this.kind = '', this.ref = ''});

  final String kind;
  final String ref;

  factory CopilotSource.fromJson(Map<String, Object?> json) => CopilotSource(
        kind: '${json['kind'] ?? ''}',
        ref: '${json['ref'] ?? ''}',
      );
}

/// Structured rows returned by the semantic layer.
class CopilotTable {
  const CopilotTable({
    this.columns = const <String>[],
    this.rows = const <List<String>>[],
    this.truncated = false,
  });

  final List<String> columns;
  final List<List<String>> rows;
  final bool truncated;

  factory CopilotTable.fromJson(Map<String, Object?> json) => CopilotTable(
        columns: _stringList(json['columns']),
        rows: <List<String>>[
          if (json['rows'] is List)
            for (final row in json['rows'] as List)
              if (row is List)
                <String>[
                  for (final cell in row) if (cell != null) '$cell',
                ],
        ],
        truncated: json['truncated'] == true,
      );
}

/// One affected record on a plan card.
class CopilotActionTarget {
  const CopilotActionTarget({this.studentId = '', this.name = '', this.dueMinor = 0});

  final String studentId;
  final String name;
  final int dueMinor;

  factory CopilotActionTarget.fromJson(Map<String, Object?> json) => CopilotActionTarget(
        studentId: '${json['studentId'] ?? ''}',
        name: '${json['name'] ?? ''}',
        dueMinor: _intOf(json['dueMinor']),
      );
}

/// A prepared action. Nothing is sent or queued until the asker approves it.
class CopilotActionPlan {
  const CopilotActionPlan({
    required this.id,
    this.threadId = '',
    this.kind = '',
    this.title = '',
    this.summary = '',
    this.targets = const <CopilotActionTarget>[],
    this.targetCount = 0,
    this.status = 'prepared',
    this.approvedBy = '',
    this.decidedAt = '',
    this.undoneAt = '',
    this.createdAt = '',
  });

  final String id;
  final String threadId;
  final String kind;
  final String title;
  final String summary;
  final List<CopilotActionTarget> targets;
  final int targetCount;
  final String status;
  final String approvedBy;
  final String decidedAt;
  final String undoneAt;
  final String createdAt;

  factory CopilotActionPlan.fromJson(Map<String, Object?> json) => CopilotActionPlan(
        id: '${json['id'] ?? ''}',
        threadId: '${json['threadId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        title: '${json['title'] ?? ''}',
        summary: '${json['summary'] ?? ''}',
        targets: [for (final item in _mapList(json['targets'])) CopilotActionTarget.fromJson(item)],
        targetCount: _intOf(json['targetCount']),
        status: '${json['status'] ?? 'prepared'}',
        approvedBy: '${json['approvedBy'] ?? ''}',
        decidedAt: '${json['decidedAt'] ?? ''}',
        undoneAt: '${json['undoneAt'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

/// The assistant answer with its "why" evidence and optional plan card.
class CopilotAnswer {
  const CopilotAnswer({
    this.id = '',
    this.threadId = '',
    this.role = 'assistant',
    this.language = 'en',
    this.text = '',
    this.metric = '',
    this.queryPlan = '',
    this.table,
    this.sources = const <CopilotSource>[],
    this.confidence = 0,
    this.fallback = 'plain',
    this.refused = false,
    this.refusalReason = '',
    this.abstained = false,
    this.rowCount = 0,
    this.actionPlan,
  });

  final String id;
  final String threadId;
  final String role;
  final String language;
  final String text;
  final String metric;
  final String queryPlan;
  final CopilotTable? table;
  final List<CopilotSource> sources;
  final int confidence;
  final String fallback;
  final bool refused;
  final String refusalReason;
  final bool abstained;
  final int rowCount;
  final CopilotActionPlan? actionPlan;

  factory CopilotAnswer.fromJson(Map<String, Object?> json) => CopilotAnswer(
        id: '${json['id'] ?? ''}',
        threadId: '${json['threadId'] ?? ''}',
        role: '${json['role'] ?? 'assistant'}',
        language: '${json['language'] ?? 'en'}',
        text: '${json['text'] ?? ''}',
        metric: '${json['metric'] ?? ''}',
        queryPlan: '${json['queryPlan'] ?? ''}',
        table: json['table'] is Map ? CopilotTable.fromJson(Map<String, Object?>.from(json['table'] as Map)) : null,
        sources: [for (final item in _mapList(json['sources'])) CopilotSource.fromJson(item)],
        confidence: _intOf(json['confidence']),
        fallback: '${json['fallback'] ?? 'plain'}',
        refused: json['refused'] == true,
        refusalReason: '${json['refusalReason'] ?? ''}',
        abstained: json['abstained'] == true,
        rowCount: _intOf(json['rowCount']),
        actionPlan: json['actionPlan'] is Map
            ? CopilotActionPlan.fromJson(Map<String, Object?>.from(json['actionPlan'] as Map))
            : null,
      );
}

/// One chat message in a thread.
class CopilotMessage {
  const CopilotMessage({
    this.id = '',
    this.threadId = '',
    this.role = 'user',
    this.language = 'en',
    this.text = '',
    this.answer,
    this.createdAt = '',
  });

  final String id;
  final String threadId;
  final String role;
  final String language;
  final String text;
  final CopilotAnswer? answer;
  final String createdAt;

  bool get isAssistant => role == 'assistant';

  factory CopilotMessage.fromJson(Map<String, Object?> json) => CopilotMessage(
        id: '${json['id'] ?? ''}',
        threadId: '${json['threadId'] ?? ''}',
        role: '${json['role'] ?? 'user'}',
        language: '${json['language'] ?? 'en'}',
        text: '${json['text'] ?? ''}',
        answer: json['answer'] is Map ? CopilotAnswer.fromJson(Map<String, Object?>.from(json['answer'] as Map)) : null,
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class CopilotThreadView {
  const CopilotThreadView({this.thread = const CopilotThread(), this.messages = const <CopilotMessage>[]});

  final CopilotThread thread;
  final List<CopilotMessage> messages;

  factory CopilotThreadView.fromJson(Map<String, Object?> json) => CopilotThreadView(
        thread: json['thread'] is Map ? CopilotThread.fromJson(Map<String, Object?>.from(json['thread'] as Map)) : const CopilotThread(),
        messages: [for (final item in _mapList(json['messages'])) CopilotMessage.fromJson(item)],
      );
}

class CopilotAskResult {
  const CopilotAskResult({
    this.threadId = '',
    this.userMessage = const CopilotMessage(),
    this.answer = const CopilotAnswer(),
  });

  final String threadId;
  final CopilotMessage userMessage;
  final CopilotAnswer answer;

  factory CopilotAskResult.fromJson(Map<String, Object?> json) => CopilotAskResult(
        threadId: '${json['threadId'] ?? ''}',
        userMessage: json['userMessage'] is Map
            ? CopilotMessage.fromJson(Map<String, Object?>.from(json['userMessage'] as Map))
            : const CopilotMessage(),
        answer: json['answer'] is Map
            ? CopilotAnswer.fromJson(Map<String, Object?>.from(json['answer'] as Map))
            : const CopilotAnswer(),
      );
}

/// Copilot overview: fallback badge level, kill switch, allowed skills and
/// saved threads.
class CopilotOverview {
  const CopilotOverview({
    this.fallback = 'plain',
    this.fallbackMessage = '',
    this.killSwitch = false,
    this.budgetExceeded = false,
    this.defaultThreshold = 60,
    this.skills = const <CopilotSkill>[],
    this.manageSkills = const <CopilotSkill>[],
    this.threads = const <CopilotThread>[],
    this.metrics = const <String>[],
    this.actionKinds = const <String>[],
    this.generatedAt = '',
  });

  final String fallback;
  final String fallbackMessage;
  final bool killSwitch;
  final bool budgetExceeded;
  final int defaultThreshold;
  final List<CopilotSkill> skills;
  final List<CopilotSkill> manageSkills;
  final List<CopilotThread> threads;
  final List<String> metrics;
  final List<String> actionKinds;
  final String generatedAt;

  factory CopilotOverview.fromJson(Map<String, Object?> json) => CopilotOverview(
        fallback: '${json['fallback'] ?? 'plain'}',
        fallbackMessage: '${json['fallbackMessage'] ?? ''}',
        killSwitch: json['killSwitch'] == true,
        budgetExceeded: json['budgetExceeded'] == true,
        defaultThreshold: _intOf(json['defaultThreshold']),
        skills: [for (final item in _mapList(json['skills'])) CopilotSkill.fromJson(item)],
        manageSkills: [for (final item in _mapList(json['manageSkills'])) CopilotSkill.fromJson(item)],
        threads: [for (final item in _mapList(json['threads'])) CopilotThread.fromJson(item)],
        metrics: _stringList(json['metrics']),
        actionKinds: _stringList(json['actionKinds']),
        generatedAt: '${json['generatedAt'] ?? ''}',
      );
}
