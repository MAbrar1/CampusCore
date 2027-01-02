import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'prioritized_sync.dart';

/// One page from `GET /v1/desktop-workspace/first-sync`.
class FirstSyncServerPage {
  const FirstSyncServerPage({
    required this.priority,
    required this.changes,
    required this.nextCursor,
    required this.hasMore,
    required this.completed,
    this.nextPriority,
  });

  factory FirstSyncServerPage.fromJson(Map<String, Object?> json) {
    final priorityName = '${json['priority'] ?? ''}'.trim().toLowerCase();
    final priority = _parsePriority(priorityName);
    if (priority == null) {
      throw const FirstSyncPullException(
        'bad_page',
        'the first-sync page has no valid priority',
      );
    }
    final rawChanges = json['changes'];
    if (rawChanges is! List) {
      throw const FirstSyncPullException(
        'bad_page',
        'the first-sync page has no changes list',
      );
    }
    final changes = <PullChange>[];
    for (final row in rawChanges) {
      if (row is! Map) {
        throw const FirstSyncPullException(
          'bad_page',
          'a first-sync change is not an object',
        );
      }
      try {
        changes.add(PullChange.fromJson(Map<String, Object?>.from(row)));
      } catch (error) {
        throw FirstSyncPullException('bad_page', '$error');
      }
    }
    final rawCursor = json['nextCursor'];
    if (rawCursor is! num || rawCursor < 0) {
      throw const FirstSyncPullException(
        'bad_page',
        'the first-sync nextCursor must be a non-negative integer',
      );
    }
    final nextName = '${json['nextPriority'] ?? ''}'.trim().toLowerCase();
    final nextPriority = nextName.isEmpty ? null : _parsePriority(nextName);
    if (nextName.isNotEmpty && nextPriority == null) {
      throw const FirstSyncPullException(
        'bad_page',
        'the first-sync nextPriority is not valid',
      );
    }
    return FirstSyncServerPage(
      priority: priority,
      changes: List<PullChange>.unmodifiable(changes),
      nextCursor: rawCursor.toInt(),
      hasMore: json['hasMore'] == true,
      nextPriority: nextPriority,
      completed: json['completed'] == true,
    );
  }

  final FirstSyncPriority priority;
  final List<PullChange> changes;
  final int nextCursor;
  final bool hasMore;
  final FirstSyncPriority? nextPriority;
  final bool completed;
}

FirstSyncPriority? _parsePriority(String name) {
  for (final priority in FirstSyncPriority.values) {
    if (priority.name == name) return priority;
  }
  return null;
}

class FirstSyncPullException implements Exception {
  const FirstSyncPullException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'FirstSyncPullException($code): $message';
}

abstract interface class FirstSyncPullTransport {
  Future<FirstSyncServerPage> fetch({
    required String branchId,
    required FirstSyncPriority priority,
    required int cursor,
    int limit = 100,
  });
}

/// Reads prioritized first-sync pages from the server route.
class HttpFirstSyncPullTransport implements FirstSyncPullTransport {
  HttpFirstSyncPullTransport({
    required Uri baseUrl,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  }) : _baseUrl = baseUrl,
       _token = token,
       _client = client ?? HttpClient();

  static const String path = '/v1/desktop-workspace/first-sync';

  final Uri _baseUrl;
  final String Function() _token;
  final HttpClient _client;
  final Duration timeout;

  @override
  Future<FirstSyncServerPage> fetch({
    required String branchId,
    required FirstSyncPriority priority,
    required int cursor,
    int limit = 100,
  }) async {
    try {
      final url = _baseUrl.resolve(path).replace(
        queryParameters: <String, String>{
          'branchId': branchId,
          'priority': priority.name,
          'cursor': '$cursor',
          'limit': '$limit',
        },
      );
      final request = await _client.getUrl(url).timeout(timeout);
      final token = _token().trim();
      if (token.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode != 200) {
        var code = 'http_${response.statusCode}';
        var detail = 'the server refused the first-sync request';
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            final rawCode = '${decoded['code'] ?? ''}'.trim();
            final rawDetail = '${decoded['detail'] ?? ''}'.trim();
            if (rawCode.isNotEmpty) code = rawCode;
            if (rawDetail.isNotEmpty) detail = rawDetail;
          }
        } catch (_) {
          // Keep the status code and the plain fallback detail.
        }
        throw FirstSyncPullException(code, detail);
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const FirstSyncPullException(
          'bad_page',
          'the server did not return a first-sync page',
        );
      }
      return FirstSyncServerPage.fromJson(Map<String, Object?>.from(decoded));
    } on FirstSyncPullException {
      rethrow;
    } on TimeoutException {
      throw const FirstSyncPullException(
        'timeout',
        'the server did not answer in time',
      );
    } catch (error) {
      throw FirstSyncPullException('network', '$error');
    }
  }
}

class FirstSyncPullReport {
  const FirstSyncPullReport({
    required this.pages,
    required this.applied,
    required this.skipped,
    required this.progress,
  });

  final int pages;
  final int applied;
  final int skipped;
  final FirstSyncProgress? progress;
}

/// Pulls first-sync pages in today, fees, people, history order.
///
/// Each priority has its own `sync_cursors` stream key, because the server keeps
/// a separate commit cursor per priority. The visible progress keeps the
/// current priority, its cursor and the next priority so a restart resumes at
/// the right page. If the process stops after [PullApplier] commits a page but
/// before progress is saved, the next run fetches that page again; [PullApplier]
/// skips duplicate revisions and [PrioritizedFirstSync] does not move backwards.
class PrioritizedFirstSyncPull {
  PrioritizedFirstSyncPull({
    required OutboxExecute execute,
    required OutboxSelect select,
    required String tenantId,
    required String branchId,
    required String streamKey,
    required FirstSyncPullTransport transport,
    this.limit = 100,
    this.maxPages = 500,
    DateTime Function()? clock,
  }) : _execute = execute,
       _select = select,
       _tenantId = tenantId,
       _branchId = branchId,
       _streamKey = streamKey,
       _transport = transport,
       _progress = PrioritizedFirstSync(
         execute: execute,
         select: select,
         streamKey: streamKey,
         clock: clock,
       ),
       _clock = clock ?? DateTime.now;

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final String _tenantId;
  final String _branchId;
  final String _streamKey;
  final FirstSyncPullTransport _transport;
  final PrioritizedFirstSync _progress;
  final DateTime Function() _clock;
  final int limit;
  final int maxPages;

  String streamKeyFor(FirstSyncPriority priority) =>
      '$_streamKey:first-sync:${priority.name}';

  Future<FirstSyncPullReport> run() async {
    var progress = _progress.readProgress();
    if (progress != null && progress.completed) {
      return FirstSyncPullReport(
        pages: 0,
        applied: 0,
        skipped: 0,
        progress: progress,
      );
    }

    var priority =
        progress?.nextPriority ??
        progress?.priority ??
        FirstSyncPriority.today;
    var cursor = _resumeCursor(progress, priority);
    var pages = 0;
    var applied = 0;
    var skipped = 0;

    while (pages < maxPages) {
      final page = await _transport.fetch(
        branchId: _branchId,
        priority: priority,
        cursor: cursor,
        limit: limit,
      );
      _validatePage(page, priority: priority, cursor: cursor);
      final applier = PullApplier(
        execute: _execute,
        select: _select,
        tenantId: _tenantId,
        branchId: _branchId,
        streamKey: streamKeyFor(priority),
        clock: _clock,
      );
      final pullPage = PullPage(
        changes: page.changes,
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
      );
      final result = applier.apply(pullPage, fromCursor: cursor);
      pages++;
      applied += result.applied;
      skipped += result.skipped;
      final nextPriority = page.hasMore ? null : page.nextPriority;
      final hasMore = page.hasMore || nextPriority != null;
      progress = _progress.recordPage(
        page: pullPage,
        result: result,
        cursor: page.nextCursor,
        hasMore: hasMore,
        priority: priority,
        nextPriority: nextPriority,
      );
      if (page.hasMore) {
        cursor = page.nextCursor;
        continue;
      }
      if (nextPriority == null) break;
      priority = nextPriority;
      cursor = _resumeCursor(progress, priority);
    }
    if (pages >= maxPages && (progress == null || !progress.completed)) {
      throw FirstSyncPullException(
        'pull_incomplete',
        'stopped after $maxPages pages with first sync not complete',
      );
    }
    return FirstSyncPullReport(
      pages: pages,
      applied: applied,
      skipped: skipped,
      progress: progress,
    );
  }

  int _resumeCursor(FirstSyncProgress? progress, FirstSyncPriority priority) {
    final applier = PullApplier(
      execute: _execute,
      select: _select,
      tenantId: _tenantId,
      branchId: _branchId,
      streamKey: streamKeyFor(priority),
      clock: _clock,
    );
    if (progress != null &&
        progress.priority == priority &&
        progress.nextPriority == null &&
        progress.hasMore) {
      return progress.cursor;
    }
    return applier.readCursor();
  }

  void _validatePage(
    FirstSyncServerPage page, {
    required FirstSyncPriority priority,
    required int cursor,
  }) {
    if (page.priority != priority) {
      throw FirstSyncPullException(
        'priority_mismatch',
        'asked for ${priority.name} but the server returned ${page.priority.name}',
      );
    }
    if (page.nextCursor < cursor) {
      throw const FirstSyncPullException(
        'cursor_regression',
        'nextCursor is behind the requested cursor',
      );
    }
    if (page.hasMore && page.nextCursor <= cursor) {
      throw const FirstSyncPullException(
        'cursor_stuck',
        'the server says more pages exist but the cursor did not move',
      );
    }
    if (page.hasMore && page.nextPriority != null) {
      throw const FirstSyncPullException(
        'bad_page',
        'a page cannot have more pages and a next priority at the same time',
      );
    }
    if (page.completed && page.hasMore) {
      throw const FirstSyncPullException(
        'bad_page',
        'a completed first sync cannot have more pages',
      );
    }
    final next = page.nextPriority;
    if (next != null &&
        kFirstSyncPriorityOrder.indexOf(next) <=
            kFirstSyncPriorityOrder.indexOf(priority)) {
      throw const FirstSyncPullException(
        'bad_page',
        'nextPriority must move forward in the priority order',
      );
    }
  }
}
