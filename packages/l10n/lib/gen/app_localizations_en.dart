// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'CampusCore';

  @override
  String get identitySetupTitle => 'Set up your school identity';

  @override
  String get identitySetupBody =>
      'Your school name, logo and colours are set by your administrator. Nothing is pre-filled.';

  @override
  String get offlineStatus => 'Offline';

  @override
  String get syncPending => 'Changes waiting to sync';

  @override
  String get syncedStatus => 'Synced';

  @override
  String get reviewNeeded => 'Review needed';

  @override
  String get syncNow => 'Sync now';

  @override
  String get navHome => 'Home';

  @override
  String get navFees => 'Fees';

  @override
  String get navAttendance => 'Attendance';

  @override
  String get navGate => 'Gate';

  @override
  String get navMessages => 'Messages';

  @override
  String get navStudents => 'Students';

  @override
  String get navTeacher => 'Teacher';

  @override
  String get navAcademics => 'Academics';

  @override
  String get navTimetable => 'Timetable';

  @override
  String get navExam => 'Exam';

  @override
  String get navQuran => 'Quran';

  @override
  String get navStaff => 'Staff';

  @override
  String get navWorkload => 'Workload';

  @override
  String get navPayroll => 'Payroll';

  @override
  String get navTransport => 'Transport';

  @override
  String get navStores => 'Stores';

  @override
  String get navLibrary => 'Library';

  @override
  String get navSafety => 'Safety and wellbeing';

  @override
  String get navConsent => 'Consent and governance';

  @override
  String get navPrincipal => 'Principal dashboard';

  @override
  String get navPublic => 'Public website';

  @override
  String get navLifecycle => 'Lifecycle';

  @override
  String get navMultiBranch => 'Multi-branch';

  @override
  String get navAi => 'AI Assistants';

  @override
  String get navCopilot => 'Copilot';

  @override
  String get navPrivateFinance => 'Private finance';

  @override
  String get navParent => 'Parent app';

  @override
  String get navSettings => 'Settings';

  @override
  String get actionSave => 'Save';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionRetry => 'Try again';

  @override
  String get actionConfirm => 'Confirm';

  @override
  String get actionExport => 'Export';

  @override
  String get emptyTitle => 'Nothing here yet';

  @override
  String get errorTitle => 'Something went wrong';

  @override
  String get deniedTitle => 'You do not have access';

  @override
  String deniedBody(String roles) {
    return 'Ask your administrator for a role that can grant access: $roles.';
  }

  @override
  String get feeDue => 'Fee due';

  @override
  String get feeCollect => 'Collect and print';

  @override
  String get feeReversalHint =>
      'Corrections are made by reversal, never by editing.';

  @override
  String get attendancePresent => 'Present';

  @override
  String get attendanceAbsent => 'Absent';

  @override
  String get attendanceLate => 'Late';

  @override
  String get attendanceExcused => 'Excused';

  @override
  String trialEndsIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
      zero: 'today',
    );
    return 'Trial ends in $_temp0';
  }

  @override
  String get lockedNotice =>
      'This school is locked. You can still export your data.';

  @override
  String get identitySetupNote =>
      'Your school name prints on every receipt. Set it once on this device; enrol the device first.';

  @override
  String get identitySetupCta => 'Configure identity';

  @override
  String get consoleTitle => 'CampusCore Platform Console';

  @override
  String get consoleScaffoldBody =>
      'Platform console scaffold. Connect platform SSO, MFA, device binding and server-enforced operator scopes before exposing tenant or billing controls.';

  @override
  String get modulePending =>
      'This module is built by a later build prompt. Nothing on this screen is simulated data.';

  @override
  String get navigationMenu => 'Navigation';

  @override
  String get navSync => 'Sync';

  @override
  String get syncCentreTitle => 'Sync centre';

  @override
  String get syncCentreSubtitle =>
      'Nothing is lost. Every queued change and every conflict, in plain language.';

  @override
  String get syncQueued => 'Queued changes';

  @override
  String syncOldest(String age) {
    return 'Oldest $age';
  }

  @override
  String get syncLastSync => 'Last sync';

  @override
  String get syncNever => 'Not yet';

  @override
  String get syncConflicts => 'Conflicts';

  @override
  String get syncNeedsPerson => 'Needs a person';

  @override
  String get syncDeviceLease => 'Device lease';

  @override
  String get syncLeaseValid => 'Valid';

  @override
  String get syncLeaseExpiring => 'Renews soon';

  @override
  String get syncLeaseReadOnly => 'Read only';

  @override
  String get syncLeaseExpired => 'Expired';

  @override
  String syncLeaseRenewsIn(String age) {
    return 'Renews in $age';
  }

  @override
  String get syncCloudReachable => 'Cloud reachable';

  @override
  String get syncOfflineTitle => 'No internet';

  @override
  String get syncOfflineBody =>
      'Attendance, fee collection, gate scans and marks still work on this device. They are saved here and sent when the connection returns.';

  @override
  String get syncReadOnlyTitle => 'Read only';

  @override
  String get syncReadOnlyBody =>
      'The device lease is out of date. You can read and export, but new privileged changes are held.';

  @override
  String get syncReviewNeeded => 'Review needed';

  @override
  String get syncThisDevice => 'This device';

  @override
  String get syncCloud => 'Cloud';

  @override
  String get syncNewOperationNote =>
      'Your choice is saved as a new change. The old record is never edited.';

  @override
  String get syncKeepLocal => 'Keep this device\'s version';

  @override
  String get syncKeepServer => 'Keep the cloud version';

  @override
  String get syncOutboxTitle => 'Outbox';

  @override
  String get syncEntryStateQueued => 'Queued';

  @override
  String get syncEntryStateSending => 'Sending';

  @override
  String get syncEntryStateRejected => 'Rejected';

  @override
  String get syncEntryStateConflict => 'Conflict';

  @override
  String get syncEmptyTitle => 'All changes are in';

  @override
  String get syncEmptyBody =>
      'There is nothing waiting to sync and no conflict to review.';

  @override
  String get syncErrorBody =>
      'The sync centre could not be read. Your saved changes are still safe on this device.';

  @override
  String get syncResolved => 'Saved as a new change.';

  @override
  String get syncResolveFailed => 'The choice could not be saved. Try again.';

  @override
  String get syncDeniedBody =>
      'Ask your administrator for a role that can review sync.';

  @override
  String get syncJustNow => 'just now';

  @override
  String syncMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes ago',
      one: '1 minute ago',
    );
    return '$_temp0';
  }

  @override
  String syncHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours ago',
      one: '1 hour ago',
    );
    return '$_temp0';
  }

  @override
  String syncDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
      one: '1 day ago',
    );
    return '$_temp0';
  }

  @override
  String syncAttemptCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count attempts',
      one: '1 attempt',
    );
    return '$_temp0';
  }

  @override
  String get navLateEntries => 'Late entries';

  @override
  String get lateEntriesTitle => 'Late entries';

  @override
  String get lateEntriesSubtitle =>
      'Records entered after an outage. The real time and the entry time are both shown.';

  @override
  String get lateEntriesEmptyTitle => 'No late entries';

  @override
  String get lateEntriesEmptyBody =>
      'When staff enter a record after an outage, it appears here with its evidence.';

  @override
  String get lateEntriesErrorTitle => 'The late entries did not load';

  @override
  String get lateEntriesErrorBody =>
      'The local outbox could not be read. Your saved work is still safe on this device.';

  @override
  String get lateEntriesRetry => 'Try again';

  @override
  String get lateEntriesOriginalTime => 'Original time';

  @override
  String get lateEntriesEnteredTime => 'Entered time';

  @override
  String get lateEntriesEnteredBy => 'Entered by';

  @override
  String get printAuditTitle => 'Print audit';

  @override
  String get printAuditSubtitle =>
      'The numbers this device spent and the pages it queued. The list only reads; nothing here changes a receipt.';

  @override
  String get printAuditEmptyTitle => 'No print activity yet';

  @override
  String get printAuditEmptyBody =>
      'When this device issues a receipt number or prints a page, the record appears here.';

  @override
  String get printAuditErrorTitle => 'The print audit did not load';

  @override
  String get printAuditErrorBody =>
      'The local print records could not be read. Your saved receipts are still safe on this device.';

  @override
  String get printAuditRetry => 'Try again';

  @override
  String get printAuditNumberIssued => 'Number issued';

  @override
  String get printAuditQueued => 'Waiting';

  @override
  String get printAuditPrinted => 'Printed';

  @override
  String get printAuditFailed => 'Failed';

  @override
  String get printAuditNumber => 'No.';

  @override
  String get printAuditOpen => 'Print audit';

  @override
  String printAuditAttempts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count attempts',
      one: '1 attempt',
    );
    return '$_temp0';
  }

  @override
  String get actionClose => 'Close';

  @override
  String get reversalsTitle => 'Reversals';

  @override
  String get reversalsSubtitle =>
      'Each reversal is a separate entry. The original receipt is never changed and stays open beside it.';

  @override
  String get reversalsEmptyTitle => 'No reversals yet';

  @override
  String get reversalsEmptyBody =>
      'When a receipt is reversed, the entry appears here with a link to the original receipt.';

  @override
  String get reversalsErrorTitle => 'The reversals did not load';

  @override
  String get reversalsErrorBody =>
      'The local ledger could not be read. Your saved receipts are still safe.';

  @override
  String reversalsApprovedBy(String name) {
    return 'Approved by $name';
  }

  @override
  String reversalsOriginalReceipt(String reference) {
    return 'Original receipt $reference';
  }

  @override
  String reversalsOriginalTitle(String reference) {
    return 'Receipt $reference';
  }

  @override
  String get reversalsOriginalMissing =>
      'The original receipt is not on this device, but the reversal is still on record. Ask the accountant for the printed copy.';

  @override
  String reversalsAdvanceKept(String amount) {
    return 'Advance kept: $amount';
  }

  @override
  String reversalsUnchanged(String time) {
    return 'Saved $time. This receipt is unchanged; the reversal is a new entry.';
  }

  @override
  String get navCash => 'Cash close';

  @override
  String get cashTitle => 'Close the cash day';

  @override
  String get cashSubtitle =>
      'Open your counter, check the cash the ledger links to it, then close the day.';

  @override
  String get cashOpenHeading => 'Open a counter';

  @override
  String get cashCounter => 'Counter code';

  @override
  String get cashCounterRequired => 'Enter the counter code.';

  @override
  String get cashOpeningFloat => 'Opening float';

  @override
  String get cashOpenDay => 'Open the day';

  @override
  String get cashOpening => 'Opening…';

  @override
  String get cashLedgerCash => 'Cash in the ledger';

  @override
  String get cashUnlinked => 'Cash with no day';

  @override
  String get cashUnlinkedHelp =>
      'Cash taken on this date that no cash day owns. Resolve it before the close.';

  @override
  String get cashExpenses => 'Expenses paid from the drawer';

  @override
  String get cashCloseDay => 'Close the day';

  @override
  String get cashClosing => 'Closing…';

  @override
  String get cashSlip => 'Slip';

  @override
  String get cashTotalHandover => 'Handed over';

  @override
  String get cashCodeTitle => 'Verification code';

  @override
  String get cashCodeOnce =>
      'This code shows once. Write it on the slip before you hand it over.';

  @override
  String get cashQueuedTitle => 'Waiting to send';

  @override
  String get cashQueuedEmpty => 'Nothing is waiting.';

  @override
  String get cashQueuedSaved =>
      'The server did not answer. The close is saved with its key and will send later.';

  @override
  String get cashQueuedSend => 'Send waiting items';

  @override
  String cashQueuedAttempts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count attempts',
      one: '1 attempt',
      zero: 'not sent yet',
    );
    return '$_temp0';
  }

  @override
  String get cashQueuedSent => 'The waiting items were sent.';

  @override
  String cashQueuedRemain(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items still wait.',
      one: '1 item still waits.',
    );
    return '$_temp0';
  }

  @override
  String get cashNotCollector =>
      'Only the cashier who opened the day can close it.';

  @override
  String get cashDayClosed => 'This cash day is already closed.';

  @override
  String get cashNotConfigured =>
      'The cash routes are not set up for this device.';

  @override
  String get cashErrorScope => 'The request is missing the branch or cashier.';

  @override
  String get cashErrorAmount =>
      'Enter an amount in rupees, for example 5000 or 5000.50.';

  @override
  String get cashErrorLoad => 'The cash records did not load.';

  @override
  String get cashRetry => 'Try again';

  @override
  String get cashInboxOpen => 'Handover inbox';

  @override
  String get cashInboxTitle => 'Handover inbox';

  @override
  String get cashInboxSubtitle =>
      'A second person counts each slip, gives a reason for any difference, and records the outcome.';

  @override
  String get cashInboxEmptyTitle => 'No slip is waiting';

  @override
  String get cashInboxEmptyBody =>
      'When a counter closes its day, the slip appears here for a count.';

  @override
  String get cashInboxExpected => 'Expected';

  @override
  String get cashInboxCounted => 'Counted cash';

  @override
  String get cashInboxReason => 'Reason for the difference';

  @override
  String get cashInboxOutcomeDispute => 'Dispute this count';

  @override
  String get cashInboxClosedBy => 'Closed by';

  @override
  String get cashInboxSubmit => 'Save count';

  @override
  String get cashInboxCancel => 'Cancel';

  @override
  String get cashInboxReceived => 'Count saved';

  @override
  String get cashInboxApprover => 'Approved by';

  @override
  String get cashInboxVariance => 'Difference';

  @override
  String get cashReceiverIsCloser =>
      'The person who closed the day cannot receive it.';

  @override
  String get cashReasonRequired => 'Write a short reason for the difference.';

  @override
  String get cashAlreadyReceived => 'This slip was already received.';

  @override
  String get cashReceiptRejected =>
      'The count broke a cash rule. Check the amounts and try again.';

  @override
  String get cashInboxCodeHelp =>
      'The code printed on the slip proves the paper is in hand.';

  @override
  String get cashReopen => 'Reopen the day';

  @override
  String get cashReopenTitle => 'Reopen this cash day?';

  @override
  String get cashReopenBody =>
      'The day returns to open and the old slip is superseded. The reason goes into the audit record.';

  @override
  String get cashReopenReason => 'Reason for reopening';

  @override
  String get cashReopenConfirm => 'Reopen';

  @override
  String get cashReopenDone =>
      'The day is open again. Correct it and close it again.';

  @override
  String get cashReopenNotAllowed =>
      'Only a closed or disputed day can be reopened.';

  @override
  String get cashVerifyTitle => 'Check a printed slip';

  @override
  String get cashVerifySlipNo => 'Slip number';

  @override
  String get cashVerifyCode => 'Verification code';

  @override
  String get cashVerifyAction => 'Check the code';

  @override
  String get cashVerifyValid => 'The code matches this slip.';

  @override
  String get cashVerifyInvalid => 'The code does not match this slip.';

  @override
  String get cashVerifyCodeRequired =>
      'Enter the slip number and the printed code.';

  @override
  String get cashExpenseTitle => 'Drawer expenses';

  @override
  String get cashExpenseNoCategory =>
      'This branch has no expense category. Ask the office to add one.';

  @override
  String get cashExpenseCategory => 'Category';

  @override
  String cashExpenseCap(String amount) {
    return 'cap $amount';
  }

  @override
  String get cashExpenseAmount => 'Amount';

  @override
  String get cashExpenseNote => 'Note (optional)';

  @override
  String get cashExpenseAdd => 'Add expense';

  @override
  String get cashExpenseAdded => 'Expense added.';

  @override
  String get cashExpenseRecorded => 'Recorded, no approval needed.';

  @override
  String get cashExpenseAwaiting =>
      'Waits for approval. It does not reduce the handover yet.';

  @override
  String get cashExpenseApproved => 'Approved.';

  @override
  String get cashExpenseRejected =>
      'Rejected. It does not reduce the handover.';

  @override
  String get cashExpenseApprove => 'Approve';

  @override
  String get cashExpenseReject => 'Reject';

  @override
  String get cashExpenseDecisionReason => 'Reason for the decision';

  @override
  String get cashExpenseDecisionReasonRequired =>
      'A rejection needs a short reason.';

  @override
  String get cashExpensePendingClose =>
      'An expense still waits for approval. Approve or reject it before the close.';

  @override
  String get cashExpenseCategoryInvalid =>
      'That expense category is not active in this branch.';

  @override
  String get cashExpensePhotoRequired => 'This expense category needs a photo.';

  @override
  String get cashExpenseSelfDecision =>
      'The person who entered the expense cannot approve or reject it.';

  @override
  String get cashExpenseAlreadyDecided =>
      'This expense already has a different decision.';

  @override
  String get cashExpenseLoadFailed => 'The expense categories did not load.';

  @override
  String get cashExpensePhotoTake => 'Take a photo';

  @override
  String get cashExpensePhotoRetake => 'Take another photo';

  @override
  String get cashExpensePhotoReady => 'A photo is ready to send.';

  @override
  String get cashExpensePhotoNeeded =>
      'This category needs a photo. Take one before you add the expense.';

  @override
  String get cashExpensePhotoAttached => 'Photo ready.';

  @override
  String get cashExpensePhotoInvalid =>
      'The photo was refused. Use a JPEG, PNG or WebP image under 5 MB.';

  @override
  String get cashReopenApprover => 'Approver';

  @override
  String get cashReopenApproverHelp =>
      'Pick an active staff member of this branch. The same person cannot reopen and approve.';

  @override
  String get cashReopenApproverRequired => 'Choose a second person.';

  @override
  String get cashReopenNoApprover =>
      'No active staff member is available to approve. Ask the office to add one.';

  @override
  String get cashReopenDualRequired =>
      'A second, different person must approve this reopen.';

  @override
  String get cashApprovalsOpen => 'Approvals';

  @override
  String get cashApprovalsTitle => 'Expense approvals';

  @override
  String get cashApprovalsSubtitle =>
      'Above-limit drawer expenses that wait for a second person across this branch.';

  @override
  String get cashApprovalsEmptyTitle => 'No expense waits';

  @override
  String get cashApprovalsEmptyBody =>
      'An above-limit expense appears here for a second person to approve or reject.';

  @override
  String get cashApprovalsEnteredBy => 'Entered by';

  @override
  String get cashHistoryOpen => 'Cash history';

  @override
  String get cashHistoryTitle => 'Cash day history';

  @override
  String get cashHistorySubtitle =>
      'Closed and disputed days with their variances and receipt approvers. This list never changes a day.';

  @override
  String get cashHistoryEmptyTitle => 'No closed day yet';

  @override
  String get cashHistoryEmptyBody =>
      'When a day closes, it appears here with its count and approver.';

  @override
  String get cashHistoryTotal => 'Handed over';

  @override
  String get cashHistoryCounted => 'Counted';

  @override
  String get cashHistoryVariance => 'Difference';

  @override
  String get cashHistoryApprover => 'Approved by';

  @override
  String get cashHistoryNoReceipt => 'not counted yet';

  @override
  String get cashToHandOver => 'To hand over';

  @override
  String get cashExpenseQueuedBeforeClose =>
      'Queued expenses send first, then the day close. The close is saved in the waiting list.';

  @override
  String get cashHistoryAccepted => 'Accepted';

  @override
  String get cashHistoryWithVariance => 'Accepted with a difference';

  @override
  String get cashHistoryDisputed => 'Disputed';

  @override
  String get cashPhotoView => 'View photo';

  @override
  String get cashPhotoTitle => 'Expense photo';

  @override
  String get cashPhotoLoadFailed => 'The photo did not load.';

  @override
  String get cashPhotoClose => 'Close';

  @override
  String get cashHistoryExpenses => 'Expenses';

  @override
  String get cashHistoryHideExpenses => 'Hide expenses';

  @override
  String get cashHistoryNoExpenses => 'No expense on this day.';

  @override
  String get cashHistoryExpensesFailed => 'The expenses did not load.';

  @override
  String get cashExpenseQueued =>
      'The server did not answer. The expense and its photo are saved on this device and will send later.';

  @override
  String get cashExpenseQueueTitle => 'Expenses waiting to send';

  @override
  String get cashExpenseQueueFull =>
      'The offline expense list is full. Send the waiting expenses first.';

  @override
  String get cashExpensePhotoTooLarge =>
      'This photo is too large to keep on this device. Add the expense when the connection returns.';

  @override
  String get cashIncomplete => 'Incomplete';

  @override
  String get cashExpensesNotLoaded =>
      'The expenses did not load. The hand-over figure is incomplete.';

  @override
  String get navAdmissions => 'Admissions';

  @override
  String get admissionsTitle => 'Admissions';

  @override
  String get admissionsSubtitle =>
      'Enquiries, stages, merit, fees quotes and admission packs.';

  @override
  String get admissionsTabInbox => 'Inbox';

  @override
  String get admissionsTabPipeline => 'Pipeline';

  @override
  String get admissionsTabMerit => 'Merit';

  @override
  String get admissionsNewEnquiry => 'New enquiry';

  @override
  String get admissionsSearchHint => 'Search child, reference or phone';

  @override
  String get admissionsEmptyTitle => 'No enquiries yet';

  @override
  String get admissionsEmptyBody =>
      'Enquiries captured at the desk appear here.';

  @override
  String get admissionsErrorTitle => 'Admissions did not load';

  @override
  String get admissionsRetry => 'Retry';

  @override
  String get admissionsOfflinePending => 'Waiting to send';

  @override
  String get admissionsSendWaiting => 'Send waiting';

  @override
  String get admissionsSaved => 'Enquiry saved';

  @override
  String get admissionsSavedOffline =>
      'Saved on this device. It will send when the connection returns.';

  @override
  String get admissionsOfflineReadOnly =>
      'Showing the last loaded list. Changes need a connection.';

  @override
  String get admissionsNoWrite => 'Read-only access';

  @override
  String get admissionsDetail => 'Enquiry';

  @override
  String get admissionsHistory => 'Stage history';

  @override
  String get admissionsChangeStage => 'Change stage';

  @override
  String get admissionsReasonLabel => 'Reason';

  @override
  String get admissionsReasonRequired =>
      'Add a reason before changing the stage.';

  @override
  String get admissionsAdvance => 'Move to';

  @override
  String get admissionsQuoteTitle => 'Fees quote';

  @override
  String get admissionsQuoteClass => 'Class';

  @override
  String get admissionsQuoteSibling => 'Sibling discount (10%)';

  @override
  String get admissionsQuoteScholarship => 'Scholarship %';

  @override
  String get admissionsQuoteGet => 'Get quote';

  @override
  String get admissionsQuoteMonthly => 'Monthly';

  @override
  String get admissionsQuoteOneTime => 'One-time';

  @override
  String get admissionsQuoteDiscount => 'Discount';

  @override
  String get admissionsQuoteWhatsApp => 'WhatsApp message';

  @override
  String get admissionsQuoteCopy => 'Copy message';

  @override
  String get admissionsQuoteCopied => 'WhatsApp message copied';

  @override
  String get admissionsQuoteOfflineCached =>
      'Offline. Showing the last quote for this class.';

  @override
  String get admissionsPackTitle => 'Admission pack';

  @override
  String get admissionsPackOpen => 'View admission pack';

  @override
  String get admissionsPackPrice => 'Form price';

  @override
  String get admissionsBooks => 'Books';

  @override
  String get admissionsUniforms => 'Uniforms';

  @override
  String get admissionsChecklist => 'Documents checklist';

  @override
  String get admissionsDeclaration => 'Declaration';

  @override
  String get admissionsPhoto => 'Student photo';

  @override
  String get admissionsPackOrder => 'Order';

  @override
  String get admissionsFamilyMatches => 'Matching families';

  @override
  String get admissionsFamilyNone =>
      'No existing family matches this phone or CNIC.';

  @override
  String get admissionsLinkFamily => 'Link this family';

  @override
  String get admissionsLinkedFamily => 'Linked to family';

  @override
  String get admissionsStartNewFamily => 'Create a new family';

  @override
  String get admissionsChildName => 'Child name';

  @override
  String get admissionsChildNameUrdu => 'Child name (Urdu)';

  @override
  String get admissionsGuardianName => 'Guardian name';

  @override
  String get admissionsPhone => 'Guardian phone (+92...)';

  @override
  String get admissionsCnic => 'Guardian CNIC (optional)';

  @override
  String get admissionsClass => 'Class';

  @override
  String get admissionsAcademicYear => 'Academic year';

  @override
  String get admissionsNotes => 'Notes (optional)';

  @override
  String get admissionsSource => 'Source';

  @override
  String get admissionsNext => 'Next';

  @override
  String get admissionsBack => 'Back';

  @override
  String get admissionsSubmit => 'Save enquiry';

  @override
  String get admissionsStepChild => 'Child';

  @override
  String get admissionsStepGuardian => 'Guardian';

  @override
  String get admissionsStepReview => 'Review';

  @override
  String get admissionsChildRequired => 'Enter the child name and class.';

  @override
  String get admissionsGuardianRequired => 'Enter the guardian name and phone.';

  @override
  String get admissionsDuplicatePhone =>
      'This phone is already used by an enquiry';

  @override
  String get admissionsDuplicatePhoneHelp =>
      'Open the existing enquiry or link its family to add a sibling.';

  @override
  String get admissionsScoresTitle => 'Scores';

  @override
  String get admissionsAddScore => 'Add score';

  @override
  String get admissionsScoreKind => 'Kind';

  @override
  String get admissionsScoreValue => 'Score (out of 100)';

  @override
  String get admissionsScoreTest => 'Test';

  @override
  String get admissionsScoreInterview => 'Interview';

  @override
  String get admissionsStageEnquiry => 'Enquiry';

  @override
  String get admissionsStageTest => 'Test';

  @override
  String get admissionsStageResult => 'Result';

  @override
  String get admissionsStageAdmission => 'Admission';

  @override
  String get admissionsStageFeePaid => 'Fee paid';

  @override
  String get admissionsStageLost => 'Lost';

  @override
  String get admissionsStageCount => 'In stage';

  @override
  String get admissionsMeritEmpty => 'No scores entered yet';

  @override
  String get admissionsFamilyShare => 'Family and guardian shared';

  @override
  String get admissionsReminders => 'Reminders';

  @override
  String get admissionsReminderOverdue => 'overdue';

  @override
  String get admissionsFollowUp => 'Follow-up';

  @override
  String get admissionsFollowUpColumn => 'Follow-up';

  @override
  String get admissionsSetFollowUp => 'Set follow-up';

  @override
  String get admissionsFollowUpNote => 'Follow-up note';

  @override
  String get admissionsFollowUpToday => 'Today';

  @override
  String get admissionsFollowUpTomorrow => 'Tomorrow';

  @override
  String get admissionsFollowUpClear => 'Clear follow-up';

  @override
  String get admissionsCall => 'Call';

  @override
  String get admissionsWhatsApp => 'WhatsApp';

  @override
  String get admissionsWhatsAppMessage =>
      'Hello, about the admission enquiry for';

  @override
  String get admissionsConvert => 'Convert to admission';

  @override
  String get admissionsConverted => 'Converted to admission';

  @override
  String get admissionsDragHint => 'Drag a card to the next stage';

  @override
  String get admissionsPrintPdf => 'Print / save PDF';

  @override
  String get admissionsPdfDone => 'PDF sent to the printer';

  @override
  String get admissionsPdfFailed => 'PDF failed';

  @override
  String get admissionsPackQr => 'Return tracking QR';

  @override
  String get admissionsQuoteUrduPdf => 'Urdu PDF';

  @override
  String get admissionsQuotePrintPdf => 'Print Urdu PDF';

  @override
  String get admissionsQuoteShareWhatsApp => 'Share on WhatsApp';

  @override
  String get admissionsSlaOverdue => 'SLA overdue';

  @override
  String get admissionsNoReminders => 'No follow-ups due';

  @override
  String get admissionsPrintPack => 'Print admission pack';

  @override
  String get admissionsPreviousSchool => 'Previous school';

  @override
  String get lifecycleTitle => 'Lifecycle, graduation and alumni';

  @override
  String get lifecycleCached =>
      'Showing the saved snapshot. It is not live; changes are queued on this device.';

  @override
  String lifecycleCachedFrom(String at) {
    return 'Showing the saved snapshot from $at. It is not live; changes are queued on this device.';
  }

  @override
  String get lifecycleReadOnly =>
      'Read-only: your role can view lifecycle records but not change them.';

  @override
  String get lifecycleConflict =>
      'A rule or conflict stopped that change. Review the record and try again.';

  @override
  String lifecycleQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes waiting to be sent.',
      one: '1 change waiting to be sent.',
    );
    return '$_temp0';
  }

  @override
  String get lifecycleNoticeQueued =>
      'Saved on this device. It will be sent in order when the connection returns.';

  @override
  String get lifecycleNoticeOffline =>
      'No connection. The change is kept in the outbox and will be sent later.';

  @override
  String get lifecycleNoticeStillOffline =>
      'Still no connection. The queued changes stay on this device.';

  @override
  String get lifecycleNoticeQueuedSent => 'Queued changes sent.';

  @override
  String get lifecycleRetry => 'Retry';

  @override
  String get lifecycleFlush => 'Send queued changes';

  @override
  String get lifecycleEmpty =>
      'No lifecycle records yet. Register a person to start.';

  @override
  String get lifecycleWindows => 'Windows';

  @override
  String lifecycleWindowsSummary(int grace, int undo) {
    return 'Grace window: $grace days. Undo window: $undo days.';
  }

  @override
  String get lifecycleGraceDays => 'Grace days';

  @override
  String get lifecycleUndoDays => 'Undo days';

  @override
  String get lifecycleSaveWindows => 'Save windows';

  @override
  String get lifecyclePeople => 'People lifecycle';

  @override
  String get lifecycleNoPeople => 'No people yet.';

  @override
  String get lifecycleCohort => 'Cohort';

  @override
  String get lifecycleEffective => 'Effective';

  @override
  String get lifecycleGraceUntil => 'Grace until';

  @override
  String get lifecycleLoginBanned => 'Login access banned.';

  @override
  String get lifecycleIdentifierRetired => 'Student identifier retired.';

  @override
  String get lifecycleParentAccessEnded => 'Parent access ended.';

  @override
  String get lifecycleClearance => 'Clearance';

  @override
  String get lifecycleDuesPending => 'dues pending';

  @override
  String get lifecycleHold => 'hold';

  @override
  String get lifecycleHistory => 'History';

  @override
  String get lifecycleRegisterPerson => 'Register person';

  @override
  String get lifecycleKind => 'Kind (student/staff)';

  @override
  String get lifecycleReference => 'Reference';

  @override
  String get lifecycleDuesOutstanding => 'Dues outstanding (minor)';

  @override
  String get lifecycleClearanceHold => 'Clearance hold';

  @override
  String get lifecycleRegister => 'Register';

  @override
  String get lifecycleApplyTransitionHeading => 'Apply transition or undo';

  @override
  String get lifecyclePersonId => 'Person id';

  @override
  String get lifecycleToState => 'To state';

  @override
  String get lifecycleEffectiveDate => 'Effective date (YYYY-MM-DD)';

  @override
  String get lifecycleReason => 'Reason';

  @override
  String get lifecycleApplyTransition => 'Apply transition';

  @override
  String get lifecycleTransitionId => 'Transition id';

  @override
  String get lifecycleUndoReason => 'Undo reason';

  @override
  String get lifecycleUndoTransition => 'Undo transition';

  @override
  String get lifecycleSettingsSaved => 'Windows saved.';

  @override
  String get lifecyclePersonRegistered => 'Person registered.';

  @override
  String get lifecycleTransitionApplied =>
      'Transition applied. Its history entry is kept.';

  @override
  String get lifecycleTransitionUndone =>
      'Transition undone; a correction entry was appended.';

  @override
  String get lifecycleGraduation => 'Graduation';

  @override
  String get lifecyclePreviewDryRun => 'Preview dry run';

  @override
  String get lifecycleDryRunSaved => 'Dry run saved. Nothing was changed.';

  @override
  String lifecycleDryRunResult(String id, int ready, int blocked) {
    return 'Dry run $id: $ready ready, $blocked blocked.';
  }

  @override
  String get lifecycleDryRunId => 'Dry run id';

  @override
  String get lifecycleCommitReason => 'Commit reason';

  @override
  String get lifecycleCommitGraduation => 'Commit graduation';

  @override
  String get lifecycleGraduationCommitted =>
      'Graduation committed. People are passed out and alumni invites were created.';

  @override
  String get lifecycleOverrideBy => 'Clearance override by (second person)';

  @override
  String get lifecycleOverrideReason => 'Override reason';

  @override
  String get lifecyclePeopleUnit => 'people';

  @override
  String get lifecycleUndoUntil => 'undo until';

  @override
  String get lifecycleClearanceOverride => 'clearance override';

  @override
  String get lifecycleGraduationRunId => 'Graduation run id';

  @override
  String get lifecycleUndoGraduation => 'Undo graduation';

  @override
  String get lifecycleGraduationUndone =>
      'Graduation undone inside its undo window.';

  @override
  String get lifecycleCertificates => 'Certificates';

  @override
  String get lifecycleNoCertificates => 'No certificates issued yet.';

  @override
  String get lifecycleDuplicate => 'DUPLICATE';

  @override
  String get lifecycleCertificateType => 'Type (leaving/character/graduation)';

  @override
  String get lifecycleDuplicateApprovedBy => 'Duplicate approved by';

  @override
  String get lifecycleDuplicateReason => 'Duplicate reason';

  @override
  String get lifecycleIssueCertificate => 'Issue certificate';

  @override
  String get lifecycleCertificateIssued =>
      'Certificate issued with a branch-unique serial.';

  @override
  String lifecycleVerifyToken(String token, String qr) {
    return 'Verify token (shown once): $token. QR: $qr';
  }

  @override
  String get lifecycleAlumni => 'Alumni and donations';

  @override
  String get lifecycleNoAlumni => 'No alumni records yet.';

  @override
  String get lifecycleAlumniId => 'Alumni id';

  @override
  String get lifecycleAmountMinor => 'Amount (minor)';

  @override
  String get lifecycleCurrency => 'Currency';

  @override
  String get lifecycleRecordDonation => 'Record donation';

  @override
  String get lifecycleDonationRecorded =>
      'Donation posted to the ledger with a receipt; fee totals exclude it.';

  @override
  String get lifecycleFeeTotalsExcluded => 'fee totals excluded';

  @override
  String get lifecycleJournal => 'journal';

  @override
  String get lifecycleRetentionRules => 'Retention rules';

  @override
  String get lifecycleNoRetention => 'No retention rules set yet.';

  @override
  String get lifecycleDays => 'days';

  @override
  String get lifecycleDataClass => 'Data class';

  @override
  String get lifecycleRetentionDays => 'Retention days';

  @override
  String get lifecycleSaveRetention => 'Save retention';

  @override
  String get lifecycleRetentionSaved => 'Retention rule saved.';

  @override
  String get lifecyclePurges => 'Retention purges';

  @override
  String get lifecycleNoPurges => 'No purge requests yet.';

  @override
  String get lifecycleScheduledFor => 'scheduled for';

  @override
  String get lifecycleExportOffered => 'export offered';

  @override
  String get lifecycleProof => 'proof';

  @override
  String get lifecycleApprovePurge => 'Approve purge';

  @override
  String get lifecyclePurgeApproved => 'Purge approved by a second person.';

  @override
  String get lifecycleExecutePurge => 'Execute purge';

  @override
  String get lifecyclePurgeExecuted =>
      'Purge executed with a recorded proof hash.';

  @override
  String get lifecycleExportBeforePurge => 'Export offered before purge';

  @override
  String get lifecycleSchedulePurge => 'Schedule purge';

  @override
  String get lifecyclePurgeScheduled =>
      'Purge scheduled. It needs a second-person approval and runs only when due.';

  @override
  String get lifecycleDenied =>
      'Permission denied: your role cannot view the lifecycle records.';

  @override
  String get lifecycleYes => 'Yes';

  @override
  String get lifecycleNo => 'No';

  @override
  String get lifecycleErrorOffline =>
      'This device cannot reach the server. Check the connection and try again.';

  @override
  String get lifecycleErrorPermission =>
      'Your role cannot do that in this branch.';

  @override
  String get lifecycleErrorConflict =>
      'The server refused the change because a rule was not met. Review the record and try again.';

  @override
  String get lifecycleErrorNotFound =>
      'The record was not found. Refresh and try again.';

  @override
  String get lifecycleErrorGeneric =>
      'The lifecycle request failed. Try again.';

  @override
  String get lifecycleKindStudent => 'Student';

  @override
  String get lifecycleKindStaff => 'Staff';

  @override
  String get lifecycleStateActive => 'Active';

  @override
  String get lifecycleStateGraduating => 'Graduating';

  @override
  String get lifecycleStatePassedOut => 'Passed out';

  @override
  String get lifecycleStateGrace => 'Grace';

  @override
  String get lifecycleStateDeactivated => 'Deactivated';

  @override
  String get lifecycleStateArchived => 'Archived';

  @override
  String get lifecycleStateVerificationOnly => 'Verification only';

  @override
  String get lifecycleStateWithdrawn => 'Withdrawn';

  @override
  String get lifecycleStateTransferred => 'Transferred';

  @override
  String get lifecycleGradStatusCommitted => 'Committed';

  @override
  String get lifecycleGradStatusUndone => 'Undone';

  @override
  String get lifecycleCertTypeLeaving => 'Leaving';

  @override
  String get lifecycleCertTypeCharacter => 'Character';

  @override
  String get lifecycleCertTypeGraduation => 'Graduation';

  @override
  String get lifecycleCertTypeBonafide => 'Bonafide';

  @override
  String get lifecycleCertTypeFeeClearance => 'Fee clearance';

  @override
  String get lifecycleCertTypeTransfer => 'Transfer';

  @override
  String get lifecycleCertStatusValid => 'Valid';

  @override
  String get lifecycleCertStatusRevoked => 'Revoked';

  @override
  String get lifecycleAlumniStatusInvited => 'Invited';

  @override
  String get lifecyclePurgeStatusScheduled => 'Scheduled';

  @override
  String get lifecyclePurgeStatusApproved => 'Approved';

  @override
  String get lifecyclePurgeStatusExecuted => 'Executed';

  @override
  String get lifecycleDataClassCertificates => 'Certificates';

  @override
  String get lifecycleDataClassGraduationPreviews => 'Graduation previews';

  @override
  String get lifecycleDataClassAlumniRecords => 'Alumni records';

  @override
  String get lifecycleCertificateRevoked =>
      'Certificate revoked. Public verification now shows revoked status.';

  @override
  String get lifecycleRevokeCertificate => 'Revoke certificate';

  @override
  String get lifecycleRevokeReason => 'Revocation reason';

  @override
  String lifecycleCertificateGaps(String serials) {
    return 'Certificate register is missing serials: $serials.';
  }

  @override
  String lifecycleCertificateDuplicates(String serials) {
    return 'Certificate register has duplicate serials: $serials.';
  }

  @override
  String get costTitle => 'Usage & cost';

  @override
  String get costMonth => 'Month (YYYY-MM)';

  @override
  String get costApply => 'Load statement';

  @override
  String get costBranch => 'Branch';

  @override
  String get costAllBranches => 'All branches';

  @override
  String get costStatement => 'Monthly cost statement';

  @override
  String get costTotal => 'Total';

  @override
  String get costActual => 'Actual';

  @override
  String get costEstimated => 'Estimated';

  @override
  String get costEstimateNote =>
      'Estimated values are app-side estimates, not provider invoices.';

  @override
  String get costUnallocated => 'Unallocated';

  @override
  String get costActiveStudents => 'Active students';

  @override
  String get costCostPerStudent => 'Cost per active student';

  @override
  String get costNoStudentCount => 'No active student count for this scope.';

  @override
  String get costEmpty => 'No cost lines or budgets for this month.';

  @override
  String get costLoadFailed => 'Could not load the cost statement. Try again.';

  @override
  String get costOffline =>
      'The cost center needs a live server connection. Reconnect and retry.';

  @override
  String get costDenied =>
      'A platform operator with cost permission is required.';

  @override
  String get costConflict =>
      'The budget changed on the server. Reload and try again.';

  @override
  String get costRetry => 'Retry';

  @override
  String get costRecheck => 'Recheck access';

  @override
  String get costMeterSaved => 'Meter event recorded.';

  @override
  String get costPoolSaved => 'Shared pool added.';

  @override
  String get costBudgetSaved => 'Budget saved.';

  @override
  String get costActiveSaved => 'Active student count saved.';

  @override
  String get costSaveFailed => 'Could not save. Try again.';

  @override
  String get costInvalidAmount => 'Enter a valid amount.';

  @override
  String get costInvalidQuantity => 'Enter a valid quantity.';

  @override
  String get costMissingField => 'Fill the required fields first.';

  @override
  String get costMeterForm => 'Record in-app meter event';

  @override
  String get costPoolForm => 'Add shared cost pool';

  @override
  String get costBudgetForm => 'Budget, caps and alerts';

  @override
  String get costActiveForm => 'Active student count';

  @override
  String get costCategory => 'Category';

  @override
  String get costProvider => 'Provider / source';

  @override
  String get costMetricKey => 'Metric key';

  @override
  String get costQuantity => 'Quantity';

  @override
  String get costUnit => 'Unit';

  @override
  String get costUnitRate => 'Unit rate';

  @override
  String get costCurrency => 'Currency';

  @override
  String get costClassification => 'Classification';

  @override
  String get costAllocationMethod => 'Allocation method';

  @override
  String get costInvoiceRef => 'Invoice reference';

  @override
  String get costReason => 'Reason';

  @override
  String get costRecordMeter => 'Record meter event';

  @override
  String get costPoolDescription => 'Description';

  @override
  String get costPoolTotal => 'Total amount';

  @override
  String get costBasisMetric => 'Usage-share basis metric';

  @override
  String get costRecordPool => 'Add shared pool';

  @override
  String get costBudgetSoft => 'Soft warning';

  @override
  String get costBudgetHard => 'Hard cap';

  @override
  String get costBudgetAuto => 'Auto-throttle costly channels';

  @override
  String get costBudgetSave => 'Save budget';

  @override
  String get costBudgetChannels => 'Channels to throttle';

  @override
  String get costActiveSave => 'Save active count';

  @override
  String get costNoBudgets => 'No budget set for this scope.';

  @override
  String get costLiveMeter => 'Live budget meter';

  @override
  String costBudgetSpent(String spent, String cap) {
    return 'Spent $spent of $cap';
  }

  @override
  String get costBudgetOkLevel => 'Within budget';

  @override
  String get costBudgetSoftLevel => 'Soft warning reached';

  @override
  String get costBudgetHardLevel => 'Hard cap reached';

  @override
  String costThrottled(String channels) {
    return 'Throttled channels: $channels';
  }

  @override
  String get costNoThrottle => 'No channel is throttled.';

  @override
  String get costAlerts => 'Alerts';

  @override
  String get costAlertSoft => 'Soft warning alert';

  @override
  String get costAlertHard => 'Hard cap alert';

  @override
  String costLineExplanationMeter(
    String provider,
    String quantity,
    String unit,
    String rate,
    String classification,
    String allocation,
  ) {
    return '$provider · $quantity $unit at $rate per $unit. $classification cost, $allocation.';
  }

  @override
  String costLineExplanationShared(
    String provider,
    String category,
    String basis,
    String classification,
  ) {
    return '$provider: shared $category cost. Allocated by $basis usage share. $classification.';
  }

  @override
  String costLineExplanationUnallocated(
    String provider,
    String category,
    String basis,
    String classification,
  ) {
    return '$provider: shared $category cost not allocated because no metered $basis usage was found or a rounding remainder stayed. $classification.';
  }

  @override
  String get costAllocationDirect => 'Direct';

  @override
  String get costAllocationUsageShare => 'Allocated by usage share';

  @override
  String get costAllocationUnallocated => 'Unallocated';

  @override
  String get costInvoiceNone => 'No invoice reference';

  @override
  String get costReconPending => 'Reconciliation pending';

  @override
  String get costReconReconciled => 'Reconciled';

  @override
  String get costReconVariance => 'Variance';

  @override
  String get costChannelSms => 'SMS';

  @override
  String get costChannelWhatsapp => 'WhatsApp';

  @override
  String get costChannelVoice => 'Voice';

  @override
  String get costChannelAi => 'AI / OCR';

  @override
  String get costChannelEmail => 'Email';

  @override
  String get costCategoryCloud => 'Cloud compute / database';

  @override
  String get costCategoryNetwork => 'Network';

  @override
  String get costCategoryStorage => 'Storage / backup';

  @override
  String get costCategorySync => 'Sync';

  @override
  String get costCategorySms => 'SMS';

  @override
  String get costCategoryWhatsapp => 'WhatsApp';

  @override
  String get costCategoryVoice => 'Voice';

  @override
  String get costCategoryAiOcr => 'AI / OCR';

  @override
  String get costCategoryEmail => 'Email';

  @override
  String get costCategoryPaymentFees => 'Payment provider fees';

  @override
  String get costCategoryHardware => 'Hardware / service';

  @override
  String get costCategoryOther => 'Other';

  @override
  String get costSourceMeter => 'Meter event';

  @override
  String get costSourceShared => 'Shared allocation';

  @override
  String get costSourceUnallocated => 'Unallocated share';

  @override
  String get multiBranchTitle => 'Multi-branch operations';

  @override
  String get multiBranchCached =>
      'Showing the saved snapshot. It is not live; changes are queued on this device.';

  @override
  String get multiBranchReadOnly =>
      'Read-only: your role can view the group but not change it.';

  @override
  String get multiBranchConflict =>
      'A rule or conflict stopped that change. Review the record and try again.';

  @override
  String multiBranchQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes waiting to be sent.',
      one: '1 change waiting to be sent.',
    );
    return '$_temp0';
  }

  @override
  String get multiBranchFlush => 'Send queued changes';

  @override
  String get multiBranchQueuedSent => 'Queued changes sent.';

  @override
  String get multiBranchStillOffline =>
      'Still offline. Queued changes stay on this device.';

  @override
  String get multiBranchNoticeOffline =>
      'This device is offline. The change is queued and will retry.';

  @override
  String get multiBranchRetry => 'Try again';

  @override
  String get multiBranchDenied =>
      'You do not have permission to view multi-branch operations.';

  @override
  String get multiBranchEmpty =>
      'No branch figures, transfers, inter-branch entries or group fee structures yet.';

  @override
  String get multiBranchErrorOffline =>
      'This device is offline and no saved snapshot is available. Reconnect and try again.';

  @override
  String get multiBranchErrorPermission =>
      'You do not have permission for this action.';

  @override
  String get multiBranchErrorNotFound => 'No matching record was found.';

  @override
  String get multiBranchErrorConflict =>
      'A rule or conflict stopped that change.';

  @override
  String get multiBranchErrorGeneric => 'The request could not be completed.';

  @override
  String get multiBranchDashboard => 'Group dashboard';

  @override
  String get multiBranchLiveTotals => 'Live totals (fresh branches only)';

  @override
  String multiBranchFreshBranches(int count) {
    return 'Fresh branches: $count';
  }

  @override
  String multiBranchStaleBranches(int count) {
    return 'Stale branches: $count';
  }

  @override
  String get multiBranchActiveStudents => 'Active students';

  @override
  String get multiBranchCollected => 'Fees collected';

  @override
  String get multiBranchPerStudent => 'Collected per student';

  @override
  String get multiBranchAttendance => 'Attendance';

  @override
  String get multiBranchExpenses => 'Expenses';

  @override
  String get multiBranchHealth => 'Health';

  @override
  String multiBranchRank(int rank) {
    return 'Rank $rank';
  }

  @override
  String get multiBranchStaleBadge => 'Stale';

  @override
  String multiBranchRiskStale(int hours) {
    return 'Stale: no sync for $hours hours';
  }

  @override
  String get multiBranchRiskLowCollection => 'Low collection';

  @override
  String get multiBranchRiskLowAttendance => 'Low attendance';

  @override
  String get multiBranchPendingApproval => 'Waiting for second approval';

  @override
  String get multiBranchBrief => 'Owner morning brief';

  @override
  String multiBranchBriefLine(String branch, String issue) {
    return '$branch: $issue';
  }

  @override
  String multiBranchFromTo(String from, String to) {
    return '$from to $to';
  }

  @override
  String get multiBranchNoBranches => 'No branch figures yet.';

  @override
  String get multiBranchRecordBranch => 'Record branch figures';

  @override
  String get multiBranchMinorUnits => 'Amounts are in minor units (paisa).';

  @override
  String get multiBranchBranchId => 'Branch ID';

  @override
  String get multiBranchBranchName => 'Branch name';

  @override
  String get multiBranchAsOfDate => 'As-of date (YYYY-MM-DD)';

  @override
  String get multiBranchFeeCollected => 'Fees collected (minor)';

  @override
  String get multiBranchFeeExpected => 'Fees expected (minor)';

  @override
  String get multiBranchAttendancePresent => 'Attendance present';

  @override
  String get multiBranchAttendanceTotal => 'Attendance total';

  @override
  String get multiBranchCashIn => 'Cash in (minor)';

  @override
  String get multiBranchSaveBranch => 'Save branch figures';

  @override
  String get multiBranchBranchSaved => 'Branch figures saved.';

  @override
  String get multiBranchTransfers => 'Student transfers';

  @override
  String get multiBranchNoTransfers => 'No student transfers yet.';

  @override
  String get multiBranchRequestTransfer => 'Request student transfer';

  @override
  String get multiBranchStudentId => 'Student ID';

  @override
  String get multiBranchStudentRef => 'Student reference';

  @override
  String get multiBranchFromBranch => 'From branch ID';

  @override
  String get multiBranchToBranch => 'To branch ID';

  @override
  String get multiBranchBalance => 'Carried balance (minor)';

  @override
  String get multiBranchReason => 'Reason';

  @override
  String get multiBranchSubmitTransfer => 'Request transfer';

  @override
  String get multiBranchTransferRequested =>
      'Transfer requested. It waits for a second approval.';

  @override
  String get multiBranchTransferApproved =>
      'Transfer approved. Paired ledger entries posted.';

  @override
  String get multiBranchApproveTransfer => 'Approve transfer';

  @override
  String get multiBranchReverseReason => 'Reversal reason';

  @override
  String get multiBranchReverseTransfer => 'Reverse transfer';

  @override
  String get multiBranchTransferReversed =>
      'Transfer reversed. Paired reversal entries posted.';

  @override
  String multiBranchReversibleUntil(String at) {
    return 'Reversible until $at';
  }

  @override
  String get multiBranchStatusPending => 'Pending';

  @override
  String get multiBranchStatusApproved => 'Approved';

  @override
  String get multiBranchStatusReversed => 'Reversed';

  @override
  String get multiBranchStatusPosted => 'Posted';

  @override
  String get multiBranchStatusDraft => 'Draft';

  @override
  String get multiBranchStatusPublished => 'Published';

  @override
  String get multiBranchHistory => 'History';

  @override
  String get multiBranchLedger => 'Inter-branch ledger';

  @override
  String get multiBranchNoInterBranch => 'No inter-branch entries yet.';

  @override
  String get multiBranchPostInterBranch => 'Post inter-branch entry';

  @override
  String get multiBranchAmount => 'Amount (minor)';

  @override
  String get multiBranchDescription => 'Description';

  @override
  String get multiBranchSubmitInterBranch => 'Request entry';

  @override
  String get multiBranchInterBranchRequested =>
      'Inter-branch entry requested. It waits for a second approval.';

  @override
  String get multiBranchInterBranchApproved =>
      'Inter-branch entry approved and posted.';

  @override
  String get multiBranchApproveInterBranch => 'Approve entry';

  @override
  String get multiBranchConsolidated => 'Consolidated books';

  @override
  String get multiBranchNetted => 'Netted balances';

  @override
  String get multiBranchNoNetted => 'No netted balances yet.';

  @override
  String get multiBranchEliminations => 'Inter-branch eliminations';

  @override
  String get multiBranchGroupNet => 'Group net (must be zero)';

  @override
  String get multiBranchNetPosition => 'Net position';

  @override
  String get multiBranchFeeStructures => 'Group fee structures';

  @override
  String get multiBranchNoFees => 'No group fee structures yet.';

  @override
  String get multiBranchCreateStructure => 'Create group fee structure';

  @override
  String get multiBranchStructureName => 'Structure name';

  @override
  String get multiBranchEffectiveFrom => 'Effective from (YYYY-MM-DD)';

  @override
  String get multiBranchHeadCode => 'Head code';

  @override
  String get multiBranchHeadLabel => 'Head label';

  @override
  String get multiBranchHeadAmount => 'Head amount (minor)';

  @override
  String get multiBranchHeadLocked => 'Lock this head (no branch override)';

  @override
  String get multiBranchPublishNow => 'Publish now';

  @override
  String get multiBranchCreateStructureAction => 'Create structure';

  @override
  String get multiBranchStructureCreated => 'Group fee structure created.';

  @override
  String get multiBranchPublishStructure => 'Publish';

  @override
  String get multiBranchStructurePublished => 'Group fee structure published.';

  @override
  String get multiBranchAddOverride => 'Add branch override';

  @override
  String get multiBranchOverrideBranch => 'Override branch ID';

  @override
  String get multiBranchOverrideAmount => 'Override amount (minor)';

  @override
  String get multiBranchOverrideSaved => 'Branch override saved.';

  @override
  String get multiBranchSaveOverride => 'Save override';

  @override
  String get multiBranchOverrideReason => 'Override reason';

  @override
  String multiBranchVersion(int version) {
    return 'Version $version';
  }

  @override
  String get multiBranchLockedHead => 'Locked';

  @override
  String get multiBranchOverrides => 'Overrides';

  @override
  String get navHostel => 'Hostel';

  @override
  String get hostelTitle => 'Hostel and boarding';

  @override
  String get hostelCached =>
      'Showing the saved snapshot. It is not live; changes are queued on this device.';

  @override
  String get hostelReadOnly =>
      'Read-only: your role can view the hostel but not change it.';

  @override
  String get hostelConflict =>
      'A rule or conflict stopped that change. Review the record and try again.';

  @override
  String hostelQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes waiting to be sent.',
      one: '1 change waiting to be sent.',
    );
    return '$_temp0';
  }

  @override
  String get hostelFlush => 'Send queued changes';

  @override
  String get hostelStillOffline =>
      'Still offline. Queued changes stay on this device.';

  @override
  String get hostelNoticeOffline =>
      'This device is offline. The change is queued and will retry.';

  @override
  String get hostelQueuedSent => 'Queued changes sent.';

  @override
  String get hostelRetry => 'Try again';

  @override
  String get hostelDenied =>
      'You do not have permission to view hostel operations.';

  @override
  String get hostelEmpty => 'No rooms, residents, roll calls or passes yet.';

  @override
  String get hostelErrorOffline =>
      'This device is offline and no saved snapshot is available. Reconnect and try again.';

  @override
  String get hostelErrorPermission =>
      'You do not have permission for this action.';

  @override
  String get hostelErrorNotFound => 'No matching record was found.';

  @override
  String get hostelErrorConflict => 'A rule or conflict stopped that change.';

  @override
  String get hostelErrorGeneric => 'The request could not be completed.';

  @override
  String get hostelRooms => 'Rooms and beds';

  @override
  String get hostelNoRooms => 'No hostel rooms yet.';

  @override
  String get hostelRoomId => 'Room ID (edit only)';

  @override
  String get hostelRoomName => 'Room name';

  @override
  String get hostelCapacity => 'Capacity';

  @override
  String get hostelWarden => 'Warden';

  @override
  String get hostelWing => 'Wing';

  @override
  String get hostelRoomActive => 'Room is active';

  @override
  String get hostelSaveRoom => 'Save room';

  @override
  String get hostelRoomSaved => 'Room saved.';

  @override
  String hostelOccupied(int count, int capacity) {
    return 'Occupied $count of $capacity';
  }

  @override
  String get hostelResidents => 'Residents';

  @override
  String get hostelNoResidents => 'No residents yet.';

  @override
  String get hostelStudentId => 'Student ID';

  @override
  String get hostelStudentReference => 'Student reference';

  @override
  String get hostelRoomIdField => 'Room ID';

  @override
  String get hostelBedCode => 'Bed code';

  @override
  String get hostelGuardianRef => 'Guardian reference';

  @override
  String get hostelReason => 'Reason';

  @override
  String get hostelSaveResident => 'Save allocation';

  @override
  String get hostelResidentSaved => 'Allocation saved.';

  @override
  String get hostelTransfer => 'Transfer';

  @override
  String get hostelHistory => 'History';

  @override
  String get hostelStatusActive => 'Active';

  @override
  String get hostelStatusOnLeave => 'On leave';

  @override
  String get hostelStatusCheckedOut => 'Checked out';

  @override
  String get hostelRollCalls => 'Night roll call and lights-out';

  @override
  String get hostelNoRollCalls => 'No roll-call records yet.';

  @override
  String get hostelRollDate => 'Roll-call date (YYYY-MM-DD)';

  @override
  String get hostelSession => 'Session';

  @override
  String get hostelSessionEvening => 'Evening';

  @override
  String get hostelSessionNight => 'Night';

  @override
  String get hostelResidentId => 'Resident ID';

  @override
  String get hostelRollStatus => 'Roll status';

  @override
  String get hostelRollPresent => 'Present';

  @override
  String get hostelRollAbsent => 'Absent';

  @override
  String get hostelRollOnLeave => 'On leave';

  @override
  String get hostelLightsOut => 'Lights-out time (HH:MM)';

  @override
  String get hostelNote => 'Note';

  @override
  String get hostelRecordRollCall => 'Record roll call';

  @override
  String get hostelRollSaved => 'Roll call recorded.';

  @override
  String get hostelAlerts => 'Guardian alerts';

  @override
  String get hostelNoAlerts => 'No guardian alerts yet.';

  @override
  String hostelAlertBody(String reference, String message) {
    return '$reference: $message';
  }

  @override
  String get hostelPasses => 'Leave-out and visitor passes';

  @override
  String get hostelNoPasses => 'No passes yet.';

  @override
  String get hostelPassType => 'Pass type';

  @override
  String get hostelPassLeave => 'Leave-out';

  @override
  String get hostelPassVisitor => 'Visitor';

  @override
  String get hostelFromDate => 'From date (YYYY-MM-DD)';

  @override
  String get hostelToDate => 'To date (YYYY-MM-DD)';

  @override
  String get hostelVisitorName => 'Visitor name';

  @override
  String get hostelVisitorContact => 'Visitor contact';

  @override
  String get hostelPurpose => 'Purpose';

  @override
  String get hostelRequestPass => 'Request pass';

  @override
  String get hostelPassRequested => 'Pass requested.';

  @override
  String hostelPassCode(String code) {
    return 'Pass code $code — keep it safe; shown once.';
  }

  @override
  String get hostelApprovePass => 'Guardian approve';

  @override
  String get hostelExitPass => 'Check out';

  @override
  String get hostelReturnPass => 'Record return';

  @override
  String get hostelVisitorCheckin => 'Visitor check in';

  @override
  String get hostelVisitorCheckout => 'Visitor check out';

  @override
  String get hostelPassApproved => 'Pass approved.';

  @override
  String get hostelPassExited => 'Leave checkout recorded.';

  @override
  String get hostelPassReturned => 'Return recorded.';

  @override
  String get hostelVisitorIn => 'Visitor checked in.';

  @override
  String get hostelVisitorOut => 'Visitor checked out.';

  @override
  String get hostelPassCodeField => 'Visitor OTP code';

  @override
  String get hostelPassStatusPendingGuardian => 'Pending guardian';

  @override
  String get hostelPassStatusApproved => 'Approved';

  @override
  String get hostelPassStatusCheckedOut => 'Checked out';

  @override
  String get hostelPassStatusReturned => 'Returned';

  @override
  String get hostelPassStatusPending => 'Pending';

  @override
  String get hostelPassStatusCheckedIn => 'Checked in';

  @override
  String get hostelPassStatusVisitorOut => 'Checked out';

  @override
  String get hostelLateReturn => 'Late return';

  @override
  String get hostelMovements => 'Movement log';

  @override
  String get hostelNoMovements => 'No movements yet.';

  @override
  String get hostelMoveLeaveExit => 'Leave exit';

  @override
  String get hostelMoveLeaveReturn => 'Leave return';

  @override
  String get hostelMoveVisitorIn => 'Visitor in';

  @override
  String get hostelMoveVisitorOut => 'Visitor out';

  @override
  String get hostelMoveBedTransfer => 'Bed transfer';

  @override
  String get hostelMoveBedAllocation => 'Bed allocation';

  @override
  String get navGoLive => 'Go-live';

  @override
  String get goLiveTitle => 'Go-live readiness and parallel run';

  @override
  String get goLiveCached =>
      'Showing the saved snapshot. It is not live; changes are queued on this device.';

  @override
  String get goLiveReadOnly =>
      'Read-only: your role can view go-live records but not change them.';

  @override
  String get goLiveConflict =>
      'A rule or conflict stopped that change. Review the record and try again.';

  @override
  String goLiveQueued(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes waiting to be sent.',
      one: '1 change waiting to be sent.',
    );
    return '$_temp0';
  }

  @override
  String get goLiveFlush => 'Send queued changes';

  @override
  String get goLiveStillOffline =>
      'Still offline. Queued changes stay on this device.';

  @override
  String get goLiveNoticeOffline =>
      'This device is offline. The change is queued and will retry.';

  @override
  String get goLiveQueuedSent => 'Queued changes sent.';

  @override
  String get goLiveRetry => 'Try again';

  @override
  String get goLiveDenied =>
      'You do not have permission to view go-live records.';

  @override
  String get goLiveEmpty =>
      'No gates, sign-off or parallel-run days recorded yet.';

  @override
  String get goLiveErrorOffline =>
      'This device is offline and no saved snapshot is available. Reconnect and try again.';

  @override
  String get goLiveErrorPermission =>
      'You do not have permission for this action.';

  @override
  String get goLiveErrorNotFound => 'No matching record was found.';

  @override
  String get goLiveErrorConflict => 'A rule or conflict stopped that change.';

  @override
  String get goLiveErrorGeneric => 'The request could not be completed.';

  @override
  String get goLiveGates => 'Readiness gates';

  @override
  String get goLiveGateKey => 'Gate';

  @override
  String get goLiveGateStatus => 'Status';

  @override
  String get goLiveGateOwner => 'Gate owner';

  @override
  String get goLiveGateEvidence => 'Evidence';

  @override
  String get goLiveGateWaiverReason => 'Waiver reason';

  @override
  String get goLiveGateData => 'Data';

  @override
  String get goLiveGateTraining => 'Training';

  @override
  String get goLiveGateHardware => 'Hardware';

  @override
  String get goLiveGateBackups => 'Backups';

  @override
  String get goLiveGateApprovals => 'Approvals';

  @override
  String get goLiveGatePending => 'Pending';

  @override
  String get goLiveGateGreen => 'Green';

  @override
  String get goLiveGateWaived => 'Waived';

  @override
  String get goLiveSaveGate => 'Save gate';

  @override
  String get goLiveGateSaved => 'Gate saved.';

  @override
  String goLiveOwnerLine(Object owner) {
    return 'Owner: $owner';
  }

  @override
  String goLiveEvidenceLine(Object evidence) {
    return 'Evidence: $evidence';
  }

  @override
  String goLiveWaiverLine(Object reason) {
    return 'Waived: $reason';
  }

  @override
  String get goLiveGateOwnerRequired => 'Gate owner is required.';

  @override
  String get goLiveGateEvidenceRequired =>
      'Evidence is required for a green gate.';

  @override
  String get goLiveGateWaiverRequired =>
      'A reason is required to waive a gate.';

  @override
  String get goLiveSignoff => 'Owner sign-off and rollback plan';

  @override
  String get goLiveOwnerName => 'Owner name';

  @override
  String get goLiveRollbackPlan => 'Rollback plan';

  @override
  String get goLiveSignoffNote => 'Sign-off note';

  @override
  String get goLiveSignOff => 'Record sign-off';

  @override
  String get goLiveSignoffSaved => 'Sign-off recorded.';

  @override
  String get goLiveSignoffMissing => 'Not signed off yet.';

  @override
  String goLiveSignedOffBy(Object at, Object by) {
    return 'Signed off by $by at $at';
  }

  @override
  String goLiveOwnerNameLine(Object owner) {
    return 'Owner: $owner';
  }

  @override
  String get goLiveSignoffRequired =>
      'Owner name and rollback plan are required.';

  @override
  String get goLiveStatus => 'Go-live status';

  @override
  String get goLiveStatusNotReady => 'Not ready';

  @override
  String get goLiveStatusReady => 'Ready for cut-over';

  @override
  String get goLiveStatusLive => 'Live';

  @override
  String get goLiveBlockers => 'Blockers';

  @override
  String get goLiveNoBlockers =>
      'No blockers. All gates are green or waived, readiness is complete, and sign-off and rollback plan are recorded.';

  @override
  String goLiveBlockerGate(Object gate) {
    return 'Gate not ready: $gate';
  }

  @override
  String get goLiveBlockerSignoff => 'Owner sign-off is missing.';

  @override
  String get goLiveBlockerRollback => 'Rollback plan is missing.';

  @override
  String get goLiveCutoverNote => 'Cut-over note';

  @override
  String get goLiveCutover => 'Record go-live';

  @override
  String get goLiveCutoverSaved => 'Go-live recorded.';

  @override
  String goLiveLiveBy(Object at, Object by) {
    return 'Live by $by at $at';
  }

  @override
  String get goLiveParallelDays => 'Parallel-run daily comparison';

  @override
  String get goLiveNoParallelDays => 'No parallel-run days recorded yet.';

  @override
  String get goLiveDayDate => 'Date (YYYY-MM-DD)';

  @override
  String get goLiveSourceLabel => 'Register name';

  @override
  String get goLiveDayNote => 'Day note';

  @override
  String get goLiveMetricKey => 'Metric key';

  @override
  String get goLiveMetricLabel => 'Metric label';

  @override
  String get goLiveRegisterValue => 'Register value';

  @override
  String get goLiveSystemValue => 'CampusCore value';

  @override
  String get goLiveAddMetric => 'Add metric';

  @override
  String get goLiveRemoveMetric => 'Remove';

  @override
  String goLiveMetricsReady(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count metrics ready to record.',
      one: '1 metric ready to record.',
    );
    return '$_temp0';
  }

  @override
  String get goLiveMetricsEmpty =>
      'Add at least one metric before recording the day.';

  @override
  String get goLiveDayFieldsError =>
      'Date, register name and at least one metric are required.';

  @override
  String get goLiveMetricFieldsError => 'Metric key and label are required.';

  @override
  String get goLiveMetricValuesError =>
      'Enter whole numbers of zero or more for the values.';

  @override
  String get goLiveMetricDuplicate => 'That metric key is already in this day.';

  @override
  String get goLiveMetricAdded => 'Metric added.';

  @override
  String get goLiveRecordDay => 'Record day';

  @override
  String get goLiveDaySaved => 'Parallel-run day recorded.';

  @override
  String goLiveDayLine(Object date, Object source) {
    return '$date · $source';
  }

  @override
  String get goLiveDayMatched => 'All metrics matched.';

  @override
  String goLiveDayVariance(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count differences found.',
      one: '1 difference found.',
    );
    return '$_temp0';
  }

  @override
  String goLiveMetricLine(
    Object difference,
    Object label,
    Object register,
    Object system,
  ) {
    return '$label: register $register, CampusCore $system, difference $difference';
  }

  @override
  String get goLiveVariances => 'Open differences';

  @override
  String get goLiveNoVariances => 'No differences to explain.';

  @override
  String get goLiveVarianceOpen => 'Open';

  @override
  String get goLiveVarianceResolved => 'Resolved';

  @override
  String get goLiveVarianceExplanation => 'Explanation';

  @override
  String get goLiveResolveVariance => 'Save explanation';

  @override
  String get goLiveVarianceSaved => 'Explanation saved.';

  @override
  String get goLiveExplanationRequired => 'An explanation is required.';

  @override
  String goLiveVarianceResolvedLine(Object at, Object by) {
    return 'Explained by $by at $at';
  }

  @override
  String get navSetupReadiness => 'Setup readiness';

  @override
  String get setupTitle => 'Setup readiness';

  @override
  String setupReadinessPercent(Object percent) {
    return 'Setup readiness $percent%';
  }

  @override
  String setupNextStep(Object step) {
    return 'Next best step: $step';
  }

  @override
  String get setupComplete =>
      'All setup steps are resolved. Go-live can be approved.';

  @override
  String get setupEmpty =>
      'No setup steps are recorded yet. Start with campus.';

  @override
  String get setupReadOnly =>
      'You can view setup progress. A tenant admin can change the steps.';

  @override
  String get setupDenied =>
      'You do not have permission to view setup readiness.';

  @override
  String get setupCached =>
      'Showing the saved snapshot. Changes cannot load while offline.';

  @override
  String get setupErrorOffline =>
      'This device is offline and no saved snapshot is available. Reconnect and try again.';

  @override
  String get setupErrorPermission =>
      'You do not have permission for this action.';

  @override
  String get setupErrorNotFound => 'No matching record was found.';

  @override
  String get setupErrorConflict => 'A rule or conflict stopped that change.';

  @override
  String get setupErrorGeneric => 'The request could not be completed.';

  @override
  String get setupRetry => 'Try again';

  @override
  String get setupNote => 'Note (optional)';

  @override
  String get setupMarkDone => 'Mark done';

  @override
  String get setupSkip => 'Skip';

  @override
  String get setupReopen => 'Open again';

  @override
  String get setupSaved => 'Setup step saved.';

  @override
  String get setupSkipped => 'Setup step skipped.';

  @override
  String get setupReopened => 'Setup step opened again.';

  @override
  String get setupNoticeOffline =>
      'This device is offline. The step change is queued and will retry.';

  @override
  String setupQueued(Object count) {
    return 'Queued changes: $count';
  }

  @override
  String get setupFlush => 'Send queued changes';

  @override
  String get setupStillOffline =>
      'Still offline. Queued changes stay on this device.';

  @override
  String get setupQueuedSent => 'Queued setup changes sent.';

  @override
  String get setupStatusTodo => 'Open';

  @override
  String get setupStatusDone => 'Done';

  @override
  String get setupStatusSkipped => 'Skipped';

  @override
  String get setupStepCampus => 'Campus';

  @override
  String get setupStepClasses => 'Classes and sections';

  @override
  String get setupStepSubjects => 'Subjects';

  @override
  String get setupStepTeachers => 'Teachers';

  @override
  String get setupStepFeePlans => 'Fee plans';

  @override
  String get setupStepStudents => 'Students';

  @override
  String get setupStepIDCards => 'ID cards';

  @override
  String get setupStepAttendance => 'Attendance';

  @override
  String get setupStepCommunication => 'Communication';

  @override
  String setupDependsOn(Object steps) {
    return 'Needs: $steps';
  }

  @override
  String setupUnlocks(Object steps) {
    return 'Unlocks: $steps';
  }

  @override
  String setupUpdatedBy(Object actor, Object at) {
    return 'Marked by $actor at $at';
  }

  @override
  String get setupConfigTitle => 'Numbering, late fee and receipt header';

  @override
  String get setupNumberingTitle => 'Document numbering';

  @override
  String get setupNumberingAdmission => 'Admission number';

  @override
  String get setupNumberingReceipt => 'Receipt number';

  @override
  String get setupNumberingVoucher => 'Voucher number';

  @override
  String get setupNumberingPattern => 'Pattern';

  @override
  String get setupNumberingNext => 'Next number';

  @override
  String setupNumberingExample(String example) {
    return 'Live example: $example';
  }

  @override
  String setupNumberingHelp(String year, String seq) {
    return 'Use $year for the year and $seq for the number.';
  }

  @override
  String setupNumberingInvalid(String seq) {
    return 'Each pattern needs $seq once and no other braces.';
  }

  @override
  String get setupAdmissionNumberTooLong =>
      'Admission numbers must be 40 characters or fewer.';

  @override
  String get setupLateFeeTitle => 'Late-fee rule';

  @override
  String get setupLateFeeEnabled => 'Charge a late fee';

  @override
  String get setupLateFeeGrace => 'Grace days';

  @override
  String get setupLateFeeAmount => 'Fee amount (rupees)';

  @override
  String get setupLateFeeFrequency => 'How often';

  @override
  String get setupLateFeeOneTime => 'One time';

  @override
  String get setupLateFeeWeekly => 'Every week';

  @override
  String get setupLateFeeMonthly => 'Every month';

  @override
  String setupLateFeeSummary(int grace, String amount, String frequency) {
    return 'After $grace grace days: $amount $frequency';
  }

  @override
  String get setupLateFeeDisabled => 'Late fee is off.';

  @override
  String get setupReceiptHeaderTitle => 'Receipt header';

  @override
  String get setupReceiptNameLatin => 'School name (English)';

  @override
  String get setupReceiptNameUrdu => 'School name (Urdu)';

  @override
  String get setupReceiptAddress => 'Address';

  @override
  String get setupReceiptFooter => 'Footer';

  @override
  String get setupReceiptPreviewTitle => 'Live receipt header preview';

  @override
  String get setupReceiptPreviewPlaceholder => 'School name';

  @override
  String get setupReceiptPreviewReceipt => 'RECEIPT';

  @override
  String get setupConfigSave => 'Save setup details';

  @override
  String get setupConfigSaved =>
      'Numbering, late fee and receipt header saved.';

  @override
  String get setupConfigNoticeOffline =>
      'This device is offline. The configuration change is queued and will retry.';

  @override
  String get setupConfigInvalidAmount => 'Enter a valid fee amount in rupees.';

  @override
  String get setupConfigInvalidGrace =>
      'Grace days must be a whole number from 0 to 60.';

  @override
  String get setupConfigInvalidNext =>
      'Next number must be a whole number from 1 to 999999999.';

  @override
  String goLiveBlockerSetup(String step) {
    return 'Setup step not complete: $step';
  }

  @override
  String get crashTitle => 'Crash reports';

  @override
  String get crashStartupBody =>
      'CampusCore keeps a local diagnostic log. With your permission, it can also send redacted crash reports to help fix problems. No personal, school or financial data is included. You can change this later in Settings.';

  @override
  String get crashAllow => 'Allow crash reports';

  @override
  String get crashDeny => 'Do not send';

  @override
  String get crashSaveError => 'Could not save the crash-report choice.';

  @override
  String get crashPanelTitle => 'Crash reports and diagnostics';

  @override
  String get crashClearLog => 'Clear log';

  @override
  String get crashRefresh => 'Refresh';

  @override
  String get crashUnavailable =>
      'Crash-report settings are available after a workspace opens.';

  @override
  String get crashConsentPrompt =>
      'Crash reports are off. Choose whether CampusCore may send redacted crash reports to help fix problems.';

  @override
  String get crashConsentAllowed =>
      'Crash reports are allowed. Only redacted build, error type and stack text are sent.';

  @override
  String get crashConsentOff => 'Crash reports are off. Nothing is sent.';

  @override
  String get crashReadChoiceError => 'Could not read the crash-report choice.';

  @override
  String get crashReadLogsError => 'Could not read the crash logs.';

  @override
  String get crashClearError => 'Could not clear the crash logs.';

  @override
  String get crashLoadingLog => 'Loading crash log...';

  @override
  String get crashNoLocal => 'No local crash records yet.';

  @override
  String get crashNoSent => 'No crash reports have been sent.';

  @override
  String get crashLocalLog => 'Local crash log';

  @override
  String get crashSentLog => 'Sent crash reports';

  @override
  String crashBuildLabel(String build) {
    return 'build $build';
  }

  @override
  String crashTypeLabel(String type) {
    return 'Type: $type';
  }

  @override
  String crashReasonLabel(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get settingsProfileTitle => 'Settings profile';

  @override
  String get settingsProfileIntro =>
      'Export or import non-secret preferences, shortcuts and layouts. Files never include passwords, keys or school data.';

  @override
  String get settingsProfilePathLabel => 'Profile file path';

  @override
  String get settingsProfileBrowse => 'Browse';

  @override
  String get settingsProfileExport => 'Export';

  @override
  String get settingsProfilePreview => 'Preview import';

  @override
  String get settingsProfileExportPathError =>
      'Enter a file path for the export.';

  @override
  String get settingsProfileWriteError =>
      'Could not write the settings profile file.';

  @override
  String settingsProfileExported(String path) {
    return 'Settings profile exported to $path.';
  }

  @override
  String get settingsProfilePreviewPathError =>
      'Enter a file path to preview an import.';

  @override
  String get settingsProfileReadError =>
      'Could not read the settings profile file.';

  @override
  String get settingsProfileStoredReadError =>
      'Could not read the saved settings. Defaults are used.';

  @override
  String get settingsProfileSaveError =>
      'Could not save the imported settings profile.';

  @override
  String get settingsProfileImported => 'Settings profile imported.';

  @override
  String get settingsProfileCancelled => 'Import cancelled.';

  @override
  String get settingsProfileChangesTitle => 'Changes to import';

  @override
  String get settingsProfileConfirm => 'Confirm import';

  @override
  String get settingsProfileNoChanges => 'No changes to import.';

  @override
  String get settingsProfileClosePreview => 'Close preview';

  @override
  String get settingsProfilePickerTitle => 'Choose settings profile';

  @override
  String get settingsProfilePickerUp => 'Up one folder';

  @override
  String get settingsProfilePickerOpenError => 'Could not open this folder.';

  @override
  String get settingsProfilePickerEmpty => 'No .json files in this folder.';

  @override
  String get settingsProfileEmptyValue => 'empty';

  @override
  String get settingsProfileKindAdded => 'added';

  @override
  String get settingsProfileKindChanged => 'changed';

  @override
  String get settingsProfileKindRemoved => 'removed';

  @override
  String get settingsProfileErrorNotAllowed =>
      'The file contains a key or action that is not allowed.';

  @override
  String get settingsProfileErrorInvalidValue =>
      'The file contains a value that is not supported.';

  @override
  String get settingsProfileErrorTooManyEntries =>
      'The file has too many entries in one section.';

  @override
  String get settingsProfileErrorTooLarge =>
      'The settings profile file is too large.';

  @override
  String get settingsProfileErrorInvalidJson =>
      'The settings profile is not valid JSON.';

  @override
  String get settingsProfileErrorInvalidShape =>
      'The settings profile shape is not supported.';

  @override
  String get settingsProfileErrorUnknownField =>
      'The settings profile has an unknown top-level field.';

  @override
  String get settingsProfileErrorWrongFormat =>
      'The settings profile format is not supported.';

  @override
  String get settingsProfileErrorUnsupportedVersion =>
      'The settings profile version is not supported.';

  @override
  String get osLimitUnsupportedOs => 'This operating system is not supported.';

  @override
  String get osLimitUnsupportedArch => 'This app needs a 64-bit device.';

  @override
  String get osLimitTooOld => 'This operating system version is too old.';

  @override
  String get osLimitHardwareMissing =>
      'This device has no supported biometric hardware.';

  @override
  String get osAboutTitle => 'About is limited on this device';

  @override
  String get osSettingsProfileTitle => 'Settings profile is not available';

  @override
  String get osCrashReportingTitle =>
      'Crash reporting is limited on this device';

  @override
  String get osDeepLinksTitle => 'Deep links are not available';

  @override
  String get osNotificationPreferencesTitle =>
      'Notification preferences are not available';

  @override
  String get osBiometricAppLockTitle => 'Biometric unlock is not available';

  @override
  String get osAboutBody => 'Use the help or status page, or contact support.';

  @override
  String get osSettingsProfileBody =>
      'Export and import are off. Theme and language still work in this session.';

  @override
  String get osCrashReportingBody =>
      'Crash reports are not sent. Only the local diagnostic log is kept.';

  @override
  String get osDeepLinksBody =>
      'CampusCore links cannot open on this device. Open the screen manually.';

  @override
  String get osNotificationPreferencesBody =>
      'Alerts still show in the in-app list.';

  @override
  String get osBiometricAppLockBody =>
      'PIN and recovery-code unlock still work.';

  @override
  String get osAboutAlternative =>
      'Use the help or status page, or contact support.';

  @override
  String get osSettingsProfileAlternative =>
      'Set preferences manually. Theme and language still work in this session.';

  @override
  String get osCrashReportingAlternative =>
      'Open the local diagnostic log below.';

  @override
  String get osDeepLinksAlternative => 'Open the screen manually.';

  @override
  String get osNotificationPreferencesAlternative =>
      'Read notices in the in-app list.';

  @override
  String get osBiometricAppLockAlternative => 'Use PIN or recovery code.';

  @override
  String get osAboutDialogTitle => 'About CampusCore';

  @override
  String get osAboutNoticeHeading => 'About is not available on this device';

  @override
  String get osAboutNoticeUnsupportedOs =>
      'This platform is not a supported CampusCore client. Use a supported Windows, Android, iOS or macOS device.';

  @override
  String get osAboutNoticeUnsupportedArch =>
      'CampusCore needs a 64-bit device. This device reports a 32-bit platform.';

  @override
  String get osAboutNoticeTooOld =>
      'This operating system is older than the supported version. Update the operating system to use About and system information.';

  @override
  String get osAboutNoticeHardwareMissing =>
      'This device does not have the hardware this feature needs.';

  @override
  String get osAboutNoticeAlternative =>
      'Contact your school administrator for help with this device.';

  @override
  String get osNotificationDialogTitle => 'Notification preferences';

  @override
  String get osNotificationNoticeHeading =>
      'Notification preferences are not available on this device';

  @override
  String get osNotificationNoticeMessage =>
      'This operating system does not support this feature. Alerts still show inside CampusCore.';

  @override
  String get osNotificationNoticeAlternative =>
      'Keep reading alerts inside the app';

  @override
  String get osDeepLinkDialogTitle => 'CampusCore link';

  @override
  String get osDeepLinksInvalidMessage =>
      'This link is not valid or has expired. Open the screen manually.';

  @override
  String get crashExportLog => 'Export log';

  @override
  String crashExportSaved(String path) {
    return 'Exported redacted log to $path.';
  }

  @override
  String get crashExportError => 'Could not export the crash log.';

  @override
  String crashDurationLabel(int ms) {
    return 'Took $ms ms';
  }

  @override
  String get crashPolicyTitle => 'Crash policy';

  @override
  String get crashPolicyCardTitle => 'Crash reporting policy';

  @override
  String get crashPolicyBody =>
      'Allow CampusCore to accept redacted crash reports from this school. Reports contain only the build, error type and redacted stack text. No personal, school or financial data is sent.';

  @override
  String get crashPolicyAllowTitle => 'Allow crash uploads';

  @override
  String get crashPolicyAllowed =>
      'Crash reporting is allowed for this school.';

  @override
  String get crashPolicyOff => 'Crash reporting is off for this school.';

  @override
  String get crashPolicyReadOnly =>
      'Read-only access. A platform operator with crash-policy manage permission can change this.';

  @override
  String get crashPolicyImmediateNote =>
      'The upload route applies a change immediately. Clients read the policy at their next start.';

  @override
  String get crashPolicySave => 'Save policy';

  @override
  String get crashPolicySavedAllowed =>
      'Crash reporting allowed for this school.';

  @override
  String get crashPolicySavedOff =>
      'Crash reporting turned off for this school.';

  @override
  String get crashPolicyDeniedTitle => 'Access denied';

  @override
  String get crashPolicyPermissionRequired =>
      'Crash-policy permission is required.';

  @override
  String get crashPolicyRecheck => 'Recheck access';

  @override
  String get crashPolicyOfflineTitle => 'Console API offline';

  @override
  String get crashPolicyOfflineBody =>
      'Check the connection and try again. No policy change was saved.';

  @override
  String get crashPolicyApiUnreachable => 'The console API is unreachable.';

  @override
  String get crashPolicyLoadErrorTitle =>
      'Unable to load the crash-reporting policy';

  @override
  String get crashPolicySomethingWrong => 'Something went wrong.';

  @override
  String get crashPolicyLoadError =>
      'Failed to load the crash-reporting policy.';

  @override
  String get crashPolicySaveError =>
      'Could not save the crash-reporting policy.';

  @override
  String get crashPolicyRetry => 'Retry';

  @override
  String get navDefaulters => 'Fee follow-up';

  @override
  String get defaulterTitle => 'Fee follow-up';

  @override
  String get defaulterSubtitle =>
      'Ageing, polite reminders, call tasks and promises to pay';

  @override
  String get defaulterReadOnly =>
      'Read-only access. A user with fee follow-up permission can send reminders and record promises.';

  @override
  String get defaulterOfflineBanner =>
      'Showing the last loaded list. This device is offline.';

  @override
  String defaulterQueuedBanner(int count) {
    return 'Changes waiting to sync: $count.';
  }

  @override
  String get defaulterFlush => 'Sync waiting changes';

  @override
  String get defaulterFlushDone => 'Waiting changes synced.';

  @override
  String get defaulterRefresh => 'Refresh';

  @override
  String get defaulterQueuedNotice =>
      'Saved on this device. It will sync when the connection returns.';

  @override
  String defaulterSavedStage(String stage) {
    return '$stage recorded.';
  }

  @override
  String get defaulterSavedPromise => 'Promise to pay saved.';

  @override
  String defaulterSavedDecision(String decision) {
    return 'Promise marked $decision.';
  }

  @override
  String get defaulterErrorTitle => 'Unable to load fee follow-up';

  @override
  String get defaulterErrorOffline => 'This device cannot reach the server.';

  @override
  String get defaulterErrorPermission =>
      'You do not have permission to open fee follow-up.';

  @override
  String get defaulterErrorNotFound =>
      'The record was not found in this branch.';

  @override
  String get defaulterErrorConflict =>
      'This change conflicts with the current record. Refresh and try again.';

  @override
  String get defaulterErrorGeneric => 'The request could not be completed.';

  @override
  String get defaulterEmptyTitle => 'No outstanding fee balances';

  @override
  String get defaulterEmptyBody =>
      'There are no overdue balances in this branch.';

  @override
  String get defaulterFamilyFallback => 'Family';

  @override
  String get defaulterTotalLabel => 'Total outstanding';

  @override
  String defaulterOldestDue(String date) {
    return 'Oldest open charge: $date';
  }

  @override
  String defaulterDaysOverdue(int days) {
    return '$days days overdue';
  }

  @override
  String get defaulterBucketCurrent => 'Due today or later';

  @override
  String get defaulterBucket1to7 => '1-7 days';

  @override
  String get defaulterBucket8to30 => '8-30 days';

  @override
  String get defaulterBucket31to60 => '31-60 days';

  @override
  String get defaulterBucket61plus => '61+ days';

  @override
  String get defaulterStageReminder => 'Reminder';

  @override
  String get defaulterStageCall => 'Call';

  @override
  String get defaulterStageMeeting => 'Meeting';

  @override
  String get defaulterStageNone => 'No action due';

  @override
  String defaulterCurrentStage(String stage) {
    return 'Last stage: $stage';
  }

  @override
  String defaulterNextStage(String stage) {
    return 'Next step: $stage';
  }

  @override
  String get defaulterActionReminder => 'Send reminder';

  @override
  String get defaulterActionCall => 'Create call task';

  @override
  String get defaulterActionMeeting => 'Schedule meeting';

  @override
  String defaulterRecordStageTitle(String stage) {
    return 'Record $stage';
  }

  @override
  String get defaulterStageMessageLabel => 'Message (dignity-safe wording)';

  @override
  String get defaulterStageToneHint =>
      'Do not use shaming or threatening words. The server refuses them.';

  @override
  String get defaulterStageMessageRequired => 'Enter a message.';

  @override
  String get defaulterDefaultMessageReminder =>
      'Assalam-o-Alaikum. This is a polite reminder that a school fee balance is outstanding. If it is already paid, please ignore this message. Thank you.';

  @override
  String get defaulterDefaultMessageCall =>
      'Assalam-o-Alaikum. We would like a short phone call to agree on a comfortable payment plan for the school fee balance. Please tell us a suitable time. Thank you.';

  @override
  String get defaulterDefaultMessageMeeting =>
      'Assalam-o-Alaikum. We would appreciate a brief meeting at your convenience to review the school fee balance and agree on a payment plan for your family. Thank you.';

  @override
  String get defaulterPromiseOpen => 'Promise open';

  @override
  String get defaulterPromiseKept => 'Promise kept';

  @override
  String get defaulterPromiseBroken => 'Promise broken';

  @override
  String get defaulterPromiseCancelled => 'Promise cancelled';

  @override
  String defaulterPromiseLabel(String amount, String date) {
    return 'Promise $amount due $date';
  }

  @override
  String get defaulterCreatePromise => 'Promise to pay';

  @override
  String get defaulterPromiseAmountLabel => 'Promise amount';

  @override
  String get defaulterPromiseDateLabel => 'Promised date (YYYY-MM-DD)';

  @override
  String get defaulterPromiseNoteLabel => 'Note (optional)';

  @override
  String get defaulterPromiseInvalidAmount =>
      'Enter a positive amount with up to two decimals.';

  @override
  String get defaulterPromiseInvalidDate => 'Enter the date as YYYY-MM-DD.';

  @override
  String get defaulterPromiseNoteRequired => 'Enter a short reason.';

  @override
  String get defaulterMarkKept => 'Mark kept';

  @override
  String get defaulterMarkBroken => 'Mark broken';

  @override
  String get defaulterCancelPromise => 'Cancel promise';

  @override
  String get defaulterDecisionNoteLabel => 'Reason or note';

  @override
  String defaulterDecisionTitle(String decision) {
    return 'Mark promise $decision';
  }

  @override
  String get defaulterCallTasksTitle => 'Call and meeting tasks';

  @override
  String defaulterCallTaskItem(String stage, String student) {
    return '$stage task for $student';
  }

  @override
  String defaulterSummary(int families, int tasks) {
    return 'Families: $families · Open tasks: $tasks';
  }

  @override
  String get defaulterOpenPromiseLabel => 'Open promise';

  @override
  String get defaulterNoNextStage => 'No next step due';

  @override
  String get navWorkspace => 'Desktop workspace';

  @override
  String get workspaceTitle => 'Desktop workspace';

  @override
  String get workspaceSubtitle =>
      'Move the workspace safely, check the storage budget and see first-sync progress.';

  @override
  String get workspaceReadOnlyNote =>
      'You can view this screen. Changing the workspace or removing files needs the Tenant Admin role.';

  @override
  String get workspaceLoadErrorTitle => 'The workspace details did not load';

  @override
  String get workspaceLoadErrorBody =>
      'The local workspace could not be read. Your saved work is still safe on this device.';

  @override
  String get workspaceRelocationTitle => 'Workspace relocation';

  @override
  String get workspaceRelocationBody =>
      'The folder is copied, checked and switched with a pointer. The old copy stays until you remove it after a restart.';

  @override
  String get workspaceCurrentPath => 'Current path';

  @override
  String get workspaceTargetLabel => 'New folder';

  @override
  String get workspaceTargetHint => 'Full path of a new or empty folder';

  @override
  String get workspaceRelocateAction => 'Move workspace';

  @override
  String get workspaceTargetRequired => 'Enter a target folder.';

  @override
  String get workspaceRelocationSuccess =>
      'The workspace moved. Restart the app to open the new folder.';

  @override
  String workspacePendingCopy(String path) {
    return 'Old copy: $path';
  }

  @override
  String get workspaceFinalizeOldCopy => 'Remove old copy';

  @override
  String get workspaceRestartTitle => 'Restart the app';

  @override
  String get workspaceRestartBody =>
      'The workspace path changed. Restart the app to use the new folder.';

  @override
  String get workspaceRestartAction => 'Restart now';

  @override
  String workspaceActionFailed(String code) {
    return 'Action failed: $code';
  }

  @override
  String get workspaceStorageTitle => 'Storage budget';

  @override
  String get workspaceStorageBody =>
      'Old media is removed first. Unsynced or queued attachments and non-media folders are never removed.';

  @override
  String workspaceStorageSummary(String used, String budget) {
    return '$used used of $budget';
  }

  @override
  String workspaceStorageProtected(String protected, String reclaimable) {
    return 'Protected: $protected · Reclaimable: $reclaimable';
  }

  @override
  String workspaceStorageShortfall(String amount) {
    return 'Short by $amount. Protected or recent files were not removed.';
  }

  @override
  String get workspacePrefetchOrder => 'Prefetch order';

  @override
  String get workspaceEnforceStorageAction => 'Remove cold media now';

  @override
  String get workspacePriorityToday => 'Today';

  @override
  String get workspacePriorityFees => 'Fees';

  @override
  String get workspacePriorityPeople => 'People';

  @override
  String get workspacePriorityHistory => 'History';

  @override
  String get workspaceFirstSyncTitle => 'First sync';

  @override
  String get workspaceFirstSyncBody =>
      'Today\'s classes, fees and people come first. History comes later.';

  @override
  String get workspaceFirstSyncEmpty =>
      'No first sync is saved on this device yet.';

  @override
  String get workspaceFirstSyncComplete => 'First sync complete';

  @override
  String get workspaceFirstSyncInProgress => 'First sync in progress';

  @override
  String workspaceFirstSyncCursor(
    String cursor,
    String applied,
    String skipped,
  ) {
    return 'Cursor $cursor · Applied $applied · Skipped $skipped';
  }

  @override
  String workspaceFirstSyncSize(String size) {
    return 'Size estimate: $size';
  }

  @override
  String get multiBranchDelegationTitle => 'Branch Manager delegation';

  @override
  String get multiBranchDelegationHelp =>
      'Choose which setting areas Branch Managers may change. Super Admin can lock a row.';

  @override
  String get multiBranchDelegationEmpty => 'No setting areas are listed.';

  @override
  String get multiBranchDelegationAdminOnly => 'Admin-only';

  @override
  String get multiBranchDelegationDelegable => 'Delegable';

  @override
  String get multiBranchDelegationLocked => 'Locked by Super Admin';

  @override
  String multiBranchDelegationLockedBy(String actor) {
    return 'Locked by $actor';
  }

  @override
  String multiBranchDelegationMode(String mode) {
    return 'Branch Managers: $mode';
  }

  @override
  String get multiBranchDelegationSaved => 'Delegation matrix updated.';

  @override
  String get multiBranchAreaBranding => 'Branding and identity';

  @override
  String get multiBranchAreaStaff => 'Staff and roles';

  @override
  String get multiBranchAreaFees => 'Fees and finance';

  @override
  String get multiBranchAreaAdmissions => 'Admissions';

  @override
  String get multiBranchAreaAcademics => 'Academics and timetable';

  @override
  String get multiBranchAreaAttendance => 'Attendance';

  @override
  String get multiBranchAreaCommunication => 'Notices and communication';

  @override
  String get multiBranchAreaTransport => 'Transport';

  @override
  String get multiBranchAreaHostel => 'Hostel';

  @override
  String get multiBranchAreaPolicies => 'Policies and consent';

  @override
  String get multiBranchLockRow => 'Lock row';

  @override
  String get multiBranchUnlockRow => 'Unlock row';

  @override
  String get multiBranchLockReason => 'Reason for this change';

  @override
  String get multiBranchLockReasonRequired => 'Enter a reason.';

  @override
  String get multiBranchRowLocked => 'Row locked.';

  @override
  String get multiBranchRowUnlocked => 'Row unlocked.';

  @override
  String get multiBranchDelegationUnlocked => 'Open to change';

  @override
  String get multiBranchCancel => 'Cancel';

  @override
  String get navOfflinePlatform => 'Offline platform';

  @override
  String get offlinePlatformTitle => 'Offline platform';

  @override
  String get offlinePlatformSubtitle =>
      'Offline tier registry, Urdu search, register and CNIC OCR, and the device readiness self-test.';

  @override
  String get offlinePlatformReadOnly =>
      'Read only: your role can view this page but cannot change it.';

  @override
  String get offlineRetry => 'Try again';

  @override
  String get offlineErrorGeneric => 'The request could not be completed.';

  @override
  String get offlineErrorOffline =>
      'This device is offline and no saved report is available. Reconnect and try again.';

  @override
  String get offlineDenied =>
      'This page needs offline platform read permission.';

  @override
  String get offlineTierRegistryTitle => 'Offline tier registry';

  @override
  String offlineTierCounts(int t1, int t2, int t3) {
    return 'T1 offline: $t1 · T2 queued: $t2 · T3 online only: $t3';
  }

  @override
  String get offlineTierSearchHint => 'Search features (Urdu or English)';

  @override
  String get offlineTierEmpty => 'No feature matches that search.';

  @override
  String get offlineSearchTitle => 'On-device Urdu search';

  @override
  String get offlineSearchHint =>
      'Small spelling mistakes are allowed; search runs offline.';

  @override
  String get offlineOcrTitle => 'Register and CNIC OCR';

  @override
  String get offlineOcrHelp =>
      'Read the document on this device or an Edge Node, check every field and confirm it.';

  @override
  String get offlineOcrKindLabel => 'Document kind';

  @override
  String get offlineOcrKindRegister => 'Register';

  @override
  String get offlineOcrKindCnic => 'CNIC';

  @override
  String get offlineOcrScan => 'Read document';

  @override
  String get offlineOcrNoEngine =>
      'The OCR engine is not connected on this device.';

  @override
  String get offlineOcrNoFields =>
      'No readable fields were found. Check the image and try again.';

  @override
  String offlineOcrConfidence(int confidence) {
    return 'confidence $confidence%';
  }

  @override
  String get offlineOcrConfirmField => 'I checked this field';

  @override
  String get offlineOcrCorrectValue => 'Correct value';

  @override
  String get offlineOcrNeedsReview =>
      'Low confidence: check this field before confirming.';

  @override
  String get offlineOcrConfirm => 'Confirm fields';

  @override
  String get offlineOcrConfirmAll => 'Confirm every field before saving.';

  @override
  String get offlineOcrSaved => 'OCR fields confirmed and saved.';

  @override
  String get offlineOcrQueued => 'Saved locally and queued to sync.';

  @override
  String get offlineFieldName => 'Name';

  @override
  String get offlineFieldGuardian => 'Parent or guardian';

  @override
  String get offlineFieldAdmissionNo => 'Admission number';

  @override
  String get offlineFieldClass => 'Class';

  @override
  String get offlineFieldCnic => 'CNIC number';

  @override
  String get offlineFieldDob => 'Date of birth';

  @override
  String get offlineFieldAddress => 'Address';

  @override
  String get offlineSelfTestTitle => 'Offline capability self-test';

  @override
  String get offlineSelfTestHelp =>
      'Runs eight probes; a service is never healthy without an observed probe result.';

  @override
  String get offlineSelfTestRun => 'Run self-test';

  @override
  String get offlineSelfTestSubmit => 'Save report';

  @override
  String get offlineSelfTestNoProbes =>
      'The self-test probes are not connected on this device.';

  @override
  String get offlineSelfTestEmpty => 'No self-test has run yet.';

  @override
  String get offlineSelfTestHealthy => 'All probes passed.';

  @override
  String get offlineSelfTestAttention => 'Some probes need attention.';

  @override
  String get offlineSelfTestBlocked => 'A probe is blocked or did not run.';

  @override
  String get offlineSelfTestSaved => 'Self-test report saved.';

  @override
  String get offlineSelfTestQueued =>
      'Report saved locally and queued to sync.';

  @override
  String get offlineSelfTestCannotSubmit =>
      'All eight probes must run before the report can be saved.';

  @override
  String get offlineSelfTestLatest => 'Last saved report';

  @override
  String get offlineSelfTestRemediation => 'Remediation';

  @override
  String offlineSelfTestTiers(int t1, int t2, int t3) {
    return 'Tiers kept: T1 $t1 · T2 $t2 · T3 $t3';
  }

  @override
  String get offlineProbeLocalDatabase => 'Local database';

  @override
  String get offlineProbeKeys => 'Keys';

  @override
  String get offlineProbeCacheAge => 'Cache age';

  @override
  String get offlineProbePrinterBridge => 'Printer bridge';

  @override
  String get offlineProbeQueueCapacity => 'Queue capacity';

  @override
  String get offlineProbeModelPackSignature => 'Model pack signature';

  @override
  String get offlineProbeEdgeNode => 'Edge node';

  @override
  String get offlineProbeLeaseFreshness => 'Lease freshness';

  @override
  String get offlineProbePass => 'Pass';

  @override
  String get offlineProbeWarn => 'Warning';

  @override
  String get offlineProbeBlock => 'Blocked';

  @override
  String offlineQueued(int count) {
    return '$count changes are queued.';
  }

  @override
  String get offlineFlush => 'Send queue';

  @override
  String get offlineSaved => 'Saved.';

  @override
  String get offlineActionFailed => 'The action could not be completed.';
}
