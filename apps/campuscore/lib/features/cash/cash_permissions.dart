/// The cash controls the shell may show.
///
/// The router builds this once from the wire permission codes, so the screen
/// never compares strings. It is a UI guard only: the server checks every
/// command again.
class CashPermissions {
  const CashPermissions({
    this.receive = false,
    this.reopen = false,
    this.approveExpense = false,
    this.history = false,
  });

  /// Every control. Used when no permission set is supplied; the server still
  /// refuses what the caller may not do.
  static const all = CashPermissions(
    receive: true,
    reopen: true,
    approveExpense: true,
    history: true,
  );

  final bool receive;
  final bool reopen;
  final bool approveExpense;
  final bool history;

  factory CashPermissions.fromCodes(Iterable<String> codes) {
    final set = codes.toSet();
    return CashPermissions(
      receive: set.contains('cash.receive'),
      reopen: set.contains('cash.reopen'),
      approveExpense: set.contains('cash.approve_expense'),
      history: set.contains('cash.history'),
    );
  }
}
