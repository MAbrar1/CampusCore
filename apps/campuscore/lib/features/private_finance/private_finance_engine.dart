import 'dart:convert';

import 'private_finance_models.dart';

const List<String> kFinCategories = <String>[
  'groceries',
  'utilities',
  'fuel',
  'medical',
  'children',
  'charity',
  'other',
  'rent',
  'tuition',
  'shop',
  'family',
  'gift',
  'salary',
  'business',
];

/// Pure calculations over the owner's decrypted records. No method sends data
/// anywhere; the assistant, forecast and export all run on the device.
class PrivateFinanceEngine {
  const PrivateFinanceEngine(this.records, {DateTime Function()? now})
    : _now = now;

  final List<PrivateRecord> records;
  final DateTime Function()? _now;

  DateTime get now => (_now?.call() ?? DateTime.now()).toUtc();

  List<PrivateRecord> ofKind(String kind) =>
      records.where((r) => r.kind == kind).toList(growable: false);

  List<PrivateRecord> inMonth(DateTime month, String kind) => records
      .where(
        (r) =>
            r.kind == kind &&
            r.occurredAt.year == month.year &&
            r.occurredAt.month == month.month,
      )
      .toList(growable: false);

  int incomeTotal({DateTime? month}) {
    final list = month == null ? ofKind('income') : inMonth(month, 'income');
    return list.fold<int>(0, (sum, r) => sum + r.amountMinor);
  }

  int spentTotal({DateTime? month}) {
    final list = month == null ? ofKind('expense') : inMonth(month, 'expense');
    return list.fold<int>(0, (sum, r) => sum + r.amountMinor);
  }

  int netWorthMinor() => incomeTotal() - spentTotal();

  Map<String, int> spentByCategory({DateTime? month}) {
    final out = <String, int>{};
    final list = month == null ? ofKind('expense') : inMonth(month, 'expense');
    for (final r in list) {
      out[r.category] = (out[r.category] ?? 0) + r.amountMinor;
    }
    return out;
  }

  /// Suggested budget from the average of the last three months for a category.
  int suggestedBudget(String category) {
    var total = 0;
    for (var i = 1; i <= 3; i++) {
      final month = DateTime.utc(now.year, now.month - i, 1);
      total += inMonth(month, 'expense')
          .where((r) => r.category == category)
          .fold<int>(0, (s, r) => s + r.amountMinor);
    }
    return total ~/ 3;
  }

  List<BudgetStatus> budgetStatus() {
    final out = <BudgetStatus>[];
    final spent = spentByCategory(month: now);
    for (final budget in ofKind('budget')) {
      if (budget.meta['month'] is String && budget.meta['month'] != _ym(now))
        continue;
      final category = budget.category;
      final limit = budget.amountMinor;
      final used = spent[category] ?? 0;
      final remaining = limit - used;
      final ratio = limit <= 0 ? 0.0 : used / limit;
      final over = used > limit;
      final warning = !over && ratio >= 0.8;
      out.add(
        BudgetStatus(
          record: budget,
          category: category,
          limitMinor: limit,
          spentMinor: used,
          remainingMinor: remaining,
          over: over,
          warning: warning,
          suggestedMinor: suggestedBudget(category),
        ),
      );
    }
    return out;
  }

  List<PrivateRecord> unpaidBills({int days = 3650}) {
    final horizon = now.add(Duration(days: days));
    final list = ofKind('bill').where((bill) {
      if (bill.meta['paid'] == true) return false;
      final due = billDueDate(bill);
      return !due.isAfter(horizon);
    }).toList();
    list.sort((a, b) => billDueDate(a).compareTo(billDueDate(b)));
    return list;
  }

  DateTime billDueDate(PrivateRecord bill) {
    final raw = bill.meta['dueOn'];
    if (raw is String) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.toUtc();
    }
    return bill.occurredAt.toUtc();
  }

  List<LoanSummary> loans() {
    return ofKind('loan')
        .where((r) => r.meta['parentId'] == null)
        .map((loan) {
          final repaid = _int(loan.meta['repaidMinor']);
          final balance = loan.amountMinor - repaid;
          return LoanSummary(
            record: loan,
            person: '${loan.meta['person'] ?? 'Unnamed'}',
            direction: '${loan.meta['direction'] ?? 'given'}',
            balanceMinor: balance < 0 ? 0 : balance,
            repaidMinor: repaid,
            disputeNote: '${loan.meta['disputeNote'] ?? ''}',
            statementSent: loan.meta['statementSent'] == true,
            statementFingerprint: '${loan.meta['statementFingerprint'] ?? ''}',
          );
        })
        .toList(growable: false);
  }

  LoanSummary? loanById(String id) {
    for (final loan in loans()) {
      if (loan.record.id == id) return loan;
    }
    return null;
  }

  String loanStatementText(LoanSummary loan) {
    final lines = <String>[
      'Loan statement — ${loan.person}',
      'Direction: ${loan.direction == 'given' ? 'Money given' : 'Money taken'}',
      'Original: ${formatMinor(loan.record.amountMinor)} ${loan.record.currency}',
      'Repaid: ${formatMinor(loan.repaidMinor)}',
      'Balance: ${formatMinor(loan.balanceMinor)}',
      if (loan.disputeNote.isNotEmpty) 'Dispute note: ${loan.disputeNote}',
      'Interest-free by default. Sent statements cannot be edited.',
    ];
    return lines.join('\n');
  }

  List<GoalSummary> goals() {
    final list = ofKind('goal').where((r) => r.meta['goalKind'] != 'charity');
    return list
        .map((goal) {
          final saved = _int(goal.meta['savedMinor']);
          final target = goal.amountMinor;
          final monthly = _int(goal.meta['monthlyContributionMinor']);
          final remaining = target - saved;
          DateTime? projected;
          if (remaining <= 0) {
            projected = now;
          } else if (monthly > 0) {
            final months = (remaining + monthly - 1) ~/ monthly;
            projected = DateTime.utc(now.year, now.month + months, now.day);
          }
          return GoalSummary(
            record: goal,
            name: '${goal.meta['name'] ?? goal.note}',
            goalKind: '${goal.meta['goalKind'] ?? 'savings'}',
            targetMinor: target,
            savedMinor: saved,
            projectedDate: projected,
          );
        })
        .toList(growable: false);
  }

  List<PrivateRecord> charityLog() =>
      ofKind('goal')
          .where((r) => r.meta['goalKind'] == 'charity')
          .toList(growable: false);

  /// Zakat helper using ONLY owner-entered nisab and rate. It is a calculator,
  /// not a religious ruling.
  static ZakatResult zakat({
    required int cashMinor,
    required int otherAssetsMinor,
    required int liabilitiesMinor,
    required int nisabMinor,
    required int rateBps,
  }) {
    final base = cashMinor + otherAssetsMinor - liabilitiesMinor;
    final due = base <= 0 || base < nisabMinor ? 0 : (base * rateBps) ~/ 10000;
    return ZakatResult(
      baseMinor: base < 0 ? 0 : base,
      belowNisab: base < nisabMinor,
      dueMinor: due,
      disclaimer: 'This is a calculator using the nisab and rate you entered. It is not a religious ruling.',
    );
  }

  ForecastResult forecast({
    Set<String> delayedIncomeIds = const <String>{},
    int delayDays = 7,
    int bufferMinor = 0,
  }) {
    final balance = netWorthMinor();
    final monthEnd = DateTime.utc(now.year, now.month + 1, 1);
    final weekEnd = now.add(const Duration(days: 7));
    var expected30 = 0;
    var delayed = 0;
    for (final income in ofKind('income')) {
      final expected = income.meta['expected'] == true;
      if (!expected) continue;
      var at = income.occurredAt;
      if (delayedIncomeIds.contains(income.id)) {
        at = at.add(Duration(days: delayDays));
        delayed += income.amountMinor;
      }
      if (!at.isBefore(now) && at.isBefore(monthEnd))
        expected30 += income.amountMinor;
    }
    final bills30 = unpaidBills(days: 30);
    final billsWeek = bills30
        .where((b) => !billDueDate(b).isAfter(weekEnd))
        .toList();
    final dueMonth = bills30.fold<int>(0, (s, b) => s + b.amountMinor);
    final dueWeek = billsWeek.fold<int>(0, (s, b) => s + b.amountMinor);
    final projected = balance + expected30 - dueMonth;
    int safe(int value) => value < 0 ? 0 : value;
    final safeWeek = safe(balance - dueWeek - bufferMinor);
    final safeMonth = safe(projected - bufferMinor);
    final safeToday = safeWeek ~/ 7;

    final from = now.subtract(const Duration(days: 30));
    final recentSpend = ofKind('expense')
        .where((r) => r.occurredAt.isAfter(from))
        .fold<int>(0, (s, r) => s + r.amountMinor);
    final daily = recentSpend ~/ 30;
    final runway = daily > 0 ? balance ~/ daily : 999;

    final warnings = <String>[];
    if (projected < bufferMinor)
      warnings.add('Shortfall expected before the month ends.');
    if (delayed > 0)
      warnings.add(
        'Delayed income of ${formatMinor(delayed)} lowers the forecast.',
      );
    if (balance < dueWeek)
      warnings.add('Bills due this week are more than the tracked balance.');
    return ForecastResult(
      balanceMinor: balance,
      expectedIncomeMinor: expected30,
      billsDueMinor: dueMonth,
      projectedMinor: projected,
      safeTodayMinor: safeToday,
      safeWeekMinor: safeWeek,
      safeMonthMinor: safeMonth,
      runwayDays: runway,
      shortfall: projected < bufferMinor || balance < dueWeek,
      warnings: warnings,
    );
  }

  AssistantAnswer ask(String question) {
    final q = question.toLowerCase().trim();
    if (q.isEmpty) {
      return const AssistantAnswer(
        text: 'Ask about your own spending, income, bills, net worth or safe to spend.',
        citations: <String>[],
      );
    }
    if (q.contains('tax') ||
        q.contains('investment') ||
        q.contains('invest ') ||
        q.contains('stock') ||
        q.contains('shares')) {
      return const AssistantAnswer(
        text: 'I cannot give tax or investment advice. I only answer from your own vault entries.',
        citations: <String>[],
        refused: true,
        disclaimer: 'Not tax or investment advice.',
      );
    }
    if (q.contains('safe to spend') || q.contains('safe spend')) {
      final f = forecast();
      final cites = <String>[
        ...unpaidBills(days: 30)
            .where(
              (b) => !billDueDate(b).isAfter(now.add(const Duration(days: 7))),
            )
            .map((b) => b.id),
        ...ofKind('income')
            .where((r) => r.meta['expected'] == true)
            .map((r) => r.id),
      ];
      return AssistantAnswer(
        text:
            'Safe to spend this week: ${formatMinor(f.safeWeekMinor)}. Today: ${formatMinor(f.safeTodayMinor)}. Bills due this week are already subtracted.',
        citations: cites,
      );
    }
    if (q.contains('net worth')) {
      final cites = <String>[
        ...ofKind('income').map((r) => r.id),
        ...ofKind('expense').map((r) => r.id),
      ];
      return AssistantAnswer(
        text:
            'Tracked net worth: ${formatMinor(netWorthMinor())} (income minus spending).',
        citations: cites,
      );
    }
    if (q.contains('next bill') ||
        q.contains('which bill') ||
        q.contains('bill is next')) {
      final bills = unpaidBills();
      if (bills.isEmpty)
        return const AssistantAnswer(
          text: 'No unpaid bills are in your vault.',
          citations: <String>[],
        );
      final next = bills.first;
      return AssistantAnswer(
        text:
            'Next bill: ${next.note.isEmpty ? next.category : next.note} of ${formatMinor(next.amountMinor)} due ${_date(billDueDate(next))}.',
        citations: <String>[next.id],
      );
    }
    if (q.contains('changed') || q.contains('last month')) {
      final current = spentTotal(month: now);
      final previousDate = DateTime.utc(now.year, now.month - 1, 1);
      final previous = spentTotal(month: previousDate);
      final delta = current - previous;
      final cites = <String>[
        ...inMonth(now, 'expense').map((r) => r.id),
        ...inMonth(previousDate, 'expense').map((r) => r.id),
      ];
      final direction = delta >= 0 ? 'more' : 'less';
      return AssistantAnswer(
        text:
            'You spent ${formatMinor(current)} this month and ${formatMinor(previous)} last month (${formatMinor(delta.abs())} $direction).',
        citations: cites,
      );
    }
    if (q.contains('income') || q.contains('earn')) {
      final list = inMonth(now, 'income');
      return AssistantAnswer(
        text:
            'Income this month: ${formatMinor(incomeTotal(month: now))} from ${list.length} entry(ies).',
        citations: <String>[for (final r in list) r.id],
      );
    }
    if (q.contains('spent') || q.contains('spend') || q.contains('expense')) {
      final category = _categoryIn(q);
      final month = _monthIn(q) ?? now;
      var list = inMonth(month, 'expense');
      if (category != null)
        list = list.where((r) => r.category == category).toList();
      final total = list.fold<int>(0, (s, r) => s + r.amountMinor);
      final scope = category == null ? 'all categories' : category;
      final monthName = _monthName(month.month);
      return AssistantAnswer(
        text:
            'You spent ${formatMinor(total)} on $scope in $monthName ${month.year} from ${list.length} entry(ies).',
        citations: <String>[for (final r in list) r.id],
      );
    }
    return const AssistantAnswer(
      text: 'I can answer from your own vault entries about spending, income, net worth, safe to spend and bills. I will not give tax or investment advice.',
      citations: <String>[],
    );
  }

  /// Statement CSV content with a watermark line. It includes only income,
  /// expense and bill rows in the range; vault notes and sharing records stay out.
  String statementCsv({
    required DateTime from,
    required DateTime to,
    required String ownerLabel,
  }) {
    final rows =
        records
            .where(
              (r) =>
                  (r.kind == 'income' ||
                      r.kind == 'expense' ||
                      r.kind == 'bill') &&
                  !r.occurredAt.isBefore(from) &&
                  !r.occurredAt.isAfter(to),
            )
            .toList()
          ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final buf = StringBuffer()
      ..writeln(
        'CampusCore private statement — $ownerLabel — confidential — not for school export',
      )
      ..writeln('date,kind,category,amount_minor,currency,note');
    for (final r in rows) {
      buf.writeln(
        '${_date(r.occurredAt)},${r.kind},${r.category},${r.amountMinor},${r.currency},${_csv(r.note)}',
      );
    }
    final income = rows
        .where((r) => r.kind == 'income')
        .fold<int>(0, (s, r) => s + r.amountMinor);
    final spent = rows
        .where((r) => r.kind == 'expense')
        .fold<int>(0, (s, r) => s + r.amountMinor);
    buf
      ..writeln('# total_income_minor=$income')
      ..writeln('# total_spent_minor=$spent');
    return buf.toString();
  }

  /// Minimal statement reader for CSV and simple text PDF statements.
  List<ImportedRow> parseStatement(String content, {String fileName = ''}) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf') || content.startsWith('%PDF')) {
      return _parsePdfStatement(content);
    }
    return _parseCsvStatement(content);
  }

  List<ImportedRow> _parseCsvStatement(String content) {
    final out = <ImportedRow>[];
    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.trim();
      if (line.isEmpty ||
          line.startsWith('#') ||
          line.toLowerCase().startsWith('date,'))
        continue;
      final parts = _splitCsv(line);
      if (parts.length < 3) continue;
      final date = DateTime.tryParse(parts[0].trim());
      final amount = double.tryParse(parts[2].trim().replaceAll(',', ''));
      if (date == null || amount == null) continue;
      final minor = (amount.abs() * 100).round();
      out.add(
        ImportedRow(
          date: date.toUtc(),
          description: parts[1].trim(),
          amountMinor: minor,
          isIncome: amount >= 0,
          raw: line,
        ),
      );
    }
    return out;
  }

  List<ImportedRow> _parsePdfStatement(String content) {
    // Simple text PDFs store strings in (text) Tj or Tj arrays. Pull them out
    // and parse lines that look like "YYYY-MM-DD description amount".
    final text = StringBuffer();
    final literal = RegExp(r'\(([^)]*)\)');
    for (final match in literal.allMatches(content)) {
      text.write(match.group(1));
      text.write(' ');
    }
    final out = <ImportedRow>[];
    final linePattern = RegExp(
      r'(\d{4}-\d{2}-\d{2})\s+(.+?)\s+(-?[\d,]+(?:\.\d{1,2})?)(?=\s|$)',
    );
    for (final match in linePattern.allMatches(text.toString())) {
      final date = DateTime.tryParse(match.group(1)!);
      final amount = double.tryParse(match.group(3)!.replaceAll(',', ''));
      if (date == null || amount == null) continue;
      out.add(
        ImportedRow(
          date: date.toUtc(),
          description: match.group(2)!.trim(),
          amountMinor: (amount.abs() * 100).round(),
          isIncome: amount >= 0,
          raw: match.group(0)!,
        ),
      );
    }
    return out;
  }

  /// Matches statement rows to existing entries by amount and date (two-day
  /// window). Ambiguous rows wait for the owner; missing entries are reported.
  ImportOutcome matchImport(
    List<ImportedRow> rows, {
    String fileName = 'statement.csv',
    String fileContent = '',
  }) {
    final existing = records
        .where((r) => r.kind == 'income' || r.kind == 'expense')
        .toList();
    final matchedIds = <String>{};
    final imported = <PrivateRecord>[];
    final ambiguous = <ImportAmbiguous>[];
    var index = 0;
    for (final row in rows) {
      index++;
      final candidates = existing.where((r) {
        if (r.amountMinor != row.amountMinor) return false;
        if ((r.kind == 'income') != row.isIncome) return false;
        return r.occurredAt.difference(row.date).inDays.abs() <= 2;
      }).toList();
      if (candidates.length == 1) {
        matchedIds.add(candidates.first.id);
      } else if (candidates.length > 1) {
        ambiguous.add(
          ImportAmbiguous(
            row: row,
            candidateIds: <String>[for (final c in candidates) c.id],
          ),
        );
      } else {
        final id =
            'imp-${row.date.year}${row.date.month.toString().padLeft(2, '0')}${row.date.day.toString().padLeft(2, '0')}-$index';
        imported.add(
          PrivateRecord(
            id: id,
            kind: row.isIncome ? 'income' : 'expense',
            amountMinor: row.amountMinor,
            occurredAt: row.date,
            category: _guessCategory(row.description),
            note: row.description,
            meta: <String, Object?>{'importedFrom': fileName},
          ),
        );
      }
    }
    final missing = existing
        .where(
          (r) =>
              !matchedIds.contains(r.id) && !imported.any((i) => i.id == r.id),
        )
        .map((r) => r.id)
        .toList();
    final fileRecord = PrivateRecord(
      id: 'import-file-$fileName',
      kind: 'note',
      occurredAt: now,
      note: fileName,
      meta: <String, Object?>{
        'noteKind': 'import_file',
        'fileName': fileName,
        'contentBase64': base64Encode(utf8.encode(fileContent)),
        'importedAt': now.toIso8601String(),
      },
    );
    return ImportOutcome(
      rows: rows,
      imported: imported,
      matchedCount: matchedIds.length,
      ambiguous: ambiguous,
      missingRecordIds: missing,
      fileRecord: fileRecord,
    );
  }

  static String _csv(String value) => '"${value.replaceAll('"', '""')}"';

  static List<String> _splitCsv(String line) {
    final out = <String>[];
    final buf = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (ch == ',' && !quoted) {
        out.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString());
    return out;
  }

  static String? _categoryIn(String q) {
    for (final c in kFinCategories) {
      if (RegExp('\\b${RegExp.escape(c)}\\b').hasMatch(q)) return c;
    }
    return null;
  }

  DateTime? _monthIn(String q) {
    const months = <String, int>{
      'january': 1,
      'february': 2,
      'march': 3,
      'april': 4,
      'may': 5,
      'june': 6,
      'july': 7,
      'august': 8,
      'september': 9,
      'october': 10,
      'november': 11,
      'december': 12,
    };
    for (final entry in months.entries) {
      if (RegExp('\\b${entry.key}\\b').hasMatch(q)) {
        return DateTime.utc(now.year, entry.value, 1);
      }
    }
    return null;
  }

  static String _monthName(int month) => const <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ][month - 1];

  static String _guessCategory(String description) {
    final d = description.toLowerCase();
    for (final c in kFinCategories) {
      if (d.contains(c)) return c;
    }
    const guesses = <String, String>{
      'fuel': 'fuel',
      'petrol': 'fuel',
      'diesel': 'fuel',
      'electric': 'utilities',
      'gas': 'utilities',
      'internet': 'utilities',
      'grocery': 'groceries',
      'mart': 'groceries',
      'medical': 'medical',
      'medicine': 'medical',
      'hospital': 'medical',
      'school': 'children',
      'fee': 'children',
      'rent': 'rent',
      'charity': 'charity',
      'sadaqah': 'charity',
      'salary': 'salary',
    };
    for (final entry in guesses.entries) {
      if (d.contains(entry.key)) return entry.value;
    }
    return 'other';
  }
}

String _ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
int _int(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// Formats integer minor units as Rs with thousands separators.
String formatMinor(int minor, {String currency = 'Rs'}) {
  final negative = minor < 0;
  final abs = minor.abs();
  final whole = abs ~/ 100;
  final paisa = abs % 100;
  final digits = whole.toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  final base =
      '$currency ${buf.toString()}${paisa == 0 ? '' : '.${paisa.toString().padLeft(2, '0')}'}';
  return negative ? '-$base' : base;
}

class BudgetStatus {
  const BudgetStatus({
    required this.record,
    required this.category,
    required this.limitMinor,
    required this.spentMinor,
    required this.remainingMinor,
    required this.over,
    required this.warning,
    required this.suggestedMinor,
  });
  final PrivateRecord record;
  final String category;
  final int limitMinor;
  final int spentMinor;
  final int remainingMinor;
  final bool over;
  final bool warning;
  final int suggestedMinor;
}

class LoanSummary {
  const LoanSummary({
    required this.record,
    required this.person,
    required this.direction,
    required this.balanceMinor,
    required this.repaidMinor,
    required this.disputeNote,
    required this.statementSent,
    required this.statementFingerprint,
  });
  final PrivateRecord record;
  final String person;
  final String direction;
  final int balanceMinor;
  final int repaidMinor;
  final String disputeNote;
  final bool statementSent;
  final String statementFingerprint;
}

class GoalSummary {
  const GoalSummary({
    required this.record,
    required this.name,
    required this.goalKind,
    required this.targetMinor,
    required this.savedMinor,
    required this.projectedDate,
  });
  final PrivateRecord record;
  final String name;
  final String goalKind;
  final int targetMinor;
  final int savedMinor;
  final DateTime? projectedDate;
}

class ZakatResult {
  const ZakatResult({
    required this.baseMinor,
    required this.belowNisab,
    required this.dueMinor,
    required this.disclaimer,
  });
  final int baseMinor;
  final bool belowNisab;
  final int dueMinor;
  final String disclaimer;
}

class ForecastResult {
  const ForecastResult({
    required this.balanceMinor,
    required this.expectedIncomeMinor,
    required this.billsDueMinor,
    required this.projectedMinor,
    required this.safeTodayMinor,
    required this.safeWeekMinor,
    required this.safeMonthMinor,
    required this.runwayDays,
    required this.shortfall,
    required this.warnings,
  });
  final int balanceMinor;
  final int expectedIncomeMinor;
  final int billsDueMinor;
  final int projectedMinor;
  final int safeTodayMinor;
  final int safeWeekMinor;
  final int safeMonthMinor;
  final int runwayDays;
  final bool shortfall;
  final List<String> warnings;
}

class AssistantAnswer {
  const AssistantAnswer({
    required this.text,
    required this.citations,
    this.refused = false,
    this.disclaimer = '',
  });
  final String text;
  final List<String> citations;
  final bool refused;
  final String disclaimer;
}

class ImportedRow {
  const ImportedRow({
    required this.date,
    required this.description,
    required this.amountMinor,
    required this.isIncome,
    required this.raw,
  });
  final DateTime date;
  final String description;
  final int amountMinor;
  final bool isIncome;
  final String raw;
}

class ImportAmbiguous {
  const ImportAmbiguous({required this.row, required this.candidateIds});
  final ImportedRow row;
  final List<String> candidateIds;
}

class ImportOutcome {
  const ImportOutcome({
    required this.rows,
    required this.imported,
    required this.matchedCount,
    required this.ambiguous,
    required this.missingRecordIds,
    required this.fileRecord,
  });
  final List<ImportedRow> rows;
  final List<PrivateRecord> imported;
  final int matchedCount;
  final List<ImportAmbiguous> ambiguous;
  final List<String> missingRecordIds;
  final PrivateRecord fileRecord;
}
