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

int _intOf(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

String _str(Object? value) => value == null ? '' : '$value';

/// One citation shown on a governed copilot answer card.
class CopilotSource {
  const CopilotSource({this.kind = '', this.ref = ''});

  final String kind;
  final String ref;

  factory CopilotSource.fromJson(Map<String, Object?> json) =>
      CopilotSource(kind: _str(json['kind']), ref: _str(json['ref']));
}

/// Structured result rows returned with an answer. The server already applied
/// the caller's scope and the metric row cap.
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
          if (row is List) <String>[for (final cell in row) _str(cell)],
    ],
    truncated: json['truncated'] == true,
  );
}

/// One affected record on an action plan card.
class CopilotActionTarget {
  const CopilotActionTarget({
    this.studentId = '',
    this.name = '',
    this.dueMinor = 0,
  });

  final String studentId;
  final String name;
  final int dueMinor;

  factory CopilotActionTarget.fromJson(Map<String, Object?> json) =>
      CopilotActionTarget(
        studentId: _str(json['studentId']),
        name: _str(json['name']),
        dueMinor: _intOf(json['dueMinor']),
      );
}

/// A prepared action plan. Nothing is queued until the asker approves it.
class CopilotActionPlan {
  const CopilotActionPlan({
    this.id = '',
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

  /// prepared, executed, rejected or undone.
  final String status;
  final String approvedBy;
  final String decidedAt;
  final String undoneAt;
  final String createdAt;

  factory CopilotActionPlan.fromJson(Map<String, Object?> json) =>
      CopilotActionPlan(
        id: _str(json['id']),
        threadId: _str(json['threadId']),
        kind: _str(json['kind']),
        title: _str(json['title']),
        summary: _str(json['summary']),
        targets: [
          for (final item in _mapList(json['targets']))
            CopilotActionTarget.fromJson(item),
        ],
        targetCount: _intOf(json['targetCount']),
        status: _str(json['status']).isEmpty
            ? 'prepared'
            : _str(json['status']),
        approvedBy: _str(json['approvedBy']),
        decidedAt: _str(json['decidedAt']),
        undoneAt: _str(json['undoneAt']),
        createdAt: _str(json['createdAt']),
      );
}

/// The server answer card of the governed copilot.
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
    this.fallback = 'search',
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

  CopilotAnswer copyWithActionPlan(CopilotActionPlan? plan) => CopilotAnswer(
    id: id,
    threadId: threadId,
    role: role,
    language: language,
    text: text,
    metric: metric,
    queryPlan: queryPlan,
    table: table,
    sources: sources,
    confidence: confidence,
    fallback: fallback,
    refused: refused,
    refusalReason: refusalReason,
    abstained: abstained,
    rowCount: rowCount,
    actionPlan: plan,
  );

  factory CopilotAnswer.fromJson(Map<String, Object?> json) {
    final rawTable = json['table'];
    final rawPlan = json['actionPlan'];
    return CopilotAnswer(
      id: _str(json['id']),
      threadId: _str(json['threadId']),
      role: _str(json['role']).isEmpty ? 'assistant' : _str(json['role']),
      language: _str(json['language']).isEmpty ? 'en' : _str(json['language']),
      text: _str(json['text']),
      metric: _str(json['metric']),
      queryPlan: _str(json['queryPlan']),
      table: rawTable is Map
          ? CopilotTable.fromJson(Map<String, Object?>.from(rawTable))
          : null,
      sources: [
        for (final item in _mapList(json['sources']))
          CopilotSource.fromJson(item),
      ],
      confidence: _intOf(json['confidence']),
      fallback: _str(json['fallback']).isEmpty
          ? 'search'
          : _str(json['fallback']),
      refused: json['refused'] == true,
      refusalReason: _str(json['refusalReason']),
      abstained: json['abstained'] == true,
      rowCount: _intOf(json['rowCount']),
      actionPlan: rawPlan is Map
          ? CopilotActionPlan.fromJson(Map<String, Object?>.from(rawPlan))
          : null,
    );
  }
}

/// One saved chat message: scrubbed question text or an answer card.
class CopilotMessage {
  const CopilotMessage({
    this.id = '',
    this.threadId = '',
    this.role = '',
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

  factory CopilotMessage.fromJson(Map<String, Object?> json) {
    final rawAnswer = json['answer'];
    return CopilotMessage(
      id: _str(json['id']),
      threadId: _str(json['threadId']),
      role: _str(json['role']),
      language: _str(json['language']).isEmpty ? 'en' : _str(json['language']),
      text: _str(json['text']),
      answer: rawAnswer is Map
          ? CopilotAnswer.fromJson(Map<String, Object?>.from(rawAnswer))
          : null,
      createdAt: _str(json['createdAt']),
    );
  }
}

/// One saved conversation owned by the signed-in actor.
class CopilotThread {
  const CopilotThread({
    this.id = '',
    this.title = '',
    this.language = 'en',
    this.createdAt = '',
    this.updatedAt = '',
    this.messageCount = 0,
  });

  final String id;
  final String title;
  final String language;
  final String createdAt;
  final String updatedAt;
  final int messageCount;

  factory CopilotThread.fromJson(Map<String, Object?> json) => CopilotThread(
    id: _str(json['id']),
    title: _str(json['title']),
    language: _str(json['language']).isEmpty ? 'en' : _str(json['language']),
    createdAt: _str(json['createdAt']),
    updatedAt: _str(json['updatedAt']),
    messageCount: _intOf(json['messageCount']),
  );
}

/// One thread with its append-only messages.
class CopilotThreadView {
  const CopilotThreadView({
    this.thread = const CopilotThread(),
    this.messages = const <CopilotMessage>[],
  });

  final CopilotThread thread;
  final List<CopilotMessage> messages;

  factory CopilotThreadView.fromJson(Map<String, Object?> json) {
    final rawThread = json['thread'];
    return CopilotThreadView(
      thread: rawThread is Map
          ? CopilotThread.fromJson(Map<String, Object?>.from(rawThread))
          : const CopilotThread(),
      messages: [
        for (final item in _mapList(json['messages']))
          CopilotMessage.fromJson(item),
      ],
    );
  }
}

/// One role skill: the data it may read and the one action it may prepare.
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

  CopilotSkill copyWith({bool? enabled}) => CopilotSkill(
    key: key,
    name: name,
    description: description,
    prompt: prompt,
    roles: roles,
    metrics: metrics,
    actions: actions,
    enabled: enabled ?? this.enabled,
    builtIn: builtIn,
    version: version,
    confidenceThreshold: confidenceThreshold,
  );

  factory CopilotSkill.fromJson(Map<String, Object?> json) => CopilotSkill(
    key: _str(json['key']),
    name: _str(json['name']),
    description: _str(json['description']),
    prompt: _str(json['prompt']),
    roles: _stringList(json['roles']),
    metrics: _stringList(json['metrics']),
    actions: _stringList(json['actions']),
    enabled: json['enabled'] == true,
    builtIn: json['builtIn'] == true,
    version: _intOf(json['version']),
    confidenceThreshold: _intOf(json['confidenceThreshold']),
  );
}

/// Copilot screen read model: fallback level, governance state, skills and
/// saved threads for the caller.
class CopilotOverview {
  const CopilotOverview({
    this.fallback = 'search',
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

  factory CopilotOverview.fromJson(Map<String, Object?> json) =>
      CopilotOverview(
        fallback: _str(json['fallback']).isEmpty
            ? 'search'
            : _str(json['fallback']),
        fallbackMessage: _str(json['fallbackMessage']),
        killSwitch: json['killSwitch'] == true,
        budgetExceeded: json['budgetExceeded'] == true,
        defaultThreshold: _intOf(json['defaultThreshold']),
        skills: [
          for (final item in _mapList(json['skills']))
            CopilotSkill.fromJson(item),
        ],
        manageSkills: [
          for (final item in _mapList(json['manageSkills']))
            CopilotSkill.fromJson(item),
        ],
        threads: [
          for (final item in _mapList(json['threads']))
            CopilotThread.fromJson(item),
        ],
        metrics: _stringList(json['metrics']),
        actionKinds: _stringList(json['actionKinds']),
        generatedAt: _str(json['generatedAt']),
      );
}

/// The server reply to one governed question: thread id, user message and
/// answer card with an optional prepared action plan.
class CopilotAskResult {
  const CopilotAskResult({
    this.threadId = '',
    this.userMessage = const CopilotMessage(),
    this.answer = const CopilotAnswer(),
  });

  final String threadId;
  final CopilotMessage userMessage;
  final CopilotAnswer answer;

  factory CopilotAskResult.fromJson(Map<String, Object?> json) {
    final rawUser = json['userMessage'];
    final rawAnswer = json['answer'];
    return CopilotAskResult(
      threadId: _str(json['threadId']),
      userMessage: rawUser is Map
          ? CopilotMessage.fromJson(Map<String, Object?>.from(rawUser))
          : const CopilotMessage(),
      answer: rawAnswer is Map
          ? CopilotAnswer.fromJson(Map<String, Object?>.from(rawAnswer))
          : const CopilotAnswer(),
    );
  }
}
