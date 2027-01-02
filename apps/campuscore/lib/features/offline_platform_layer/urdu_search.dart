/// OF-08 on-device Urdu/search normalization and fuzzy matching. It uses no
/// network and no school data; callers pass the local records to index.
library;

/// Normalizes Urdu and Latin text for search:
/// - drops harakat, Quranic marks, tatweel and zero-width marks,
/// - maps yeh, heh, alef and kaf variants to one shape,
/// - maps Urdu and Arabic-Indic digits to ASCII digits,
/// - lowercases Latin and collapses spaces.
class UrduText {
  const UrduText._();

  static String normalize(String raw) {
    final buffer = StringBuffer();
    var pendingSpace = false;
    for (final rune in raw.runes) {
      if (rune >= 0x064B && rune <= 0x065F ||
          rune == 0x0670 ||
          rune == 0x0640 ||
          rune >= 0x06D6 && rune <= 0x06ED ||
          rune >= 0x200B && rune <= 0x200F ||
          rune == 0xFEFF) {
        continue;
      }
      int mapped = rune;
      if (rune >= 0x06F0 && rune <= 0x06F9) {
        mapped = 0x30 + (rune - 0x06F0);
      } else if (rune >= 0x0660 && rune <= 0x0669) {
        mapped = 0x30 + (rune - 0x0660);
      } else if (rune == 0x064A ||
          rune == 0x0649 ||
          rune == 0x06D0 ||
          rune == 0x06D1 ||
          rune == 0x06D2 ||
          rune == 0x0626) {
        mapped = 0x06CC;
      } else if (rune == 0x0647 ||
          rune == 0x06C0 ||
          rune == 0x06C1 ||
          rune == 0x06C2 ||
          rune == 0x06BE) {
        mapped = 0x06C1;
      } else if (rune == 0x0643 || rune == 0x06A9) {
        mapped = 0x06A9;
      } else if (rune == 0x0622 ||
          rune == 0x0623 ||
          rune == 0x0625 ||
          rune == 0x0671) {
        mapped = 0x0627;
      }
      final isWord = mapped >= 0x30 && mapped <= 0x39 ||
          mapped >= 0x41 && mapped <= 0x5A ||
          mapped >= 0x61 && mapped <= 0x7A ||
          mapped >= 0x0600 && mapped <= 0x06FF;
      if (isWord) {
        if (pendingSpace && buffer.isNotEmpty) buffer.write(' ');
        pendingSpace = false;
        buffer.writeCharCode(mapped);
      } else {
        pendingSpace = true;
      }
    }
    return buffer.toString().toLowerCase().trim();
  }
}

/// One locally searchable record.
class UrduSearchDocument {
  const UrduSearchDocument({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.keywords = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final String keywords;
}

/// One fuzzy hit with a 0..100 confidence shown to staff.
class UrduSearchHit {
  const UrduSearchHit({
    required this.document,
    required this.score,
    required this.confidence,
    required this.matchedField,
  });

  final UrduSearchDocument document;
  final int score;
  final int confidence;
  final String matchedField;
}

class _IndexedDocument {
  _IndexedDocument(this.document, this.title, this.subtitle, this.keywords);

  final UrduSearchDocument document;
  final String title;
  final String subtitle;
  final String keywords;
}

/// On-device fuzzy index. A query matches exact text first, then prefixes and
/// substrings, then token prefixes and small Urdu edit-distance typos. Results
/// under the minimum confidence are left out instead of guessed.
class UrduSearchIndex {
  UrduSearchIndex(Iterable<UrduSearchDocument> documents)
      : _documents = <_IndexedDocument>[
          for (final document in documents)
            _IndexedDocument(
              document,
              UrduText.normalize(document.title),
              UrduText.normalize(document.subtitle),
              UrduText.normalize(document.keywords),
            ),
        ];

  final List<_IndexedDocument> _documents;

  List<UrduSearchHit> search(String query, {int limit = 20}) {
    final normalized = UrduText.normalize(query);
    if (normalized.isEmpty || limit <= 0) return const <UrduSearchHit>[];
    final hits = <UrduSearchHit>[];
    for (final item in _documents) {
      var best = 0;
      var field = '';
      void consider(String value, int score, String name) {
        if (value.isEmpty || score <= 0 || score < best) return;
        if (score == best && field.isNotEmpty && field != 'title') return;
        best = score;
        field = name;
      }

      consider(item.title, _scoreText(normalized, item.title), 'title');
      consider(item.subtitle, _scoreText(normalized, item.subtitle), 'subtitle');
      consider(item.keywords, _scoreText(normalized, item.keywords), 'keywords');
      if (best >= minConfidence) {
        final confidence = best.clamp(0, 100);
        hits.add(
          UrduSearchHit(
            document: item.document,
            score: best,
            confidence: confidence,
            matchedField: field,
          ),
        );
      }
    }
    hits.sort((left, right) {
      final byScore = right.score.compareTo(left.score);
      if (byScore != 0) return byScore;
      final byTitle = UrduText.normalize(left.document.title)
          .compareTo(UrduText.normalize(right.document.title));
      if (byTitle != 0) return byTitle;
      return left.document.id.compareTo(right.document.id);
    });
    return hits.length > limit ? hits.sublist(0, limit) : hits;
  }

  static const int minConfidence = 45;

  static int _scoreText(String query, String value) {
    if (value == query) return 100;
    if (value.startsWith(query)) return 94;
    if (value.contains(query)) return 88;
    final queryTokens = query.split(' ').where((token) => token.isNotEmpty).toList();
    final valueTokens = value.split(' ').where((token) => token.isNotEmpty).toList();
    if (queryTokens.isEmpty || valueTokens.isEmpty) return 0;
    var totalDistance = 0;
    var allPrefixed = true;
    for (final queryToken in queryTokens) {
      if (valueTokens.any((token) => token.startsWith(queryToken))) continue;
      allPrefixed = false;
      final allowed = _allowedDistance(queryToken);
      var best = allowed + 1;
      for (final token in valueTokens) {
        final distance = _editDistance(queryToken, token);
        if (distance < best) best = distance;
      }
      if (best > allowed) return 0;
      totalDistance += best;
    }
    if (allPrefixed) return 78;
    return (76 - totalDistance * 9).clamp(minConfidence, 76);
  }

  static int _allowedDistance(String token) {
    final length = token.runes.length;
    if (length <= 2) return 0;
    if (length <= 4) return 1;
    return 2;
  }

  static int _editDistance(String left, String right) {
    final a = left.runes.toList();
    final b = right.runes.toList();
    var previous = List<int>.generate(b.length + 1, (index) => index);
    for (var i = 0; i < a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0);
      current[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        final insert = current[j] + 1;
        final remove = previous[j + 1] + 1;
        final replace = previous[j] + cost;
        var best = insert < remove ? insert : remove;
        if (replace < best) best = replace;
        current[j + 1] = best;
      }
      previous = current;
    }
    return previous[b.length];
  }
}
