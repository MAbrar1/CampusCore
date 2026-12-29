List<Map<String, Object?>> _copilotMapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

List<String> _copilotStringList(Object? value) => <String>[
      if (value is List)
        for (final item in value)
          if (item != null) '$item',
    ];

int _copilotInt(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// Answer card for one copilot question: approved metric, evidence and rows.
class CopilotAnswer {
  const CopilotAnswer({
    this.metric = '',
    this.filters = const <String, String>{},
    this.limit = 0,
    this.sources = const <String>[],
    this.columns = const <String>[],
    this.rows = const <List<Object?>>[],
    this.rowCount = 0,
    this.confidence = 0,
    this.why = const <String>[],
    this.fallback = 'local',
  });

  final String metric;
  final Map<String, String> filters;
  final int limit;
  final List<String> sources;
  final List<String> columns;
  final List<List<Object?>> rows;
  final int rowCount;
  final int confidence;
  final List<String> why;
  final String fallback;

  factory CopilotAnswer.fromJson(Map<String, Object?> json) {
    final filters = <String, String>{};
    final rawFilters = json['filters'];
    if (rawFilters is Map) {
      for (final entry in rawFilters.entries) {
        filters['${entry.key}'] = '${entry.value ?? ''}';
      }
    }
    final rows = <List<Object?>>[];
    final rawRows = json['rows'];
    if (rawRows is List) {
      for (final row in rawRows) {
        if (row is List) rows.add(List<Object?>.from(row));
      }
    }
    return CopilotAnswer(
      metric: '${json['metric'] ?? ''}',
      filters: filters,
      limit: _copilotInt(json['limit']),
      sources: _copilotStringList(json['sources']),
      columns: _copilotStringList(json['columns']),
      rows: rows,
      rowCount: _copilotInt(json['rowCount']),
      confidence: _copilotInt(json['confidence']),
      why: _copilotStringList(json['why']),
      fallback: '${json['fallback'] ?? 'local'}',
    );
  }
}

/// One message in a copilot thread: scrubbed question text or an answer card.
class CopilotMessage {
  const CopilotMessage({this.id = '', this.role = '', this.text = '', this.answer, this.at = ''});

  final String id;
  final String role;
  final String text;
  final CopilotAnswer? answer;
  final String at;

  factory CopilotMessage.fromJson(Map<String, Object?> json) {
    final rawBody = json['body'];
    final body = rawBody is Map ? Map<String, Object?>.from(rawBody) : const <String, Object?>{};
    CopilotAnswer? answer;
    final rawAnswer = body['answer'];
    if (rawAnswer is Map) answer = CopilotAnswer.fromJson(Map<String, Object?>.from(rawAnswer));
    return CopilotMessage(
      id: '${json['id'] ?? ''}',
      role: '${json['role'] ?? ''}',
      text: '${body['text'] ?? ''}',
      answer: answer,
      at: '${json['at'] ?? ''}',
    );
  }
}

/// One saved chat thread. List reads omit messages.
class CopilotThread {
  const CopilotThread({
    this.id = '',
    this.title = '',
    this.createdBy = '',
    this.createdAt = '',
    this.updatedAt = '',
    this.messages = const <CopilotMessage>[],
  });

  final String id;
  final String title;
  final String createdBy;
  final String createdAt;
  final String updatedAt;
  final List<CopilotMessage> messages;

  factory CopilotThread.fromJson(Map<String, Object?> json) => CopilotThread(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
        updatedAt: '${json['updatedAt'] ?? ''}',
        messages: [for (final item in _copilotMapList(json['messages'])) CopilotMessage.fromJson(item)],
      );
}

/// The server reply to one question: the thread and the new answer card.
class CopilotAskResult {
  const CopilotAskResult({this.thread = const CopilotThread(), this.answer = const CopilotAnswer()});

  final CopilotThread thread;
  final CopilotAnswer answer;

  factory CopilotAskResult.fromJson(Map<String, Object?> json) {
    final rawThread = json['thread'];
    final rawAnswer = json['answer'];
    return CopilotAskResult(
      thread: rawThread is Map ? CopilotThread.fromJson(Map<String, Object?>.from(rawThread)) : const CopilotThread(),
      answer: rawAnswer is Map ? CopilotAnswer.fromJson(Map<String, Object?>.from(rawAnswer)) : const CopilotAnswer(),
    );
  }
}
