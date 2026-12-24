import '../fees_models.dart';

/// The amount chips offered on the quick counter (C-34).
///
/// Each chip carries the exact pending amount and a stable [kind] so the screen
/// and tests can name it: the oldest instalment, the full balance, tuition only
/// and a part payment.
class AmountChip {
  const AmountChip({required this.kind, required this.label, required this.amountMinor});

  final String kind;
  final String label;
  final int amountMinor;
}

List<AmountChip> suggestedAmountChips(StudentFees student) {
  final chips = <AmountChip>[];
  final seen = <int>{};
  void add(String kind, String label, int amount) {
    if (amount <= 0 || !seen.add(amount)) return;
    chips.add(AmountChip(kind: kind, label: label, amountMinor: amount));
  }

  if (student.oldestFirst.isNotEmpty) {
    final oldest = student.oldestFirst.first;
    add('instalment', oldest.label, oldest.outstandingMinor);
  }
  add('full', 'Full balance', student.outstandingMinor);
  var tuition = 0;
  for (final voucher in student.vouchers) {
    if (voucher.label.toLowerCase().contains('tuition')) {
      tuition += voucher.outstandingMinor;
    }
  }
  add('tuition', 'Tuition only', tuition);
  // Half of the balance, rounded down to a whole number of rupees.
  final half = (student.outstandingMinor ~/ 2) ~/ 100 * 100;
  add('part', 'Part payment', half);
  return chips;
}

/// Change from cash tendered. Null when the tender is less than the cash due.
int? quickChangeMinor({required int cashDueMinor, required int tenderedMinor}) {
  if (cashDueMinor < 0 || tenderedMinor < cashDueMinor) return null;
  return tenderedMinor - cashDueMinor;
}

/// A split payment across cash and one wallet method.
class QuickSplit {
  const QuickSplit({
    required this.cashMinor,
    required this.walletMinor,
    this.walletMethod = PaymentMethod.jazzCash,
  });

  final int cashMinor;
  final int walletMinor;
  final PaymentMethod walletMethod;

  int get totalMinor => cashMinor + walletMinor;

  bool fits(int amountMinor) =>
      cashMinor >= 0 && walletMinor > 0 && cashMinor > 0 && totalMinor == amountMinor;

  List<PaymentTender> get tenders => <PaymentTender>[
        if (cashMinor > 0) PaymentTender(method: PaymentMethod.cash, amountMinor: cashMinor),
        if (walletMinor > 0) PaymentTender(method: walletMethod, amountMinor: walletMinor),
      ];
}

/// Parses "5000" or "5000.50" to minor units without a floating-point step.
int? parseQuickMinor(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final parts = text.split('.');
  if (parts.length > 2) return null;
  final whole = parts[0].isEmpty ? '0' : parts[0];
  final fraction = parts.length == 2 ? parts[1] : '';
  if (fraction.length > 2) return null;
  if (!RegExp(r'^[0-9]+$').hasMatch(whole) ||
      (fraction.isNotEmpty && !RegExp(r'^[0-9]+$').hasMatch(fraction))) {
    return null;
  }
  final rupees = int.tryParse(whole);
  if (rupees == null) return null;
  return rupees * 100 + int.parse(fraction.padRight(2, '0'));
}

/// Formats minor units for an amount field: "5000" or "5000.50".
String plainQuickMinor(int minor) {
  final whole = minor ~/ 100;
  final paisa = minor % 100;
  return paisa == 0 ? '$whole' : '$whole.${paisa.toString().padLeft(2, '0')}';
}
