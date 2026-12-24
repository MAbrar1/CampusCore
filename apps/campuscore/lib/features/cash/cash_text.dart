import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'cash_repository.dart';

/// Text helpers shared by the close screen and the handover inbox. They live
/// here so neither screen imports the other.

/// Parses "5000" or "5000.50" to minor units without a floating-point step.
int? parseCashAmount(String raw) {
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

/// Formats minor units for a text field: "5000" or "5000.50".
String cashMinorText(int minor) {
  final whole = minor ~/ 100;
  final paisa = minor % 100;
  return paisa == 0 ? '$whole' : '$whole.${paisa.toString().padLeft(2, '0')}';
}

/// The close screen's sentence for a refused or failed cash command.
String cashMessage(BuildContext context, CashException error) {
  final l10n = AppLocalizations.of(context);
  return switch (error.code) {
    'offline' => l10n.offlineStatus,
    'not_the_collector' => l10n.cashNotCollector,
    'unlinked_cash' => l10n.cashUnlinkedHelp,
    'cash_day_closed' => l10n.cashDayClosed,
    'cash_not_configured' => l10n.cashNotConfigured,
    'invalid_scope' => l10n.cashErrorScope,
    'cash_day_not_reopenable' => l10n.cashReopenNotAllowed,
    'reopen_reason_required' => l10n.cashReasonRequired,
    'dual_control_required' => l10n.cashReopenDualRequired,
    'photo_invalid' => l10n.cashExpensePhotoInvalid,
    'photo_too_large' => l10n.cashExpensePhotoTooLarge,
    'queue_full' => l10n.cashExpenseQueueFull,
    'expense_pending' => l10n.cashExpensePendingClose,
    'expense_category_invalid' => l10n.cashExpenseCategoryInvalid,
    'expense_photo_required' => l10n.cashExpensePhotoRequired,
    'expense_reason_required' => l10n.cashExpenseDecisionReasonRequired,
    'approver_is_entrant' => l10n.cashExpenseSelfDecision,
    'expense_already_decided' => l10n.cashExpenseAlreadyDecided,
    'invalid_expense_amount' => l10n.cashErrorAmount,
    _ => error.message,
  };
}

/// The inbox's sentence for a refused receipt.
String cashReceiveMessage(BuildContext context, CashException error) {
  final l10n = AppLocalizations.of(context);
  return switch (error.code) {
    'offline' => l10n.offlineStatus,
    'receiver_is_closer' => l10n.cashReceiverIsCloser,
    'variance_reason_required' => l10n.cashReasonRequired,
    'already_received' => l10n.cashAlreadyReceived,
    'receipt_rejected' => l10n.cashReceiptRejected,
    'verification_code_mismatch' => l10n.cashVerifyInvalid,
    'handover_not_found' => l10n.cashInboxEmptyTitle,
    'cash_not_configured' => l10n.cashNotConfigured,
    _ => error.message,
  };
}

/// Shows the tail of a user id; the full id is not useful on paper.
String shortId(String id) => id.length <= 8 ? id : '…${id.substring(id.length - 8)}';
