import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ur.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ur'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'CampusCore'**
  String get appTitle;

  /// No description provided for @identitySetupTitle.
  ///
  /// In en, this message translates to:
  /// **'Set up your school identity'**
  String get identitySetupTitle;

  /// No description provided for @identitySetupBody.
  ///
  /// In en, this message translates to:
  /// **'Your school name, logo and colours are set by your administrator. Nothing is pre-filled.'**
  String get identitySetupBody;

  /// No description provided for @offlineStatus.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offlineStatus;

  /// No description provided for @syncPending.
  ///
  /// In en, this message translates to:
  /// **'Changes waiting to sync'**
  String get syncPending;

  /// No description provided for @syncedStatus.
  ///
  /// In en, this message translates to:
  /// **'Synced'**
  String get syncedStatus;

  /// No description provided for @reviewNeeded.
  ///
  /// In en, this message translates to:
  /// **'Review needed'**
  String get reviewNeeded;

  /// No description provided for @syncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get syncNow;

  /// No description provided for @navHome.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// No description provided for @navFees.
  ///
  /// In en, this message translates to:
  /// **'Fees'**
  String get navFees;

  /// No description provided for @navAttendance.
  ///
  /// In en, this message translates to:
  /// **'Attendance'**
  String get navAttendance;

  /// No description provided for @navGate.
  ///
  /// In en, this message translates to:
  /// **'Gate'**
  String get navGate;

  /// No description provided for @navMessages.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get navMessages;

  /// No description provided for @navStudents.
  ///
  /// In en, this message translates to:
  /// **'Students'**
  String get navStudents;

  /// No description provided for @navTeacher.
  ///
  /// In en, this message translates to:
  /// **'Teacher'**
  String get navTeacher;

  /// No description provided for @navAcademics.
  ///
  /// In en, this message translates to:
  /// **'Academics'**
  String get navAcademics;

  /// No description provided for @navTimetable.
  ///
  /// In en, this message translates to:
  /// **'Timetable'**
  String get navTimetable;

  /// No description provided for @navExam.
  ///
  /// In en, this message translates to:
  /// **'Exam'**
  String get navExam;

  /// No description provided for @navQuran.
  ///
  /// In en, this message translates to:
  /// **'Quran'**
  String get navQuran;

  /// No description provided for @navStaff.
  ///
  /// In en, this message translates to:
  /// **'Staff'**
  String get navStaff;

  /// No description provided for @navWorkload.
  ///
  /// In en, this message translates to:
  /// **'Workload'**
  String get navWorkload;

  /// No description provided for @navPayroll.
  ///
  /// In en, this message translates to:
  /// **'Payroll'**
  String get navPayroll;

  /// No description provided for @navTransport.
  ///
  /// In en, this message translates to:
  /// **'Transport'**
  String get navTransport;

  /// No description provided for @navStores.
  ///
  /// In en, this message translates to:
  /// **'Stores'**
  String get navStores;

  /// No description provided for @navLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// No description provided for @navSafety.
  ///
  /// In en, this message translates to:
  /// **'Safety and wellbeing'**
  String get navSafety;

  /// No description provided for @navConsent.
  ///
  /// In en, this message translates to:
  /// **'Consent and governance'**
  String get navConsent;

  /// No description provided for @navPrincipal.
  ///
  /// In en, this message translates to:
  /// **'Principal dashboard'**
  String get navPrincipal;

  /// No description provided for @navPublic.
  ///
  /// In en, this message translates to:
  /// **'Public website'**
  String get navPublic;

  /// No description provided for @navLifecycle.
  ///
  /// In en, this message translates to:
  /// **'Lifecycle'**
  String get navLifecycle;

  /// No description provided for @navMultiBranch.
  ///
  /// In en, this message translates to:
  /// **'Multi-branch'**
  String get navMultiBranch;

  /// No description provided for @navAi.
  ///
  /// In en, this message translates to:
  /// **'AI Assistants'**
  String get navAi;

  /// No description provided for @navCopilot.
  ///
  /// In en, this message translates to:
  /// **'Copilot'**
  String get navCopilot;

  /// No description provided for @navPrivateFinance.
  ///
  /// In en, this message translates to:
  /// **'Private finance'**
  String get navPrivateFinance;

  /// No description provided for @navParent.
  ///
  /// In en, this message translates to:
  /// **'Parent app'**
  String get navParent;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @actionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get actionSave;

  /// No description provided for @actionCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get actionCancel;

  /// No description provided for @actionRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get actionRetry;

  /// No description provided for @actionConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get actionConfirm;

  /// No description provided for @actionExport.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get actionExport;

  /// No description provided for @emptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing here yet'**
  String get emptyTitle;

  /// No description provided for @errorTitle.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong'**
  String get errorTitle;

  /// No description provided for @deniedTitle.
  ///
  /// In en, this message translates to:
  /// **'You do not have access'**
  String get deniedTitle;

  /// No description provided for @deniedBody.
  ///
  /// In en, this message translates to:
  /// **'Ask your administrator for a role that can grant access: {roles}.'**
  String deniedBody(String roles);

  /// No description provided for @feeDue.
  ///
  /// In en, this message translates to:
  /// **'Fee due'**
  String get feeDue;

  /// No description provided for @feeCollect.
  ///
  /// In en, this message translates to:
  /// **'Collect and print'**
  String get feeCollect;

  /// No description provided for @feeReversalHint.
  ///
  /// In en, this message translates to:
  /// **'Corrections are made by reversal, never by editing.'**
  String get feeReversalHint;

  /// No description provided for @attendancePresent.
  ///
  /// In en, this message translates to:
  /// **'Present'**
  String get attendancePresent;

  /// No description provided for @attendanceAbsent.
  ///
  /// In en, this message translates to:
  /// **'Absent'**
  String get attendanceAbsent;

  /// No description provided for @attendanceLate.
  ///
  /// In en, this message translates to:
  /// **'Late'**
  String get attendanceLate;

  /// No description provided for @attendanceExcused.
  ///
  /// In en, this message translates to:
  /// **'Excused'**
  String get attendanceExcused;

  /// No description provided for @trialEndsIn.
  ///
  /// In en, this message translates to:
  /// **'Trial ends in {days, plural, =0{today} =1{1 day} other{{days} days}}'**
  String trialEndsIn(int days);

  /// No description provided for @lockedNotice.
  ///
  /// In en, this message translates to:
  /// **'This school is locked. You can still export your data.'**
  String get lockedNotice;

  /// No description provided for @identitySetupNote.
  ///
  /// In en, this message translates to:
  /// **'Your school name prints on every receipt. Set it once on this device; enrol the device first.'**
  String get identitySetupNote;

  /// No description provided for @identitySetupCta.
  ///
  /// In en, this message translates to:
  /// **'Configure identity'**
  String get identitySetupCta;

  /// No description provided for @consoleTitle.
  ///
  /// In en, this message translates to:
  /// **'CampusCore Platform Console'**
  String get consoleTitle;

  /// No description provided for @consoleScaffoldBody.
  ///
  /// In en, this message translates to:
  /// **'Platform console scaffold. Connect platform SSO, MFA, device binding and server-enforced operator scopes before exposing tenant or billing controls.'**
  String get consoleScaffoldBody;

  /// No description provided for @modulePending.
  ///
  /// In en, this message translates to:
  /// **'This module is built by a later build prompt. Nothing on this screen is simulated data.'**
  String get modulePending;

  /// No description provided for @navigationMenu.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get navigationMenu;

  /// No description provided for @navSync.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get navSync;

  /// No description provided for @syncCentreTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync centre'**
  String get syncCentreTitle;

  /// No description provided for @syncCentreSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing is lost. Every queued change and every conflict, in plain language.'**
  String get syncCentreSubtitle;

  /// No description provided for @syncQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued changes'**
  String get syncQueued;

  /// No description provided for @syncOldest.
  ///
  /// In en, this message translates to:
  /// **'Oldest {age}'**
  String syncOldest(String age);

  /// No description provided for @syncLastSync.
  ///
  /// In en, this message translates to:
  /// **'Last sync'**
  String get syncLastSync;

  /// No description provided for @syncNever.
  ///
  /// In en, this message translates to:
  /// **'Not yet'**
  String get syncNever;

  /// No description provided for @syncConflicts.
  ///
  /// In en, this message translates to:
  /// **'Conflicts'**
  String get syncConflicts;

  /// No description provided for @syncNeedsPerson.
  ///
  /// In en, this message translates to:
  /// **'Needs a person'**
  String get syncNeedsPerson;

  /// No description provided for @syncDeviceLease.
  ///
  /// In en, this message translates to:
  /// **'Device lease'**
  String get syncDeviceLease;

  /// No description provided for @syncLeaseValid.
  ///
  /// In en, this message translates to:
  /// **'Valid'**
  String get syncLeaseValid;

  /// No description provided for @syncLeaseExpiring.
  ///
  /// In en, this message translates to:
  /// **'Renews soon'**
  String get syncLeaseExpiring;

  /// No description provided for @syncLeaseReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read only'**
  String get syncLeaseReadOnly;

  /// No description provided for @syncLeaseExpired.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get syncLeaseExpired;

  /// No description provided for @syncLeaseRenewsIn.
  ///
  /// In en, this message translates to:
  /// **'Renews in {age}'**
  String syncLeaseRenewsIn(String age);

  /// No description provided for @syncCloudReachable.
  ///
  /// In en, this message translates to:
  /// **'Cloud reachable'**
  String get syncCloudReachable;

  /// No description provided for @syncOfflineTitle.
  ///
  /// In en, this message translates to:
  /// **'No internet'**
  String get syncOfflineTitle;

  /// No description provided for @syncOfflineBody.
  ///
  /// In en, this message translates to:
  /// **'Attendance, fee collection, gate scans and marks still work on this device. They are saved here and sent when the connection returns.'**
  String get syncOfflineBody;

  /// No description provided for @syncReadOnlyTitle.
  ///
  /// In en, this message translates to:
  /// **'Read only'**
  String get syncReadOnlyTitle;

  /// No description provided for @syncReadOnlyBody.
  ///
  /// In en, this message translates to:
  /// **'The device lease is out of date. You can read and export, but new privileged changes are held.'**
  String get syncReadOnlyBody;

  /// No description provided for @syncReviewNeeded.
  ///
  /// In en, this message translates to:
  /// **'Review needed'**
  String get syncReviewNeeded;

  /// No description provided for @syncThisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get syncThisDevice;

  /// No description provided for @syncCloud.
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get syncCloud;

  /// No description provided for @syncNewOperationNote.
  ///
  /// In en, this message translates to:
  /// **'Your choice is saved as a new change. The old record is never edited.'**
  String get syncNewOperationNote;

  /// No description provided for @syncKeepLocal.
  ///
  /// In en, this message translates to:
  /// **'Keep this device\'s version'**
  String get syncKeepLocal;

  /// No description provided for @syncKeepServer.
  ///
  /// In en, this message translates to:
  /// **'Keep the cloud version'**
  String get syncKeepServer;

  /// No description provided for @syncOutboxTitle.
  ///
  /// In en, this message translates to:
  /// **'Outbox'**
  String get syncOutboxTitle;

  /// No description provided for @syncEntryStateQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get syncEntryStateQueued;

  /// No description provided for @syncEntryStateSending.
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get syncEntryStateSending;

  /// No description provided for @syncEntryStateRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected'**
  String get syncEntryStateRejected;

  /// No description provided for @syncEntryStateConflict.
  ///
  /// In en, this message translates to:
  /// **'Conflict'**
  String get syncEntryStateConflict;

  /// No description provided for @syncEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'All changes are in'**
  String get syncEmptyTitle;

  /// No description provided for @syncEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'There is nothing waiting to sync and no conflict to review.'**
  String get syncEmptyBody;

  /// No description provided for @syncErrorBody.
  ///
  /// In en, this message translates to:
  /// **'The sync centre could not be read. Your saved changes are still safe on this device.'**
  String get syncErrorBody;

  /// No description provided for @syncResolved.
  ///
  /// In en, this message translates to:
  /// **'Saved as a new change.'**
  String get syncResolved;

  /// No description provided for @syncResolveFailed.
  ///
  /// In en, this message translates to:
  /// **'The choice could not be saved. Try again.'**
  String get syncResolveFailed;

  /// No description provided for @syncDeniedBody.
  ///
  /// In en, this message translates to:
  /// **'Ask your administrator for a role that can review sync.'**
  String get syncDeniedBody;

  /// No description provided for @syncJustNow.
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get syncJustNow;

  /// No description provided for @syncMinutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 minute ago} other{{count} minutes ago}}'**
  String syncMinutesAgo(int count);

  /// No description provided for @syncHoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 hour ago} other{{count} hours ago}}'**
  String syncHoursAgo(int count);

  /// No description provided for @syncDaysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day ago} other{{count} days ago}}'**
  String syncDaysAgo(int count);

  /// No description provided for @syncAttemptCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 attempt} other{{count} attempts}}'**
  String syncAttemptCount(int count);

  /// No description provided for @navLateEntries.
  ///
  /// In en, this message translates to:
  /// **'Late entries'**
  String get navLateEntries;

  /// No description provided for @lateEntriesTitle.
  ///
  /// In en, this message translates to:
  /// **'Late entries'**
  String get lateEntriesTitle;

  /// No description provided for @lateEntriesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Records entered after an outage. The real time and the entry time are both shown.'**
  String get lateEntriesSubtitle;

  /// No description provided for @lateEntriesEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No late entries'**
  String get lateEntriesEmptyTitle;

  /// No description provided for @lateEntriesEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'When staff enter a record after an outage, it appears here with its evidence.'**
  String get lateEntriesEmptyBody;

  /// No description provided for @lateEntriesErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'The late entries did not load'**
  String get lateEntriesErrorTitle;

  /// No description provided for @lateEntriesErrorBody.
  ///
  /// In en, this message translates to:
  /// **'The local outbox could not be read. Your saved work is still safe on this device.'**
  String get lateEntriesErrorBody;

  /// No description provided for @lateEntriesRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get lateEntriesRetry;

  /// No description provided for @lateEntriesOriginalTime.
  ///
  /// In en, this message translates to:
  /// **'Original time'**
  String get lateEntriesOriginalTime;

  /// No description provided for @lateEntriesEnteredTime.
  ///
  /// In en, this message translates to:
  /// **'Entered time'**
  String get lateEntriesEnteredTime;

  /// No description provided for @lateEntriesEnteredBy.
  ///
  /// In en, this message translates to:
  /// **'Entered by'**
  String get lateEntriesEnteredBy;

  /// No description provided for @printAuditTitle.
  ///
  /// In en, this message translates to:
  /// **'Print audit'**
  String get printAuditTitle;

  /// No description provided for @printAuditSubtitle.
  ///
  /// In en, this message translates to:
  /// **'The numbers this device spent and the pages it queued. The list only reads; nothing here changes a receipt.'**
  String get printAuditSubtitle;

  /// No description provided for @printAuditEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No print activity yet'**
  String get printAuditEmptyTitle;

  /// No description provided for @printAuditEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'When this device issues a receipt number or prints a page, the record appears here.'**
  String get printAuditEmptyBody;

  /// No description provided for @printAuditErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'The print audit did not load'**
  String get printAuditErrorTitle;

  /// No description provided for @printAuditErrorBody.
  ///
  /// In en, this message translates to:
  /// **'The local print records could not be read. Your saved receipts are still safe on this device.'**
  String get printAuditErrorBody;

  /// No description provided for @printAuditRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get printAuditRetry;

  /// No description provided for @printAuditNumberIssued.
  ///
  /// In en, this message translates to:
  /// **'Number issued'**
  String get printAuditNumberIssued;

  /// No description provided for @printAuditQueued.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get printAuditQueued;

  /// No description provided for @printAuditPrinted.
  ///
  /// In en, this message translates to:
  /// **'Printed'**
  String get printAuditPrinted;

  /// No description provided for @printAuditFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get printAuditFailed;

  /// No description provided for @printAuditNumber.
  ///
  /// In en, this message translates to:
  /// **'No.'**
  String get printAuditNumber;

  /// No description provided for @printAuditOpen.
  ///
  /// In en, this message translates to:
  /// **'Print audit'**
  String get printAuditOpen;

  /// No description provided for @printAuditAttempts.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 attempt} other{{count} attempts}}'**
  String printAuditAttempts(int count);

  /// No description provided for @actionClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get actionClose;

  /// No description provided for @reversalsTitle.
  ///
  /// In en, this message translates to:
  /// **'Reversals'**
  String get reversalsTitle;

  /// No description provided for @reversalsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Each reversal is a separate entry. The original receipt is never changed and stays open beside it.'**
  String get reversalsSubtitle;

  /// No description provided for @reversalsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No reversals yet'**
  String get reversalsEmptyTitle;

  /// No description provided for @reversalsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'When a receipt is reversed, the entry appears here with a link to the original receipt.'**
  String get reversalsEmptyBody;

  /// No description provided for @reversalsErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'The reversals did not load'**
  String get reversalsErrorTitle;

  /// No description provided for @reversalsErrorBody.
  ///
  /// In en, this message translates to:
  /// **'The local ledger could not be read. Your saved receipts are still safe.'**
  String get reversalsErrorBody;

  /// No description provided for @reversalsApprovedBy.
  ///
  /// In en, this message translates to:
  /// **'Approved by {name}'**
  String reversalsApprovedBy(String name);

  /// No description provided for @reversalsOriginalReceipt.
  ///
  /// In en, this message translates to:
  /// **'Original receipt {reference}'**
  String reversalsOriginalReceipt(String reference);

  /// No description provided for @reversalsOriginalTitle.
  ///
  /// In en, this message translates to:
  /// **'Receipt {reference}'**
  String reversalsOriginalTitle(String reference);

  /// No description provided for @reversalsOriginalMissing.
  ///
  /// In en, this message translates to:
  /// **'The original receipt is not on this device, but the reversal is still on record. Ask the accountant for the printed copy.'**
  String get reversalsOriginalMissing;

  /// No description provided for @reversalsAdvanceKept.
  ///
  /// In en, this message translates to:
  /// **'Advance kept: {amount}'**
  String reversalsAdvanceKept(String amount);

  /// No description provided for @reversalsUnchanged.
  ///
  /// In en, this message translates to:
  /// **'Saved {time}. This receipt is unchanged; the reversal is a new entry.'**
  String reversalsUnchanged(String time);

  /// No description provided for @navCash.
  ///
  /// In en, this message translates to:
  /// **'Cash close'**
  String get navCash;

  /// No description provided for @cashTitle.
  ///
  /// In en, this message translates to:
  /// **'Close the cash day'**
  String get cashTitle;

  /// No description provided for @cashSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Open your counter, check the cash the ledger links to it, then close the day.'**
  String get cashSubtitle;

  /// No description provided for @cashOpenHeading.
  ///
  /// In en, this message translates to:
  /// **'Open a counter'**
  String get cashOpenHeading;

  /// No description provided for @cashCounter.
  ///
  /// In en, this message translates to:
  /// **'Counter code'**
  String get cashCounter;

  /// No description provided for @cashCounterRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the counter code.'**
  String get cashCounterRequired;

  /// No description provided for @cashOpeningFloat.
  ///
  /// In en, this message translates to:
  /// **'Opening float'**
  String get cashOpeningFloat;

  /// No description provided for @cashOpenDay.
  ///
  /// In en, this message translates to:
  /// **'Open the day'**
  String get cashOpenDay;

  /// No description provided for @cashOpening.
  ///
  /// In en, this message translates to:
  /// **'Opening…'**
  String get cashOpening;

  /// No description provided for @cashLedgerCash.
  ///
  /// In en, this message translates to:
  /// **'Cash in the ledger'**
  String get cashLedgerCash;

  /// No description provided for @cashUnlinked.
  ///
  /// In en, this message translates to:
  /// **'Cash with no day'**
  String get cashUnlinked;

  /// No description provided for @cashUnlinkedHelp.
  ///
  /// In en, this message translates to:
  /// **'Cash taken on this date that no cash day owns. Resolve it before the close.'**
  String get cashUnlinkedHelp;

  /// No description provided for @cashExpenses.
  ///
  /// In en, this message translates to:
  /// **'Expenses paid from the drawer'**
  String get cashExpenses;

  /// No description provided for @cashCloseDay.
  ///
  /// In en, this message translates to:
  /// **'Close the day'**
  String get cashCloseDay;

  /// No description provided for @cashClosing.
  ///
  /// In en, this message translates to:
  /// **'Closing…'**
  String get cashClosing;

  /// No description provided for @cashSlip.
  ///
  /// In en, this message translates to:
  /// **'Slip'**
  String get cashSlip;

  /// No description provided for @cashTotalHandover.
  ///
  /// In en, this message translates to:
  /// **'Handed over'**
  String get cashTotalHandover;

  /// No description provided for @cashCodeTitle.
  ///
  /// In en, this message translates to:
  /// **'Verification code'**
  String get cashCodeTitle;

  /// No description provided for @cashCodeOnce.
  ///
  /// In en, this message translates to:
  /// **'This code shows once. Write it on the slip before you hand it over.'**
  String get cashCodeOnce;

  /// No description provided for @cashQueuedTitle.
  ///
  /// In en, this message translates to:
  /// **'Waiting to send'**
  String get cashQueuedTitle;

  /// No description provided for @cashQueuedEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing is waiting.'**
  String get cashQueuedEmpty;

  /// No description provided for @cashQueuedSaved.
  ///
  /// In en, this message translates to:
  /// **'The server did not answer. The close is saved with its key and will send later.'**
  String get cashQueuedSaved;

  /// No description provided for @cashQueuedSend.
  ///
  /// In en, this message translates to:
  /// **'Send waiting items'**
  String get cashQueuedSend;

  /// No description provided for @cashQueuedAttempts.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{not sent yet} =1{1 attempt} other{{count} attempts}}'**
  String cashQueuedAttempts(int count);

  /// No description provided for @cashQueuedSent.
  ///
  /// In en, this message translates to:
  /// **'The waiting items were sent.'**
  String get cashQueuedSent;

  /// No description provided for @cashQueuedRemain.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item still waits.} other{{count} items still wait.}}'**
  String cashQueuedRemain(int count);

  /// No description provided for @cashNotCollector.
  ///
  /// In en, this message translates to:
  /// **'Only the cashier who opened the day can close it.'**
  String get cashNotCollector;

  /// No description provided for @cashDayClosed.
  ///
  /// In en, this message translates to:
  /// **'This cash day is already closed.'**
  String get cashDayClosed;

  /// No description provided for @cashNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'The cash routes are not set up for this device.'**
  String get cashNotConfigured;

  /// No description provided for @cashErrorScope.
  ///
  /// In en, this message translates to:
  /// **'The request is missing the branch or cashier.'**
  String get cashErrorScope;

  /// No description provided for @cashErrorAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter an amount in rupees, for example 5000 or 5000.50.'**
  String get cashErrorAmount;

  /// No description provided for @cashErrorLoad.
  ///
  /// In en, this message translates to:
  /// **'The cash records did not load.'**
  String get cashErrorLoad;

  /// No description provided for @cashRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get cashRetry;

  /// No description provided for @cashInboxOpen.
  ///
  /// In en, this message translates to:
  /// **'Handover inbox'**
  String get cashInboxOpen;

  /// No description provided for @cashInboxTitle.
  ///
  /// In en, this message translates to:
  /// **'Handover inbox'**
  String get cashInboxTitle;

  /// No description provided for @cashInboxSubtitle.
  ///
  /// In en, this message translates to:
  /// **'A second person counts each slip, gives a reason for any difference, and records the outcome.'**
  String get cashInboxSubtitle;

  /// No description provided for @cashInboxEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No slip is waiting'**
  String get cashInboxEmptyTitle;

  /// No description provided for @cashInboxEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'When a counter closes its day, the slip appears here for a count.'**
  String get cashInboxEmptyBody;

  /// No description provided for @cashInboxExpected.
  ///
  /// In en, this message translates to:
  /// **'Expected'**
  String get cashInboxExpected;

  /// No description provided for @cashInboxCounted.
  ///
  /// In en, this message translates to:
  /// **'Counted cash'**
  String get cashInboxCounted;

  /// No description provided for @cashInboxReason.
  ///
  /// In en, this message translates to:
  /// **'Reason for the difference'**
  String get cashInboxReason;

  /// No description provided for @cashInboxOutcomeDispute.
  ///
  /// In en, this message translates to:
  /// **'Dispute this count'**
  String get cashInboxOutcomeDispute;

  /// No description provided for @cashInboxClosedBy.
  ///
  /// In en, this message translates to:
  /// **'Closed by'**
  String get cashInboxClosedBy;

  /// No description provided for @cashInboxSubmit.
  ///
  /// In en, this message translates to:
  /// **'Save count'**
  String get cashInboxSubmit;

  /// No description provided for @cashInboxCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cashInboxCancel;

  /// No description provided for @cashInboxReceived.
  ///
  /// In en, this message translates to:
  /// **'Count saved'**
  String get cashInboxReceived;

  /// No description provided for @cashInboxApprover.
  ///
  /// In en, this message translates to:
  /// **'Approved by'**
  String get cashInboxApprover;

  /// No description provided for @cashInboxVariance.
  ///
  /// In en, this message translates to:
  /// **'Difference'**
  String get cashInboxVariance;

  /// No description provided for @cashReceiverIsCloser.
  ///
  /// In en, this message translates to:
  /// **'The person who closed the day cannot receive it.'**
  String get cashReceiverIsCloser;

  /// No description provided for @cashReasonRequired.
  ///
  /// In en, this message translates to:
  /// **'Write a short reason for the difference.'**
  String get cashReasonRequired;

  /// No description provided for @cashAlreadyReceived.
  ///
  /// In en, this message translates to:
  /// **'This slip was already received.'**
  String get cashAlreadyReceived;

  /// No description provided for @cashReceiptRejected.
  ///
  /// In en, this message translates to:
  /// **'The count broke a cash rule. Check the amounts and try again.'**
  String get cashReceiptRejected;

  /// No description provided for @cashInboxCodeHelp.
  ///
  /// In en, this message translates to:
  /// **'The code printed on the slip proves the paper is in hand.'**
  String get cashInboxCodeHelp;

  /// No description provided for @cashReopen.
  ///
  /// In en, this message translates to:
  /// **'Reopen the day'**
  String get cashReopen;

  /// No description provided for @cashReopenTitle.
  ///
  /// In en, this message translates to:
  /// **'Reopen this cash day?'**
  String get cashReopenTitle;

  /// No description provided for @cashReopenBody.
  ///
  /// In en, this message translates to:
  /// **'The day returns to open and the old slip is superseded. The reason goes into the audit record.'**
  String get cashReopenBody;

  /// No description provided for @cashReopenReason.
  ///
  /// In en, this message translates to:
  /// **'Reason for reopening'**
  String get cashReopenReason;

  /// No description provided for @cashReopenConfirm.
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get cashReopenConfirm;

  /// No description provided for @cashReopenDone.
  ///
  /// In en, this message translates to:
  /// **'The day is open again. Correct it and close it again.'**
  String get cashReopenDone;

  /// No description provided for @cashReopenNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'Only a closed or disputed day can be reopened.'**
  String get cashReopenNotAllowed;

  /// No description provided for @cashVerifyTitle.
  ///
  /// In en, this message translates to:
  /// **'Check a printed slip'**
  String get cashVerifyTitle;

  /// No description provided for @cashVerifySlipNo.
  ///
  /// In en, this message translates to:
  /// **'Slip number'**
  String get cashVerifySlipNo;

  /// No description provided for @cashVerifyCode.
  ///
  /// In en, this message translates to:
  /// **'Verification code'**
  String get cashVerifyCode;

  /// No description provided for @cashVerifyAction.
  ///
  /// In en, this message translates to:
  /// **'Check the code'**
  String get cashVerifyAction;

  /// No description provided for @cashVerifyValid.
  ///
  /// In en, this message translates to:
  /// **'The code matches this slip.'**
  String get cashVerifyValid;

  /// No description provided for @cashVerifyInvalid.
  ///
  /// In en, this message translates to:
  /// **'The code does not match this slip.'**
  String get cashVerifyInvalid;

  /// No description provided for @cashVerifyCodeRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the slip number and the printed code.'**
  String get cashVerifyCodeRequired;

  /// No description provided for @cashExpenseTitle.
  ///
  /// In en, this message translates to:
  /// **'Drawer expenses'**
  String get cashExpenseTitle;

  /// No description provided for @cashExpenseNoCategory.
  ///
  /// In en, this message translates to:
  /// **'This branch has no expense category. Ask the office to add one.'**
  String get cashExpenseNoCategory;

  /// No description provided for @cashExpenseCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get cashExpenseCategory;

  /// No description provided for @cashExpenseCap.
  ///
  /// In en, this message translates to:
  /// **'cap {amount}'**
  String cashExpenseCap(String amount);

  /// No description provided for @cashExpenseAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get cashExpenseAmount;

  /// No description provided for @cashExpenseNote.
  ///
  /// In en, this message translates to:
  /// **'Note (optional)'**
  String get cashExpenseNote;

  /// No description provided for @cashExpenseAdd.
  ///
  /// In en, this message translates to:
  /// **'Add expense'**
  String get cashExpenseAdd;

  /// No description provided for @cashExpenseAdded.
  ///
  /// In en, this message translates to:
  /// **'Expense added.'**
  String get cashExpenseAdded;

  /// No description provided for @cashExpenseRecorded.
  ///
  /// In en, this message translates to:
  /// **'Recorded, no approval needed.'**
  String get cashExpenseRecorded;

  /// No description provided for @cashExpenseAwaiting.
  ///
  /// In en, this message translates to:
  /// **'Waits for approval. It does not reduce the handover yet.'**
  String get cashExpenseAwaiting;

  /// No description provided for @cashExpenseApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved.'**
  String get cashExpenseApproved;

  /// No description provided for @cashExpenseRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected. It does not reduce the handover.'**
  String get cashExpenseRejected;

  /// No description provided for @cashExpenseApprove.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get cashExpenseApprove;

  /// No description provided for @cashExpenseReject.
  ///
  /// In en, this message translates to:
  /// **'Reject'**
  String get cashExpenseReject;

  /// No description provided for @cashExpenseDecisionReason.
  ///
  /// In en, this message translates to:
  /// **'Reason for the decision'**
  String get cashExpenseDecisionReason;

  /// No description provided for @cashExpenseDecisionReasonRequired.
  ///
  /// In en, this message translates to:
  /// **'A rejection needs a short reason.'**
  String get cashExpenseDecisionReasonRequired;

  /// No description provided for @cashExpensePendingClose.
  ///
  /// In en, this message translates to:
  /// **'An expense still waits for approval. Approve or reject it before the close.'**
  String get cashExpensePendingClose;

  /// No description provided for @cashExpenseCategoryInvalid.
  ///
  /// In en, this message translates to:
  /// **'That expense category is not active in this branch.'**
  String get cashExpenseCategoryInvalid;

  /// No description provided for @cashExpensePhotoRequired.
  ///
  /// In en, this message translates to:
  /// **'This expense category needs a photo.'**
  String get cashExpensePhotoRequired;

  /// No description provided for @cashExpenseSelfDecision.
  ///
  /// In en, this message translates to:
  /// **'The person who entered the expense cannot approve or reject it.'**
  String get cashExpenseSelfDecision;

  /// No description provided for @cashExpenseAlreadyDecided.
  ///
  /// In en, this message translates to:
  /// **'This expense already has a different decision.'**
  String get cashExpenseAlreadyDecided;

  /// No description provided for @cashExpenseLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The expense categories did not load.'**
  String get cashExpenseLoadFailed;

  /// No description provided for @cashExpensePhotoTake.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get cashExpensePhotoTake;

  /// No description provided for @cashExpensePhotoRetake.
  ///
  /// In en, this message translates to:
  /// **'Take another photo'**
  String get cashExpensePhotoRetake;

  /// No description provided for @cashExpensePhotoReady.
  ///
  /// In en, this message translates to:
  /// **'A photo is ready to send.'**
  String get cashExpensePhotoReady;

  /// No description provided for @cashExpensePhotoNeeded.
  ///
  /// In en, this message translates to:
  /// **'This category needs a photo. Take one before you add the expense.'**
  String get cashExpensePhotoNeeded;

  /// No description provided for @cashExpensePhotoAttached.
  ///
  /// In en, this message translates to:
  /// **'Photo ready.'**
  String get cashExpensePhotoAttached;

  /// No description provided for @cashExpensePhotoInvalid.
  ///
  /// In en, this message translates to:
  /// **'The photo was refused. Use a JPEG, PNG or WebP image under 5 MB.'**
  String get cashExpensePhotoInvalid;

  /// No description provided for @cashReopenApprover.
  ///
  /// In en, this message translates to:
  /// **'Approver'**
  String get cashReopenApprover;

  /// No description provided for @cashReopenApproverHelp.
  ///
  /// In en, this message translates to:
  /// **'Pick an active staff member of this branch. The same person cannot reopen and approve.'**
  String get cashReopenApproverHelp;

  /// No description provided for @cashReopenApproverRequired.
  ///
  /// In en, this message translates to:
  /// **'Choose a second person.'**
  String get cashReopenApproverRequired;

  /// No description provided for @cashReopenNoApprover.
  ///
  /// In en, this message translates to:
  /// **'No active staff member is available to approve. Ask the office to add one.'**
  String get cashReopenNoApprover;

  /// No description provided for @cashReopenDualRequired.
  ///
  /// In en, this message translates to:
  /// **'A second, different person must approve this reopen.'**
  String get cashReopenDualRequired;

  /// No description provided for @cashApprovalsOpen.
  ///
  /// In en, this message translates to:
  /// **'Approvals'**
  String get cashApprovalsOpen;

  /// No description provided for @cashApprovalsTitle.
  ///
  /// In en, this message translates to:
  /// **'Expense approvals'**
  String get cashApprovalsTitle;

  /// No description provided for @cashApprovalsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Above-limit drawer expenses that wait for a second person across this branch.'**
  String get cashApprovalsSubtitle;

  /// No description provided for @cashApprovalsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No expense waits'**
  String get cashApprovalsEmptyTitle;

  /// No description provided for @cashApprovalsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'An above-limit expense appears here for a second person to approve or reject.'**
  String get cashApprovalsEmptyBody;

  /// No description provided for @cashApprovalsEnteredBy.
  ///
  /// In en, this message translates to:
  /// **'Entered by'**
  String get cashApprovalsEnteredBy;

  /// No description provided for @cashHistoryOpen.
  ///
  /// In en, this message translates to:
  /// **'Cash history'**
  String get cashHistoryOpen;

  /// No description provided for @cashHistoryTitle.
  ///
  /// In en, this message translates to:
  /// **'Cash day history'**
  String get cashHistoryTitle;

  /// No description provided for @cashHistorySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Closed and disputed days with their variances and receipt approvers. This list never changes a day.'**
  String get cashHistorySubtitle;

  /// No description provided for @cashHistoryEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No closed day yet'**
  String get cashHistoryEmptyTitle;

  /// No description provided for @cashHistoryEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'When a day closes, it appears here with its count and approver.'**
  String get cashHistoryEmptyBody;

  /// No description provided for @cashHistoryTotal.
  ///
  /// In en, this message translates to:
  /// **'Handed over'**
  String get cashHistoryTotal;

  /// No description provided for @cashHistoryCounted.
  ///
  /// In en, this message translates to:
  /// **'Counted'**
  String get cashHistoryCounted;

  /// No description provided for @cashHistoryVariance.
  ///
  /// In en, this message translates to:
  /// **'Difference'**
  String get cashHistoryVariance;

  /// No description provided for @cashHistoryApprover.
  ///
  /// In en, this message translates to:
  /// **'Approved by'**
  String get cashHistoryApprover;

  /// No description provided for @cashHistoryNoReceipt.
  ///
  /// In en, this message translates to:
  /// **'not counted yet'**
  String get cashHistoryNoReceipt;

  /// No description provided for @cashToHandOver.
  ///
  /// In en, this message translates to:
  /// **'To hand over'**
  String get cashToHandOver;

  /// No description provided for @cashExpenseQueuedBeforeClose.
  ///
  /// In en, this message translates to:
  /// **'Queued expenses send first, then the day close. The close is saved in the waiting list.'**
  String get cashExpenseQueuedBeforeClose;

  /// No description provided for @cashHistoryAccepted.
  ///
  /// In en, this message translates to:
  /// **'Accepted'**
  String get cashHistoryAccepted;

  /// No description provided for @cashHistoryWithVariance.
  ///
  /// In en, this message translates to:
  /// **'Accepted with a difference'**
  String get cashHistoryWithVariance;

  /// No description provided for @cashHistoryDisputed.
  ///
  /// In en, this message translates to:
  /// **'Disputed'**
  String get cashHistoryDisputed;

  /// No description provided for @cashPhotoView.
  ///
  /// In en, this message translates to:
  /// **'View photo'**
  String get cashPhotoView;

  /// No description provided for @cashPhotoTitle.
  ///
  /// In en, this message translates to:
  /// **'Expense photo'**
  String get cashPhotoTitle;

  /// No description provided for @cashPhotoLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The photo did not load.'**
  String get cashPhotoLoadFailed;

  /// No description provided for @cashPhotoClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get cashPhotoClose;

  /// No description provided for @cashHistoryExpenses.
  ///
  /// In en, this message translates to:
  /// **'Expenses'**
  String get cashHistoryExpenses;

  /// No description provided for @cashHistoryHideExpenses.
  ///
  /// In en, this message translates to:
  /// **'Hide expenses'**
  String get cashHistoryHideExpenses;

  /// No description provided for @cashHistoryNoExpenses.
  ///
  /// In en, this message translates to:
  /// **'No expense on this day.'**
  String get cashHistoryNoExpenses;

  /// No description provided for @cashHistoryExpensesFailed.
  ///
  /// In en, this message translates to:
  /// **'The expenses did not load.'**
  String get cashHistoryExpensesFailed;

  /// No description provided for @cashExpenseQueued.
  ///
  /// In en, this message translates to:
  /// **'The server did not answer. The expense and its photo are saved on this device and will send later.'**
  String get cashExpenseQueued;

  /// No description provided for @cashExpenseQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Expenses waiting to send'**
  String get cashExpenseQueueTitle;

  /// No description provided for @cashExpenseQueueFull.
  ///
  /// In en, this message translates to:
  /// **'The offline expense list is full. Send the waiting expenses first.'**
  String get cashExpenseQueueFull;

  /// No description provided for @cashExpensePhotoTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This photo is too large to keep on this device. Add the expense when the connection returns.'**
  String get cashExpensePhotoTooLarge;

  /// No description provided for @cashIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Incomplete'**
  String get cashIncomplete;

  /// No description provided for @cashExpensesNotLoaded.
  ///
  /// In en, this message translates to:
  /// **'The expenses did not load. The hand-over figure is incomplete.'**
  String get cashExpensesNotLoaded;

  /// No description provided for @navAdmissions.
  ///
  /// In en, this message translates to:
  /// **'Admissions'**
  String get navAdmissions;

  /// No description provided for @admissionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Admissions'**
  String get admissionsTitle;

  /// No description provided for @admissionsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Enquiries, stages, merit, fees quotes and admission packs.'**
  String get admissionsSubtitle;

  /// No description provided for @admissionsTabInbox.
  ///
  /// In en, this message translates to:
  /// **'Inbox'**
  String get admissionsTabInbox;

  /// No description provided for @admissionsTabPipeline.
  ///
  /// In en, this message translates to:
  /// **'Pipeline'**
  String get admissionsTabPipeline;

  /// No description provided for @admissionsTabMerit.
  ///
  /// In en, this message translates to:
  /// **'Merit'**
  String get admissionsTabMerit;

  /// No description provided for @admissionsNewEnquiry.
  ///
  /// In en, this message translates to:
  /// **'New enquiry'**
  String get admissionsNewEnquiry;

  /// No description provided for @admissionsSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search child, reference or phone'**
  String get admissionsSearchHint;

  /// No description provided for @admissionsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No enquiries yet'**
  String get admissionsEmptyTitle;

  /// No description provided for @admissionsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Enquiries captured at the desk appear here.'**
  String get admissionsEmptyBody;

  /// No description provided for @admissionsErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Admissions did not load'**
  String get admissionsErrorTitle;

  /// No description provided for @admissionsRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get admissionsRetry;

  /// No description provided for @admissionsOfflinePending.
  ///
  /// In en, this message translates to:
  /// **'Waiting to send'**
  String get admissionsOfflinePending;

  /// No description provided for @admissionsSendWaiting.
  ///
  /// In en, this message translates to:
  /// **'Send waiting'**
  String get admissionsSendWaiting;

  /// No description provided for @admissionsSaved.
  ///
  /// In en, this message translates to:
  /// **'Enquiry saved'**
  String get admissionsSaved;

  /// No description provided for @admissionsSavedOffline.
  ///
  /// In en, this message translates to:
  /// **'Saved on this device. It will send when the connection returns.'**
  String get admissionsSavedOffline;

  /// No description provided for @admissionsOfflineReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Showing the last loaded list. Changes need a connection.'**
  String get admissionsOfflineReadOnly;

  /// No description provided for @admissionsNoWrite.
  ///
  /// In en, this message translates to:
  /// **'Read-only access'**
  String get admissionsNoWrite;

  /// No description provided for @admissionsDetail.
  ///
  /// In en, this message translates to:
  /// **'Enquiry'**
  String get admissionsDetail;

  /// No description provided for @admissionsHistory.
  ///
  /// In en, this message translates to:
  /// **'Stage history'**
  String get admissionsHistory;

  /// No description provided for @admissionsChangeStage.
  ///
  /// In en, this message translates to:
  /// **'Change stage'**
  String get admissionsChangeStage;

  /// No description provided for @admissionsReasonLabel.
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get admissionsReasonLabel;

  /// No description provided for @admissionsReasonRequired.
  ///
  /// In en, this message translates to:
  /// **'Add a reason before changing the stage.'**
  String get admissionsReasonRequired;

  /// No description provided for @admissionsAdvance.
  ///
  /// In en, this message translates to:
  /// **'Move to'**
  String get admissionsAdvance;

  /// No description provided for @admissionsQuoteTitle.
  ///
  /// In en, this message translates to:
  /// **'Fees quote'**
  String get admissionsQuoteTitle;

  /// No description provided for @admissionsQuoteClass.
  ///
  /// In en, this message translates to:
  /// **'Class'**
  String get admissionsQuoteClass;

  /// No description provided for @admissionsQuoteSibling.
  ///
  /// In en, this message translates to:
  /// **'Sibling discount (10%)'**
  String get admissionsQuoteSibling;

  /// No description provided for @admissionsQuoteScholarship.
  ///
  /// In en, this message translates to:
  /// **'Scholarship %'**
  String get admissionsQuoteScholarship;

  /// No description provided for @admissionsQuoteGet.
  ///
  /// In en, this message translates to:
  /// **'Get quote'**
  String get admissionsQuoteGet;

  /// No description provided for @admissionsQuoteMonthly.
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get admissionsQuoteMonthly;

  /// No description provided for @admissionsQuoteOneTime.
  ///
  /// In en, this message translates to:
  /// **'One-time'**
  String get admissionsQuoteOneTime;

  /// No description provided for @admissionsQuoteDiscount.
  ///
  /// In en, this message translates to:
  /// **'Discount'**
  String get admissionsQuoteDiscount;

  /// No description provided for @admissionsQuoteWhatsApp.
  ///
  /// In en, this message translates to:
  /// **'WhatsApp message'**
  String get admissionsQuoteWhatsApp;

  /// No description provided for @admissionsQuoteCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy message'**
  String get admissionsQuoteCopy;

  /// No description provided for @admissionsQuoteCopied.
  ///
  /// In en, this message translates to:
  /// **'WhatsApp message copied'**
  String get admissionsQuoteCopied;

  /// No description provided for @admissionsQuoteOfflineCached.
  ///
  /// In en, this message translates to:
  /// **'Offline. Showing the last quote for this class.'**
  String get admissionsQuoteOfflineCached;

  /// No description provided for @admissionsPackTitle.
  ///
  /// In en, this message translates to:
  /// **'Admission pack'**
  String get admissionsPackTitle;

  /// No description provided for @admissionsPackOpen.
  ///
  /// In en, this message translates to:
  /// **'View admission pack'**
  String get admissionsPackOpen;

  /// No description provided for @admissionsPackPrice.
  ///
  /// In en, this message translates to:
  /// **'Form price'**
  String get admissionsPackPrice;

  /// No description provided for @admissionsBooks.
  ///
  /// In en, this message translates to:
  /// **'Books'**
  String get admissionsBooks;

  /// No description provided for @admissionsUniforms.
  ///
  /// In en, this message translates to:
  /// **'Uniforms'**
  String get admissionsUniforms;

  /// No description provided for @admissionsChecklist.
  ///
  /// In en, this message translates to:
  /// **'Documents checklist'**
  String get admissionsChecklist;

  /// No description provided for @admissionsDeclaration.
  ///
  /// In en, this message translates to:
  /// **'Declaration'**
  String get admissionsDeclaration;

  /// No description provided for @admissionsPhoto.
  ///
  /// In en, this message translates to:
  /// **'Student photo'**
  String get admissionsPhoto;

  /// No description provided for @admissionsPackOrder.
  ///
  /// In en, this message translates to:
  /// **'Order'**
  String get admissionsPackOrder;

  /// No description provided for @admissionsFamilyMatches.
  ///
  /// In en, this message translates to:
  /// **'Matching families'**
  String get admissionsFamilyMatches;

  /// No description provided for @admissionsFamilyNone.
  ///
  /// In en, this message translates to:
  /// **'No existing family matches this phone or CNIC.'**
  String get admissionsFamilyNone;

  /// No description provided for @admissionsLinkFamily.
  ///
  /// In en, this message translates to:
  /// **'Link this family'**
  String get admissionsLinkFamily;

  /// No description provided for @admissionsLinkedFamily.
  ///
  /// In en, this message translates to:
  /// **'Linked to family'**
  String get admissionsLinkedFamily;

  /// No description provided for @admissionsStartNewFamily.
  ///
  /// In en, this message translates to:
  /// **'Create a new family'**
  String get admissionsStartNewFamily;

  /// No description provided for @admissionsChildName.
  ///
  /// In en, this message translates to:
  /// **'Child name'**
  String get admissionsChildName;

  /// No description provided for @admissionsChildNameUrdu.
  ///
  /// In en, this message translates to:
  /// **'Child name (Urdu)'**
  String get admissionsChildNameUrdu;

  /// No description provided for @admissionsGuardianName.
  ///
  /// In en, this message translates to:
  /// **'Guardian name'**
  String get admissionsGuardianName;

  /// No description provided for @admissionsPhone.
  ///
  /// In en, this message translates to:
  /// **'Guardian phone (+92...)'**
  String get admissionsPhone;

  /// No description provided for @admissionsCnic.
  ///
  /// In en, this message translates to:
  /// **'Guardian CNIC (optional)'**
  String get admissionsCnic;

  /// No description provided for @admissionsClass.
  ///
  /// In en, this message translates to:
  /// **'Class'**
  String get admissionsClass;

  /// No description provided for @admissionsAcademicYear.
  ///
  /// In en, this message translates to:
  /// **'Academic year'**
  String get admissionsAcademicYear;

  /// No description provided for @admissionsNotes.
  ///
  /// In en, this message translates to:
  /// **'Notes (optional)'**
  String get admissionsNotes;

  /// No description provided for @admissionsSource.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get admissionsSource;

  /// No description provided for @admissionsNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get admissionsNext;

  /// No description provided for @admissionsBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get admissionsBack;

  /// No description provided for @admissionsSubmit.
  ///
  /// In en, this message translates to:
  /// **'Save enquiry'**
  String get admissionsSubmit;

  /// No description provided for @admissionsStepChild.
  ///
  /// In en, this message translates to:
  /// **'Child'**
  String get admissionsStepChild;

  /// No description provided for @admissionsStepGuardian.
  ///
  /// In en, this message translates to:
  /// **'Guardian'**
  String get admissionsStepGuardian;

  /// No description provided for @admissionsStepReview.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get admissionsStepReview;

  /// No description provided for @admissionsChildRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the child name and class.'**
  String get admissionsChildRequired;

  /// No description provided for @admissionsGuardianRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the guardian name and phone.'**
  String get admissionsGuardianRequired;

  /// No description provided for @admissionsDuplicatePhone.
  ///
  /// In en, this message translates to:
  /// **'This phone is already used by an enquiry'**
  String get admissionsDuplicatePhone;

  /// No description provided for @admissionsDuplicatePhoneHelp.
  ///
  /// In en, this message translates to:
  /// **'Open the existing enquiry or link its family to add a sibling.'**
  String get admissionsDuplicatePhoneHelp;

  /// No description provided for @admissionsScoresTitle.
  ///
  /// In en, this message translates to:
  /// **'Scores'**
  String get admissionsScoresTitle;

  /// No description provided for @admissionsAddScore.
  ///
  /// In en, this message translates to:
  /// **'Add score'**
  String get admissionsAddScore;

  /// No description provided for @admissionsScoreKind.
  ///
  /// In en, this message translates to:
  /// **'Kind'**
  String get admissionsScoreKind;

  /// No description provided for @admissionsScoreValue.
  ///
  /// In en, this message translates to:
  /// **'Score (out of 100)'**
  String get admissionsScoreValue;

  /// No description provided for @admissionsScoreTest.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get admissionsScoreTest;

  /// No description provided for @admissionsScoreInterview.
  ///
  /// In en, this message translates to:
  /// **'Interview'**
  String get admissionsScoreInterview;

  /// No description provided for @admissionsStageEnquiry.
  ///
  /// In en, this message translates to:
  /// **'Enquiry'**
  String get admissionsStageEnquiry;

  /// No description provided for @admissionsStageTest.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get admissionsStageTest;

  /// No description provided for @admissionsStageResult.
  ///
  /// In en, this message translates to:
  /// **'Result'**
  String get admissionsStageResult;

  /// No description provided for @admissionsStageAdmission.
  ///
  /// In en, this message translates to:
  /// **'Admission'**
  String get admissionsStageAdmission;

  /// No description provided for @admissionsStageFeePaid.
  ///
  /// In en, this message translates to:
  /// **'Fee paid'**
  String get admissionsStageFeePaid;

  /// No description provided for @admissionsStageLost.
  ///
  /// In en, this message translates to:
  /// **'Lost'**
  String get admissionsStageLost;

  /// No description provided for @admissionsStageCount.
  ///
  /// In en, this message translates to:
  /// **'In stage'**
  String get admissionsStageCount;

  /// No description provided for @admissionsMeritEmpty.
  ///
  /// In en, this message translates to:
  /// **'No scores entered yet'**
  String get admissionsMeritEmpty;

  /// No description provided for @admissionsFamilyShare.
  ///
  /// In en, this message translates to:
  /// **'Family and guardian shared'**
  String get admissionsFamilyShare;

  /// No description provided for @admissionsReminders.
  ///
  /// In en, this message translates to:
  /// **'Reminders'**
  String get admissionsReminders;

  /// No description provided for @admissionsReminderOverdue.
  ///
  /// In en, this message translates to:
  /// **'overdue'**
  String get admissionsReminderOverdue;

  /// No description provided for @admissionsFollowUp.
  ///
  /// In en, this message translates to:
  /// **'Follow-up'**
  String get admissionsFollowUp;

  /// No description provided for @admissionsFollowUpColumn.
  ///
  /// In en, this message translates to:
  /// **'Follow-up'**
  String get admissionsFollowUpColumn;

  /// No description provided for @admissionsSetFollowUp.
  ///
  /// In en, this message translates to:
  /// **'Set follow-up'**
  String get admissionsSetFollowUp;

  /// No description provided for @admissionsFollowUpNote.
  ///
  /// In en, this message translates to:
  /// **'Follow-up note'**
  String get admissionsFollowUpNote;

  /// No description provided for @admissionsFollowUpToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get admissionsFollowUpToday;

  /// No description provided for @admissionsFollowUpTomorrow.
  ///
  /// In en, this message translates to:
  /// **'Tomorrow'**
  String get admissionsFollowUpTomorrow;

  /// No description provided for @admissionsFollowUpClear.
  ///
  /// In en, this message translates to:
  /// **'Clear follow-up'**
  String get admissionsFollowUpClear;

  /// No description provided for @admissionsCall.
  ///
  /// In en, this message translates to:
  /// **'Call'**
  String get admissionsCall;

  /// No description provided for @admissionsWhatsApp.
  ///
  /// In en, this message translates to:
  /// **'WhatsApp'**
  String get admissionsWhatsApp;

  /// No description provided for @admissionsWhatsAppMessage.
  ///
  /// In en, this message translates to:
  /// **'Hello, about the admission enquiry for'**
  String get admissionsWhatsAppMessage;

  /// No description provided for @admissionsConvert.
  ///
  /// In en, this message translates to:
  /// **'Convert to admission'**
  String get admissionsConvert;

  /// No description provided for @admissionsConverted.
  ///
  /// In en, this message translates to:
  /// **'Converted to admission'**
  String get admissionsConverted;

  /// No description provided for @admissionsDragHint.
  ///
  /// In en, this message translates to:
  /// **'Drag a card to the next stage'**
  String get admissionsDragHint;

  /// No description provided for @admissionsPrintPdf.
  ///
  /// In en, this message translates to:
  /// **'Print / save PDF'**
  String get admissionsPrintPdf;

  /// No description provided for @admissionsPdfDone.
  ///
  /// In en, this message translates to:
  /// **'PDF sent to the printer'**
  String get admissionsPdfDone;

  /// No description provided for @admissionsPdfFailed.
  ///
  /// In en, this message translates to:
  /// **'PDF failed'**
  String get admissionsPdfFailed;

  /// No description provided for @admissionsPackQr.
  ///
  /// In en, this message translates to:
  /// **'Return tracking QR'**
  String get admissionsPackQr;

  /// No description provided for @admissionsQuoteUrduPdf.
  ///
  /// In en, this message translates to:
  /// **'Urdu PDF'**
  String get admissionsQuoteUrduPdf;

  /// No description provided for @admissionsQuotePrintPdf.
  ///
  /// In en, this message translates to:
  /// **'Print Urdu PDF'**
  String get admissionsQuotePrintPdf;

  /// No description provided for @admissionsQuoteShareWhatsApp.
  ///
  /// In en, this message translates to:
  /// **'Share on WhatsApp'**
  String get admissionsQuoteShareWhatsApp;

  /// No description provided for @admissionsSlaOverdue.
  ///
  /// In en, this message translates to:
  /// **'SLA overdue'**
  String get admissionsSlaOverdue;

  /// No description provided for @admissionsNoReminders.
  ///
  /// In en, this message translates to:
  /// **'No follow-ups due'**
  String get admissionsNoReminders;

  /// No description provided for @admissionsPrintPack.
  ///
  /// In en, this message translates to:
  /// **'Print admission pack'**
  String get admissionsPrintPack;

  /// No description provided for @admissionsPreviousSchool.
  ///
  /// In en, this message translates to:
  /// **'Previous school'**
  String get admissionsPreviousSchool;

  /// No description provided for @lifecycleTitle.
  ///
  /// In en, this message translates to:
  /// **'Lifecycle, graduation and alumni'**
  String get lifecycleTitle;

  /// No description provided for @lifecycleCached.
  ///
  /// In en, this message translates to:
  /// **'Showing the saved snapshot. It is not live; changes are queued on this device.'**
  String get lifecycleCached;

  /// No description provided for @lifecycleCachedFrom.
  ///
  /// In en, this message translates to:
  /// **'Showing the saved snapshot from {at}. It is not live; changes are queued on this device.'**
  String lifecycleCachedFrom(String at);

  /// No description provided for @lifecycleReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only: your role can view lifecycle records but not change them.'**
  String get lifecycleReadOnly;

  /// No description provided for @lifecycleConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change. Review the record and try again.'**
  String get lifecycleConflict;

  /// No description provided for @lifecycleQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 change waiting to be sent.} other{{count} changes waiting to be sent.}}'**
  String lifecycleQueued(int count);

  /// No description provided for @lifecycleNoticeQueued.
  ///
  /// In en, this message translates to:
  /// **'Saved on this device. It will be sent in order when the connection returns.'**
  String get lifecycleNoticeQueued;

  /// No description provided for @lifecycleNoticeOffline.
  ///
  /// In en, this message translates to:
  /// **'No connection. The change is kept in the outbox and will be sent later.'**
  String get lifecycleNoticeOffline;

  /// No description provided for @lifecycleNoticeStillOffline.
  ///
  /// In en, this message translates to:
  /// **'Still no connection. The queued changes stay on this device.'**
  String get lifecycleNoticeStillOffline;

  /// No description provided for @lifecycleNoticeQueuedSent.
  ///
  /// In en, this message translates to:
  /// **'Queued changes sent.'**
  String get lifecycleNoticeQueuedSent;

  /// No description provided for @lifecycleRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get lifecycleRetry;

  /// No description provided for @lifecycleFlush.
  ///
  /// In en, this message translates to:
  /// **'Send queued changes'**
  String get lifecycleFlush;

  /// No description provided for @lifecycleEmpty.
  ///
  /// In en, this message translates to:
  /// **'No lifecycle records yet. Register a person to start.'**
  String get lifecycleEmpty;

  /// No description provided for @lifecycleWindows.
  ///
  /// In en, this message translates to:
  /// **'Windows'**
  String get lifecycleWindows;

  /// No description provided for @lifecycleWindowsSummary.
  ///
  /// In en, this message translates to:
  /// **'Grace window: {grace} days. Undo window: {undo} days.'**
  String lifecycleWindowsSummary(int grace, int undo);

  /// No description provided for @lifecycleGraceDays.
  ///
  /// In en, this message translates to:
  /// **'Grace days'**
  String get lifecycleGraceDays;

  /// No description provided for @lifecycleUndoDays.
  ///
  /// In en, this message translates to:
  /// **'Undo days'**
  String get lifecycleUndoDays;

  /// No description provided for @lifecycleSaveWindows.
  ///
  /// In en, this message translates to:
  /// **'Save windows'**
  String get lifecycleSaveWindows;

  /// No description provided for @lifecyclePeople.
  ///
  /// In en, this message translates to:
  /// **'People lifecycle'**
  String get lifecyclePeople;

  /// No description provided for @lifecycleNoPeople.
  ///
  /// In en, this message translates to:
  /// **'No people yet.'**
  String get lifecycleNoPeople;

  /// No description provided for @lifecycleCohort.
  ///
  /// In en, this message translates to:
  /// **'Cohort'**
  String get lifecycleCohort;

  /// No description provided for @lifecycleEffective.
  ///
  /// In en, this message translates to:
  /// **'Effective'**
  String get lifecycleEffective;

  /// No description provided for @lifecycleGraceUntil.
  ///
  /// In en, this message translates to:
  /// **'Grace until'**
  String get lifecycleGraceUntil;

  /// No description provided for @lifecycleLoginBanned.
  ///
  /// In en, this message translates to:
  /// **'Login access banned.'**
  String get lifecycleLoginBanned;

  /// No description provided for @lifecycleIdentifierRetired.
  ///
  /// In en, this message translates to:
  /// **'Student identifier retired.'**
  String get lifecycleIdentifierRetired;

  /// No description provided for @lifecycleParentAccessEnded.
  ///
  /// In en, this message translates to:
  /// **'Parent access ended.'**
  String get lifecycleParentAccessEnded;

  /// No description provided for @lifecycleClearance.
  ///
  /// In en, this message translates to:
  /// **'Clearance'**
  String get lifecycleClearance;

  /// No description provided for @lifecycleDuesPending.
  ///
  /// In en, this message translates to:
  /// **'dues pending'**
  String get lifecycleDuesPending;

  /// No description provided for @lifecycleHold.
  ///
  /// In en, this message translates to:
  /// **'hold'**
  String get lifecycleHold;

  /// No description provided for @lifecycleHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get lifecycleHistory;

  /// No description provided for @lifecycleRegisterPerson.
  ///
  /// In en, this message translates to:
  /// **'Register person'**
  String get lifecycleRegisterPerson;

  /// No description provided for @lifecycleKind.
  ///
  /// In en, this message translates to:
  /// **'Kind (student/staff)'**
  String get lifecycleKind;

  /// No description provided for @lifecycleReference.
  ///
  /// In en, this message translates to:
  /// **'Reference'**
  String get lifecycleReference;

  /// No description provided for @lifecycleDuesOutstanding.
  ///
  /// In en, this message translates to:
  /// **'Dues outstanding (minor)'**
  String get lifecycleDuesOutstanding;

  /// No description provided for @lifecycleClearanceHold.
  ///
  /// In en, this message translates to:
  /// **'Clearance hold'**
  String get lifecycleClearanceHold;

  /// No description provided for @lifecycleRegister.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get lifecycleRegister;

  /// No description provided for @lifecycleApplyTransitionHeading.
  ///
  /// In en, this message translates to:
  /// **'Apply transition or undo'**
  String get lifecycleApplyTransitionHeading;

  /// No description provided for @lifecyclePersonId.
  ///
  /// In en, this message translates to:
  /// **'Person id'**
  String get lifecyclePersonId;

  /// No description provided for @lifecycleToState.
  ///
  /// In en, this message translates to:
  /// **'To state'**
  String get lifecycleToState;

  /// No description provided for @lifecycleEffectiveDate.
  ///
  /// In en, this message translates to:
  /// **'Effective date (YYYY-MM-DD)'**
  String get lifecycleEffectiveDate;

  /// No description provided for @lifecycleReason.
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get lifecycleReason;

  /// No description provided for @lifecycleApplyTransition.
  ///
  /// In en, this message translates to:
  /// **'Apply transition'**
  String get lifecycleApplyTransition;

  /// No description provided for @lifecycleTransitionId.
  ///
  /// In en, this message translates to:
  /// **'Transition id'**
  String get lifecycleTransitionId;

  /// No description provided for @lifecycleUndoReason.
  ///
  /// In en, this message translates to:
  /// **'Undo reason'**
  String get lifecycleUndoReason;

  /// No description provided for @lifecycleUndoTransition.
  ///
  /// In en, this message translates to:
  /// **'Undo transition'**
  String get lifecycleUndoTransition;

  /// No description provided for @lifecycleSettingsSaved.
  ///
  /// In en, this message translates to:
  /// **'Windows saved.'**
  String get lifecycleSettingsSaved;

  /// No description provided for @lifecyclePersonRegistered.
  ///
  /// In en, this message translates to:
  /// **'Person registered.'**
  String get lifecyclePersonRegistered;

  /// No description provided for @lifecycleTransitionApplied.
  ///
  /// In en, this message translates to:
  /// **'Transition applied. Its history entry is kept.'**
  String get lifecycleTransitionApplied;

  /// No description provided for @lifecycleTransitionUndone.
  ///
  /// In en, this message translates to:
  /// **'Transition undone; a correction entry was appended.'**
  String get lifecycleTransitionUndone;

  /// No description provided for @lifecycleGraduation.
  ///
  /// In en, this message translates to:
  /// **'Graduation'**
  String get lifecycleGraduation;

  /// No description provided for @lifecyclePreviewDryRun.
  ///
  /// In en, this message translates to:
  /// **'Preview dry run'**
  String get lifecyclePreviewDryRun;

  /// No description provided for @lifecycleDryRunSaved.
  ///
  /// In en, this message translates to:
  /// **'Dry run saved. Nothing was changed.'**
  String get lifecycleDryRunSaved;

  /// No description provided for @lifecycleDryRunResult.
  ///
  /// In en, this message translates to:
  /// **'Dry run {id}: {ready} ready, {blocked} blocked.'**
  String lifecycleDryRunResult(String id, int ready, int blocked);

  /// No description provided for @lifecycleDryRunId.
  ///
  /// In en, this message translates to:
  /// **'Dry run id'**
  String get lifecycleDryRunId;

  /// No description provided for @lifecycleCommitReason.
  ///
  /// In en, this message translates to:
  /// **'Commit reason'**
  String get lifecycleCommitReason;

  /// No description provided for @lifecycleCommitGraduation.
  ///
  /// In en, this message translates to:
  /// **'Commit graduation'**
  String get lifecycleCommitGraduation;

  /// No description provided for @lifecycleGraduationCommitted.
  ///
  /// In en, this message translates to:
  /// **'Graduation committed. People are passed out and alumni invites were created.'**
  String get lifecycleGraduationCommitted;

  /// No description provided for @lifecycleOverrideBy.
  ///
  /// In en, this message translates to:
  /// **'Clearance override by (second person)'**
  String get lifecycleOverrideBy;

  /// No description provided for @lifecycleOverrideReason.
  ///
  /// In en, this message translates to:
  /// **'Override reason'**
  String get lifecycleOverrideReason;

  /// No description provided for @lifecyclePeopleUnit.
  ///
  /// In en, this message translates to:
  /// **'people'**
  String get lifecyclePeopleUnit;

  /// No description provided for @lifecycleUndoUntil.
  ///
  /// In en, this message translates to:
  /// **'undo until'**
  String get lifecycleUndoUntil;

  /// No description provided for @lifecycleClearanceOverride.
  ///
  /// In en, this message translates to:
  /// **'clearance override'**
  String get lifecycleClearanceOverride;

  /// No description provided for @lifecycleGraduationRunId.
  ///
  /// In en, this message translates to:
  /// **'Graduation run id'**
  String get lifecycleGraduationRunId;

  /// No description provided for @lifecycleUndoGraduation.
  ///
  /// In en, this message translates to:
  /// **'Undo graduation'**
  String get lifecycleUndoGraduation;

  /// No description provided for @lifecycleGraduationUndone.
  ///
  /// In en, this message translates to:
  /// **'Graduation undone inside its undo window.'**
  String get lifecycleGraduationUndone;

  /// No description provided for @lifecycleCertificates.
  ///
  /// In en, this message translates to:
  /// **'Certificates'**
  String get lifecycleCertificates;

  /// No description provided for @lifecycleNoCertificates.
  ///
  /// In en, this message translates to:
  /// **'No certificates issued yet.'**
  String get lifecycleNoCertificates;

  /// No description provided for @lifecycleDuplicate.
  ///
  /// In en, this message translates to:
  /// **'DUPLICATE'**
  String get lifecycleDuplicate;

  /// No description provided for @lifecycleCertificateType.
  ///
  /// In en, this message translates to:
  /// **'Type (leaving/character/graduation)'**
  String get lifecycleCertificateType;

  /// No description provided for @lifecycleDuplicateApprovedBy.
  ///
  /// In en, this message translates to:
  /// **'Duplicate approved by'**
  String get lifecycleDuplicateApprovedBy;

  /// No description provided for @lifecycleDuplicateReason.
  ///
  /// In en, this message translates to:
  /// **'Duplicate reason'**
  String get lifecycleDuplicateReason;

  /// No description provided for @lifecycleIssueCertificate.
  ///
  /// In en, this message translates to:
  /// **'Issue certificate'**
  String get lifecycleIssueCertificate;

  /// No description provided for @lifecycleCertificateIssued.
  ///
  /// In en, this message translates to:
  /// **'Certificate issued with a branch-unique serial.'**
  String get lifecycleCertificateIssued;

  /// No description provided for @lifecycleVerifyToken.
  ///
  /// In en, this message translates to:
  /// **'Verify token (shown once): {token}. QR: {qr}'**
  String lifecycleVerifyToken(String token, String qr);

  /// No description provided for @lifecycleAlumni.
  ///
  /// In en, this message translates to:
  /// **'Alumni and donations'**
  String get lifecycleAlumni;

  /// No description provided for @lifecycleNoAlumni.
  ///
  /// In en, this message translates to:
  /// **'No alumni records yet.'**
  String get lifecycleNoAlumni;

  /// No description provided for @lifecycleAlumniId.
  ///
  /// In en, this message translates to:
  /// **'Alumni id'**
  String get lifecycleAlumniId;

  /// No description provided for @lifecycleAmountMinor.
  ///
  /// In en, this message translates to:
  /// **'Amount (minor)'**
  String get lifecycleAmountMinor;

  /// No description provided for @lifecycleCurrency.
  ///
  /// In en, this message translates to:
  /// **'Currency'**
  String get lifecycleCurrency;

  /// No description provided for @lifecycleRecordDonation.
  ///
  /// In en, this message translates to:
  /// **'Record donation'**
  String get lifecycleRecordDonation;

  /// No description provided for @lifecycleDonationRecorded.
  ///
  /// In en, this message translates to:
  /// **'Donation posted to the ledger with a receipt; fee totals exclude it.'**
  String get lifecycleDonationRecorded;

  /// No description provided for @lifecycleFeeTotalsExcluded.
  ///
  /// In en, this message translates to:
  /// **'fee totals excluded'**
  String get lifecycleFeeTotalsExcluded;

  /// No description provided for @lifecycleJournal.
  ///
  /// In en, this message translates to:
  /// **'journal'**
  String get lifecycleJournal;

  /// No description provided for @lifecycleRetentionRules.
  ///
  /// In en, this message translates to:
  /// **'Retention rules'**
  String get lifecycleRetentionRules;

  /// No description provided for @lifecycleNoRetention.
  ///
  /// In en, this message translates to:
  /// **'No retention rules set yet.'**
  String get lifecycleNoRetention;

  /// No description provided for @lifecycleDays.
  ///
  /// In en, this message translates to:
  /// **'days'**
  String get lifecycleDays;

  /// No description provided for @lifecycleDataClass.
  ///
  /// In en, this message translates to:
  /// **'Data class'**
  String get lifecycleDataClass;

  /// No description provided for @lifecycleRetentionDays.
  ///
  /// In en, this message translates to:
  /// **'Retention days'**
  String get lifecycleRetentionDays;

  /// No description provided for @lifecycleSaveRetention.
  ///
  /// In en, this message translates to:
  /// **'Save retention'**
  String get lifecycleSaveRetention;

  /// No description provided for @lifecycleRetentionSaved.
  ///
  /// In en, this message translates to:
  /// **'Retention rule saved.'**
  String get lifecycleRetentionSaved;

  /// No description provided for @lifecyclePurges.
  ///
  /// In en, this message translates to:
  /// **'Retention purges'**
  String get lifecyclePurges;

  /// No description provided for @lifecycleNoPurges.
  ///
  /// In en, this message translates to:
  /// **'No purge requests yet.'**
  String get lifecycleNoPurges;

  /// No description provided for @lifecycleScheduledFor.
  ///
  /// In en, this message translates to:
  /// **'scheduled for'**
  String get lifecycleScheduledFor;

  /// No description provided for @lifecycleExportOffered.
  ///
  /// In en, this message translates to:
  /// **'export offered'**
  String get lifecycleExportOffered;

  /// No description provided for @lifecycleProof.
  ///
  /// In en, this message translates to:
  /// **'proof'**
  String get lifecycleProof;

  /// No description provided for @lifecycleApprovePurge.
  ///
  /// In en, this message translates to:
  /// **'Approve purge'**
  String get lifecycleApprovePurge;

  /// No description provided for @lifecyclePurgeApproved.
  ///
  /// In en, this message translates to:
  /// **'Purge approved by a second person.'**
  String get lifecyclePurgeApproved;

  /// No description provided for @lifecycleExecutePurge.
  ///
  /// In en, this message translates to:
  /// **'Execute purge'**
  String get lifecycleExecutePurge;

  /// No description provided for @lifecyclePurgeExecuted.
  ///
  /// In en, this message translates to:
  /// **'Purge executed with a recorded proof hash.'**
  String get lifecyclePurgeExecuted;

  /// No description provided for @lifecycleExportBeforePurge.
  ///
  /// In en, this message translates to:
  /// **'Export offered before purge'**
  String get lifecycleExportBeforePurge;

  /// No description provided for @lifecycleSchedulePurge.
  ///
  /// In en, this message translates to:
  /// **'Schedule purge'**
  String get lifecycleSchedulePurge;

  /// No description provided for @lifecyclePurgeScheduled.
  ///
  /// In en, this message translates to:
  /// **'Purge scheduled. It needs a second-person approval and runs only when due.'**
  String get lifecyclePurgeScheduled;

  /// No description provided for @lifecycleDenied.
  ///
  /// In en, this message translates to:
  /// **'Permission denied: your role cannot view the lifecycle records.'**
  String get lifecycleDenied;

  /// No description provided for @lifecycleYes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get lifecycleYes;

  /// No description provided for @lifecycleNo.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get lifecycleNo;

  /// No description provided for @lifecycleErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device cannot reach the server. Check the connection and try again.'**
  String get lifecycleErrorOffline;

  /// No description provided for @lifecycleErrorPermission.
  ///
  /// In en, this message translates to:
  /// **'Your role cannot do that in this branch.'**
  String get lifecycleErrorPermission;

  /// No description provided for @lifecycleErrorConflict.
  ///
  /// In en, this message translates to:
  /// **'The server refused the change because a rule was not met. Review the record and try again.'**
  String get lifecycleErrorConflict;

  /// No description provided for @lifecycleErrorNotFound.
  ///
  /// In en, this message translates to:
  /// **'The record was not found. Refresh and try again.'**
  String get lifecycleErrorNotFound;

  /// No description provided for @lifecycleErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The lifecycle request failed. Try again.'**
  String get lifecycleErrorGeneric;

  /// No description provided for @lifecycleKindStudent.
  ///
  /// In en, this message translates to:
  /// **'Student'**
  String get lifecycleKindStudent;

  /// No description provided for @lifecycleKindStaff.
  ///
  /// In en, this message translates to:
  /// **'Staff'**
  String get lifecycleKindStaff;

  /// No description provided for @lifecycleStateActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get lifecycleStateActive;

  /// No description provided for @lifecycleStateGraduating.
  ///
  /// In en, this message translates to:
  /// **'Graduating'**
  String get lifecycleStateGraduating;

  /// No description provided for @lifecycleStatePassedOut.
  ///
  /// In en, this message translates to:
  /// **'Passed out'**
  String get lifecycleStatePassedOut;

  /// No description provided for @lifecycleStateGrace.
  ///
  /// In en, this message translates to:
  /// **'Grace'**
  String get lifecycleStateGrace;

  /// No description provided for @lifecycleStateDeactivated.
  ///
  /// In en, this message translates to:
  /// **'Deactivated'**
  String get lifecycleStateDeactivated;

  /// No description provided for @lifecycleStateArchived.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get lifecycleStateArchived;

  /// No description provided for @lifecycleStateVerificationOnly.
  ///
  /// In en, this message translates to:
  /// **'Verification only'**
  String get lifecycleStateVerificationOnly;

  /// No description provided for @lifecycleStateWithdrawn.
  ///
  /// In en, this message translates to:
  /// **'Withdrawn'**
  String get lifecycleStateWithdrawn;

  /// No description provided for @lifecycleStateTransferred.
  ///
  /// In en, this message translates to:
  /// **'Transferred'**
  String get lifecycleStateTransferred;

  /// No description provided for @lifecycleGradStatusCommitted.
  ///
  /// In en, this message translates to:
  /// **'Committed'**
  String get lifecycleGradStatusCommitted;

  /// No description provided for @lifecycleGradStatusUndone.
  ///
  /// In en, this message translates to:
  /// **'Undone'**
  String get lifecycleGradStatusUndone;

  /// No description provided for @lifecycleCertTypeLeaving.
  ///
  /// In en, this message translates to:
  /// **'Leaving'**
  String get lifecycleCertTypeLeaving;

  /// No description provided for @lifecycleCertTypeCharacter.
  ///
  /// In en, this message translates to:
  /// **'Character'**
  String get lifecycleCertTypeCharacter;

  /// No description provided for @lifecycleCertTypeGraduation.
  ///
  /// In en, this message translates to:
  /// **'Graduation'**
  String get lifecycleCertTypeGraduation;

  /// No description provided for @lifecycleCertTypeBonafide.
  ///
  /// In en, this message translates to:
  /// **'Bonafide'**
  String get lifecycleCertTypeBonafide;

  /// No description provided for @lifecycleCertTypeFeeClearance.
  ///
  /// In en, this message translates to:
  /// **'Fee clearance'**
  String get lifecycleCertTypeFeeClearance;

  /// No description provided for @lifecycleCertTypeTransfer.
  ///
  /// In en, this message translates to:
  /// **'Transfer'**
  String get lifecycleCertTypeTransfer;

  /// No description provided for @lifecycleCertStatusValid.
  ///
  /// In en, this message translates to:
  /// **'Valid'**
  String get lifecycleCertStatusValid;

  /// No description provided for @lifecycleCertStatusRevoked.
  ///
  /// In en, this message translates to:
  /// **'Revoked'**
  String get lifecycleCertStatusRevoked;

  /// No description provided for @lifecycleAlumniStatusInvited.
  ///
  /// In en, this message translates to:
  /// **'Invited'**
  String get lifecycleAlumniStatusInvited;

  /// No description provided for @lifecyclePurgeStatusScheduled.
  ///
  /// In en, this message translates to:
  /// **'Scheduled'**
  String get lifecyclePurgeStatusScheduled;

  /// No description provided for @lifecyclePurgeStatusApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get lifecyclePurgeStatusApproved;

  /// No description provided for @lifecyclePurgeStatusExecuted.
  ///
  /// In en, this message translates to:
  /// **'Executed'**
  String get lifecyclePurgeStatusExecuted;

  /// No description provided for @lifecycleDataClassCertificates.
  ///
  /// In en, this message translates to:
  /// **'Certificates'**
  String get lifecycleDataClassCertificates;

  /// No description provided for @lifecycleDataClassGraduationPreviews.
  ///
  /// In en, this message translates to:
  /// **'Graduation previews'**
  String get lifecycleDataClassGraduationPreviews;

  /// No description provided for @lifecycleDataClassAlumniRecords.
  ///
  /// In en, this message translates to:
  /// **'Alumni records'**
  String get lifecycleDataClassAlumniRecords;

  /// No description provided for @lifecycleCertificateRevoked.
  ///
  /// In en, this message translates to:
  /// **'Certificate revoked. Public verification now shows revoked status.'**
  String get lifecycleCertificateRevoked;

  /// No description provided for @lifecycleRevokeCertificate.
  ///
  /// In en, this message translates to:
  /// **'Revoke certificate'**
  String get lifecycleRevokeCertificate;

  /// No description provided for @lifecycleRevokeReason.
  ///
  /// In en, this message translates to:
  /// **'Revocation reason'**
  String get lifecycleRevokeReason;

  /// No description provided for @lifecycleCertificateGaps.
  ///
  /// In en, this message translates to:
  /// **'Certificate register is missing serials: {serials}.'**
  String lifecycleCertificateGaps(String serials);

  /// No description provided for @lifecycleCertificateDuplicates.
  ///
  /// In en, this message translates to:
  /// **'Certificate register has duplicate serials: {serials}.'**
  String lifecycleCertificateDuplicates(String serials);

  /// No description provided for @costTitle.
  ///
  /// In en, this message translates to:
  /// **'Usage & cost'**
  String get costTitle;

  /// No description provided for @costMonth.
  ///
  /// In en, this message translates to:
  /// **'Month (YYYY-MM)'**
  String get costMonth;

  /// No description provided for @costApply.
  ///
  /// In en, this message translates to:
  /// **'Load statement'**
  String get costApply;

  /// No description provided for @costBranch.
  ///
  /// In en, this message translates to:
  /// **'Branch'**
  String get costBranch;

  /// No description provided for @costAllBranches.
  ///
  /// In en, this message translates to:
  /// **'All branches'**
  String get costAllBranches;

  /// No description provided for @costStatement.
  ///
  /// In en, this message translates to:
  /// **'Monthly cost statement'**
  String get costStatement;

  /// No description provided for @costTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get costTotal;

  /// No description provided for @costActual.
  ///
  /// In en, this message translates to:
  /// **'Actual'**
  String get costActual;

  /// No description provided for @costEstimated.
  ///
  /// In en, this message translates to:
  /// **'Estimated'**
  String get costEstimated;

  /// No description provided for @costEstimateNote.
  ///
  /// In en, this message translates to:
  /// **'Estimated values are app-side estimates, not provider invoices.'**
  String get costEstimateNote;

  /// No description provided for @costUnallocated.
  ///
  /// In en, this message translates to:
  /// **'Unallocated'**
  String get costUnallocated;

  /// No description provided for @costActiveStudents.
  ///
  /// In en, this message translates to:
  /// **'Active students'**
  String get costActiveStudents;

  /// No description provided for @costCostPerStudent.
  ///
  /// In en, this message translates to:
  /// **'Cost per active student'**
  String get costCostPerStudent;

  /// No description provided for @costNoStudentCount.
  ///
  /// In en, this message translates to:
  /// **'No active student count for this scope.'**
  String get costNoStudentCount;

  /// No description provided for @costEmpty.
  ///
  /// In en, this message translates to:
  /// **'No cost lines or budgets for this month.'**
  String get costEmpty;

  /// No description provided for @costLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the cost statement. Try again.'**
  String get costLoadFailed;

  /// No description provided for @costOffline.
  ///
  /// In en, this message translates to:
  /// **'The cost center needs a live server connection. Reconnect and retry.'**
  String get costOffline;

  /// No description provided for @costDenied.
  ///
  /// In en, this message translates to:
  /// **'A platform operator with cost permission is required.'**
  String get costDenied;

  /// No description provided for @costConflict.
  ///
  /// In en, this message translates to:
  /// **'The budget changed on the server. Reload and try again.'**
  String get costConflict;

  /// No description provided for @costRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get costRetry;

  /// No description provided for @costRecheck.
  ///
  /// In en, this message translates to:
  /// **'Recheck access'**
  String get costRecheck;

  /// No description provided for @costMeterSaved.
  ///
  /// In en, this message translates to:
  /// **'Meter event recorded.'**
  String get costMeterSaved;

  /// No description provided for @costPoolSaved.
  ///
  /// In en, this message translates to:
  /// **'Shared pool added.'**
  String get costPoolSaved;

  /// No description provided for @costBudgetSaved.
  ///
  /// In en, this message translates to:
  /// **'Budget saved.'**
  String get costBudgetSaved;

  /// No description provided for @costActiveSaved.
  ///
  /// In en, this message translates to:
  /// **'Active student count saved.'**
  String get costActiveSaved;

  /// No description provided for @costSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save. Try again.'**
  String get costSaveFailed;

  /// No description provided for @costInvalidAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid amount.'**
  String get costInvalidAmount;

  /// No description provided for @costInvalidQuantity.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid quantity.'**
  String get costInvalidQuantity;

  /// No description provided for @costMissingField.
  ///
  /// In en, this message translates to:
  /// **'Fill the required fields first.'**
  String get costMissingField;

  /// No description provided for @costMeterForm.
  ///
  /// In en, this message translates to:
  /// **'Record in-app meter event'**
  String get costMeterForm;

  /// No description provided for @costPoolForm.
  ///
  /// In en, this message translates to:
  /// **'Add shared cost pool'**
  String get costPoolForm;

  /// No description provided for @costBudgetForm.
  ///
  /// In en, this message translates to:
  /// **'Budget, caps and alerts'**
  String get costBudgetForm;

  /// No description provided for @costActiveForm.
  ///
  /// In en, this message translates to:
  /// **'Active student count'**
  String get costActiveForm;

  /// No description provided for @costCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get costCategory;

  /// No description provided for @costProvider.
  ///
  /// In en, this message translates to:
  /// **'Provider / source'**
  String get costProvider;

  /// No description provided for @costMetricKey.
  ///
  /// In en, this message translates to:
  /// **'Metric key'**
  String get costMetricKey;

  /// No description provided for @costQuantity.
  ///
  /// In en, this message translates to:
  /// **'Quantity'**
  String get costQuantity;

  /// No description provided for @costUnit.
  ///
  /// In en, this message translates to:
  /// **'Unit'**
  String get costUnit;

  /// No description provided for @costUnitRate.
  ///
  /// In en, this message translates to:
  /// **'Unit rate'**
  String get costUnitRate;

  /// No description provided for @costCurrency.
  ///
  /// In en, this message translates to:
  /// **'Currency'**
  String get costCurrency;

  /// No description provided for @costClassification.
  ///
  /// In en, this message translates to:
  /// **'Classification'**
  String get costClassification;

  /// No description provided for @costAllocationMethod.
  ///
  /// In en, this message translates to:
  /// **'Allocation method'**
  String get costAllocationMethod;

  /// No description provided for @costInvoiceRef.
  ///
  /// In en, this message translates to:
  /// **'Invoice reference'**
  String get costInvoiceRef;

  /// No description provided for @costReason.
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get costReason;

  /// No description provided for @costRecordMeter.
  ///
  /// In en, this message translates to:
  /// **'Record meter event'**
  String get costRecordMeter;

  /// No description provided for @costPoolDescription.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get costPoolDescription;

  /// No description provided for @costPoolTotal.
  ///
  /// In en, this message translates to:
  /// **'Total amount'**
  String get costPoolTotal;

  /// No description provided for @costBasisMetric.
  ///
  /// In en, this message translates to:
  /// **'Usage-share basis metric'**
  String get costBasisMetric;

  /// No description provided for @costRecordPool.
  ///
  /// In en, this message translates to:
  /// **'Add shared pool'**
  String get costRecordPool;

  /// No description provided for @costBudgetSoft.
  ///
  /// In en, this message translates to:
  /// **'Soft warning'**
  String get costBudgetSoft;

  /// No description provided for @costBudgetHard.
  ///
  /// In en, this message translates to:
  /// **'Hard cap'**
  String get costBudgetHard;

  /// No description provided for @costBudgetAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto-throttle costly channels'**
  String get costBudgetAuto;

  /// No description provided for @costBudgetSave.
  ///
  /// In en, this message translates to:
  /// **'Save budget'**
  String get costBudgetSave;

  /// No description provided for @costBudgetChannels.
  ///
  /// In en, this message translates to:
  /// **'Channels to throttle'**
  String get costBudgetChannels;

  /// No description provided for @costActiveSave.
  ///
  /// In en, this message translates to:
  /// **'Save active count'**
  String get costActiveSave;

  /// No description provided for @costNoBudgets.
  ///
  /// In en, this message translates to:
  /// **'No budget set for this scope.'**
  String get costNoBudgets;

  /// No description provided for @costLiveMeter.
  ///
  /// In en, this message translates to:
  /// **'Live budget meter'**
  String get costLiveMeter;

  /// No description provided for @costBudgetSpent.
  ///
  /// In en, this message translates to:
  /// **'Spent {spent} of {cap}'**
  String costBudgetSpent(String spent, String cap);

  /// No description provided for @costBudgetOkLevel.
  ///
  /// In en, this message translates to:
  /// **'Within budget'**
  String get costBudgetOkLevel;

  /// No description provided for @costBudgetSoftLevel.
  ///
  /// In en, this message translates to:
  /// **'Soft warning reached'**
  String get costBudgetSoftLevel;

  /// No description provided for @costBudgetHardLevel.
  ///
  /// In en, this message translates to:
  /// **'Hard cap reached'**
  String get costBudgetHardLevel;

  /// No description provided for @costThrottled.
  ///
  /// In en, this message translates to:
  /// **'Throttled channels: {channels}'**
  String costThrottled(String channels);

  /// No description provided for @costNoThrottle.
  ///
  /// In en, this message translates to:
  /// **'No channel is throttled.'**
  String get costNoThrottle;

  /// No description provided for @costAlerts.
  ///
  /// In en, this message translates to:
  /// **'Alerts'**
  String get costAlerts;

  /// No description provided for @costAlertSoft.
  ///
  /// In en, this message translates to:
  /// **'Soft warning alert'**
  String get costAlertSoft;

  /// No description provided for @costAlertHard.
  ///
  /// In en, this message translates to:
  /// **'Hard cap alert'**
  String get costAlertHard;

  /// No description provided for @costLineExplanationMeter.
  ///
  /// In en, this message translates to:
  /// **'{provider} · {quantity} {unit} at {rate} per {unit}. {classification} cost, {allocation}.'**
  String costLineExplanationMeter(
    String provider,
    String quantity,
    String unit,
    String rate,
    String classification,
    String allocation,
  );

  /// No description provided for @costLineExplanationShared.
  ///
  /// In en, this message translates to:
  /// **'{provider}: shared {category} cost. Allocated by {basis} usage share. {classification}.'**
  String costLineExplanationShared(
    String provider,
    String category,
    String basis,
    String classification,
  );

  /// No description provided for @costLineExplanationUnallocated.
  ///
  /// In en, this message translates to:
  /// **'{provider}: shared {category} cost not allocated because no metered {basis} usage was found or a rounding remainder stayed. {classification}.'**
  String costLineExplanationUnallocated(
    String provider,
    String category,
    String basis,
    String classification,
  );

  /// No description provided for @costAllocationDirect.
  ///
  /// In en, this message translates to:
  /// **'Direct'**
  String get costAllocationDirect;

  /// No description provided for @costAllocationUsageShare.
  ///
  /// In en, this message translates to:
  /// **'Allocated by usage share'**
  String get costAllocationUsageShare;

  /// No description provided for @costAllocationUnallocated.
  ///
  /// In en, this message translates to:
  /// **'Unallocated'**
  String get costAllocationUnallocated;

  /// No description provided for @costInvoiceNone.
  ///
  /// In en, this message translates to:
  /// **'No invoice reference'**
  String get costInvoiceNone;

  /// No description provided for @costReconPending.
  ///
  /// In en, this message translates to:
  /// **'Reconciliation pending'**
  String get costReconPending;

  /// No description provided for @costReconReconciled.
  ///
  /// In en, this message translates to:
  /// **'Reconciled'**
  String get costReconReconciled;

  /// No description provided for @costReconVariance.
  ///
  /// In en, this message translates to:
  /// **'Variance'**
  String get costReconVariance;

  /// No description provided for @costChannelSms.
  ///
  /// In en, this message translates to:
  /// **'SMS'**
  String get costChannelSms;

  /// No description provided for @costChannelWhatsapp.
  ///
  /// In en, this message translates to:
  /// **'WhatsApp'**
  String get costChannelWhatsapp;

  /// No description provided for @costChannelVoice.
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get costChannelVoice;

  /// No description provided for @costChannelAi.
  ///
  /// In en, this message translates to:
  /// **'AI / OCR'**
  String get costChannelAi;

  /// No description provided for @costChannelEmail.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get costChannelEmail;

  /// No description provided for @costCategoryCloud.
  ///
  /// In en, this message translates to:
  /// **'Cloud compute / database'**
  String get costCategoryCloud;

  /// No description provided for @costCategoryNetwork.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get costCategoryNetwork;

  /// No description provided for @costCategoryStorage.
  ///
  /// In en, this message translates to:
  /// **'Storage / backup'**
  String get costCategoryStorage;

  /// No description provided for @costCategorySync.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get costCategorySync;

  /// No description provided for @costCategorySms.
  ///
  /// In en, this message translates to:
  /// **'SMS'**
  String get costCategorySms;

  /// No description provided for @costCategoryWhatsapp.
  ///
  /// In en, this message translates to:
  /// **'WhatsApp'**
  String get costCategoryWhatsapp;

  /// No description provided for @costCategoryVoice.
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get costCategoryVoice;

  /// No description provided for @costCategoryAiOcr.
  ///
  /// In en, this message translates to:
  /// **'AI / OCR'**
  String get costCategoryAiOcr;

  /// No description provided for @costCategoryEmail.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get costCategoryEmail;

  /// No description provided for @costCategoryPaymentFees.
  ///
  /// In en, this message translates to:
  /// **'Payment provider fees'**
  String get costCategoryPaymentFees;

  /// No description provided for @costCategoryHardware.
  ///
  /// In en, this message translates to:
  /// **'Hardware / service'**
  String get costCategoryHardware;

  /// No description provided for @costCategoryOther.
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get costCategoryOther;

  /// No description provided for @costSourceMeter.
  ///
  /// In en, this message translates to:
  /// **'Meter event'**
  String get costSourceMeter;

  /// No description provided for @costSourceShared.
  ///
  /// In en, this message translates to:
  /// **'Shared allocation'**
  String get costSourceShared;

  /// No description provided for @costSourceUnallocated.
  ///
  /// In en, this message translates to:
  /// **'Unallocated share'**
  String get costSourceUnallocated;

  /// No description provided for @multiBranchTitle.
  ///
  /// In en, this message translates to:
  /// **'Multi-branch operations'**
  String get multiBranchTitle;

  /// No description provided for @multiBranchCached.
  ///
  /// In en, this message translates to:
  /// **'Showing the saved snapshot. It is not live; changes are queued on this device.'**
  String get multiBranchCached;

  /// No description provided for @multiBranchReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only: your role can view the group but not change it.'**
  String get multiBranchReadOnly;

  /// No description provided for @multiBranchConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change. Review the record and try again.'**
  String get multiBranchConflict;

  /// No description provided for @multiBranchQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 change waiting to be sent.} other{{count} changes waiting to be sent.}}'**
  String multiBranchQueued(int count);

  /// No description provided for @multiBranchFlush.
  ///
  /// In en, this message translates to:
  /// **'Send queued changes'**
  String get multiBranchFlush;

  /// No description provided for @multiBranchQueuedSent.
  ///
  /// In en, this message translates to:
  /// **'Queued changes sent.'**
  String get multiBranchQueuedSent;

  /// No description provided for @multiBranchStillOffline.
  ///
  /// In en, this message translates to:
  /// **'Still offline. Queued changes stay on this device.'**
  String get multiBranchStillOffline;

  /// No description provided for @multiBranchNoticeOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline. The change is queued and will retry.'**
  String get multiBranchNoticeOffline;

  /// No description provided for @multiBranchRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get multiBranchRetry;

  /// No description provided for @multiBranchDenied.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission to view multi-branch operations.'**
  String get multiBranchDenied;

  /// No description provided for @multiBranchEmpty.
  ///
  /// In en, this message translates to:
  /// **'No branch figures, transfers, inter-branch entries or group fee structures yet.'**
  String get multiBranchEmpty;

  /// No description provided for @multiBranchErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline and no saved snapshot is available. Reconnect and try again.'**
  String get multiBranchErrorOffline;

  /// No description provided for @multiBranchErrorPermission.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission for this action.'**
  String get multiBranchErrorPermission;

  /// No description provided for @multiBranchErrorNotFound.
  ///
  /// In en, this message translates to:
  /// **'No matching record was found.'**
  String get multiBranchErrorNotFound;

  /// No description provided for @multiBranchErrorConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change.'**
  String get multiBranchErrorConflict;

  /// No description provided for @multiBranchErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The request could not be completed.'**
  String get multiBranchErrorGeneric;

  /// No description provided for @multiBranchDashboard.
  ///
  /// In en, this message translates to:
  /// **'Group dashboard'**
  String get multiBranchDashboard;

  /// No description provided for @multiBranchLiveTotals.
  ///
  /// In en, this message translates to:
  /// **'Live totals (fresh branches only)'**
  String get multiBranchLiveTotals;

  /// No description provided for @multiBranchFreshBranches.
  ///
  /// In en, this message translates to:
  /// **'Fresh branches: {count}'**
  String multiBranchFreshBranches(int count);

  /// No description provided for @multiBranchStaleBranches.
  ///
  /// In en, this message translates to:
  /// **'Stale branches: {count}'**
  String multiBranchStaleBranches(int count);

  /// No description provided for @multiBranchActiveStudents.
  ///
  /// In en, this message translates to:
  /// **'Active students'**
  String get multiBranchActiveStudents;

  /// No description provided for @multiBranchCollected.
  ///
  /// In en, this message translates to:
  /// **'Fees collected'**
  String get multiBranchCollected;

  /// No description provided for @multiBranchPerStudent.
  ///
  /// In en, this message translates to:
  /// **'Collected per student'**
  String get multiBranchPerStudent;

  /// No description provided for @multiBranchAttendance.
  ///
  /// In en, this message translates to:
  /// **'Attendance'**
  String get multiBranchAttendance;

  /// No description provided for @multiBranchExpenses.
  ///
  /// In en, this message translates to:
  /// **'Expenses'**
  String get multiBranchExpenses;

  /// No description provided for @multiBranchHealth.
  ///
  /// In en, this message translates to:
  /// **'Health'**
  String get multiBranchHealth;

  /// No description provided for @multiBranchRank.
  ///
  /// In en, this message translates to:
  /// **'Rank {rank}'**
  String multiBranchRank(int rank);

  /// No description provided for @multiBranchStaleBadge.
  ///
  /// In en, this message translates to:
  /// **'Stale'**
  String get multiBranchStaleBadge;

  /// No description provided for @multiBranchRiskStale.
  ///
  /// In en, this message translates to:
  /// **'Stale: no sync for {hours} hours'**
  String multiBranchRiskStale(int hours);

  /// No description provided for @multiBranchRiskLowCollection.
  ///
  /// In en, this message translates to:
  /// **'Low collection'**
  String get multiBranchRiskLowCollection;

  /// No description provided for @multiBranchRiskLowAttendance.
  ///
  /// In en, this message translates to:
  /// **'Low attendance'**
  String get multiBranchRiskLowAttendance;

  /// No description provided for @multiBranchPendingApproval.
  ///
  /// In en, this message translates to:
  /// **'Waiting for second approval'**
  String get multiBranchPendingApproval;

  /// No description provided for @multiBranchBrief.
  ///
  /// In en, this message translates to:
  /// **'Owner morning brief'**
  String get multiBranchBrief;

  /// No description provided for @multiBranchBriefLine.
  ///
  /// In en, this message translates to:
  /// **'{branch}: {issue}'**
  String multiBranchBriefLine(String branch, String issue);

  /// No description provided for @multiBranchFromTo.
  ///
  /// In en, this message translates to:
  /// **'{from} to {to}'**
  String multiBranchFromTo(String from, String to);

  /// No description provided for @multiBranchNoBranches.
  ///
  /// In en, this message translates to:
  /// **'No branch figures yet.'**
  String get multiBranchNoBranches;

  /// No description provided for @multiBranchRecordBranch.
  ///
  /// In en, this message translates to:
  /// **'Record branch figures'**
  String get multiBranchRecordBranch;

  /// No description provided for @multiBranchMinorUnits.
  ///
  /// In en, this message translates to:
  /// **'Amounts are in minor units (paisa).'**
  String get multiBranchMinorUnits;

  /// No description provided for @multiBranchBranchId.
  ///
  /// In en, this message translates to:
  /// **'Branch ID'**
  String get multiBranchBranchId;

  /// No description provided for @multiBranchBranchName.
  ///
  /// In en, this message translates to:
  /// **'Branch name'**
  String get multiBranchBranchName;

  /// No description provided for @multiBranchAsOfDate.
  ///
  /// In en, this message translates to:
  /// **'As-of date (YYYY-MM-DD)'**
  String get multiBranchAsOfDate;

  /// No description provided for @multiBranchFeeCollected.
  ///
  /// In en, this message translates to:
  /// **'Fees collected (minor)'**
  String get multiBranchFeeCollected;

  /// No description provided for @multiBranchFeeExpected.
  ///
  /// In en, this message translates to:
  /// **'Fees expected (minor)'**
  String get multiBranchFeeExpected;

  /// No description provided for @multiBranchAttendancePresent.
  ///
  /// In en, this message translates to:
  /// **'Attendance present'**
  String get multiBranchAttendancePresent;

  /// No description provided for @multiBranchAttendanceTotal.
  ///
  /// In en, this message translates to:
  /// **'Attendance total'**
  String get multiBranchAttendanceTotal;

  /// No description provided for @multiBranchCashIn.
  ///
  /// In en, this message translates to:
  /// **'Cash in (minor)'**
  String get multiBranchCashIn;

  /// No description provided for @multiBranchSaveBranch.
  ///
  /// In en, this message translates to:
  /// **'Save branch figures'**
  String get multiBranchSaveBranch;

  /// No description provided for @multiBranchBranchSaved.
  ///
  /// In en, this message translates to:
  /// **'Branch figures saved.'**
  String get multiBranchBranchSaved;

  /// No description provided for @multiBranchTransfers.
  ///
  /// In en, this message translates to:
  /// **'Student transfers'**
  String get multiBranchTransfers;

  /// No description provided for @multiBranchNoTransfers.
  ///
  /// In en, this message translates to:
  /// **'No student transfers yet.'**
  String get multiBranchNoTransfers;

  /// No description provided for @multiBranchRequestTransfer.
  ///
  /// In en, this message translates to:
  /// **'Request student transfer'**
  String get multiBranchRequestTransfer;

  /// No description provided for @multiBranchStudentId.
  ///
  /// In en, this message translates to:
  /// **'Student ID'**
  String get multiBranchStudentId;

  /// No description provided for @multiBranchStudentRef.
  ///
  /// In en, this message translates to:
  /// **'Student reference'**
  String get multiBranchStudentRef;

  /// No description provided for @multiBranchFromBranch.
  ///
  /// In en, this message translates to:
  /// **'From branch ID'**
  String get multiBranchFromBranch;

  /// No description provided for @multiBranchToBranch.
  ///
  /// In en, this message translates to:
  /// **'To branch ID'**
  String get multiBranchToBranch;

  /// No description provided for @multiBranchBalance.
  ///
  /// In en, this message translates to:
  /// **'Carried balance (minor)'**
  String get multiBranchBalance;

  /// No description provided for @multiBranchReason.
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get multiBranchReason;

  /// No description provided for @multiBranchSubmitTransfer.
  ///
  /// In en, this message translates to:
  /// **'Request transfer'**
  String get multiBranchSubmitTransfer;

  /// No description provided for @multiBranchTransferRequested.
  ///
  /// In en, this message translates to:
  /// **'Transfer requested. It waits for a second approval.'**
  String get multiBranchTransferRequested;

  /// No description provided for @multiBranchTransferApproved.
  ///
  /// In en, this message translates to:
  /// **'Transfer approved. Paired ledger entries posted.'**
  String get multiBranchTransferApproved;

  /// No description provided for @multiBranchApproveTransfer.
  ///
  /// In en, this message translates to:
  /// **'Approve transfer'**
  String get multiBranchApproveTransfer;

  /// No description provided for @multiBranchReverseReason.
  ///
  /// In en, this message translates to:
  /// **'Reversal reason'**
  String get multiBranchReverseReason;

  /// No description provided for @multiBranchReverseTransfer.
  ///
  /// In en, this message translates to:
  /// **'Reverse transfer'**
  String get multiBranchReverseTransfer;

  /// No description provided for @multiBranchTransferReversed.
  ///
  /// In en, this message translates to:
  /// **'Transfer reversed. Paired reversal entries posted.'**
  String get multiBranchTransferReversed;

  /// No description provided for @multiBranchReversibleUntil.
  ///
  /// In en, this message translates to:
  /// **'Reversible until {at}'**
  String multiBranchReversibleUntil(String at);

  /// No description provided for @multiBranchStatusPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get multiBranchStatusPending;

  /// No description provided for @multiBranchStatusApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get multiBranchStatusApproved;

  /// No description provided for @multiBranchStatusReversed.
  ///
  /// In en, this message translates to:
  /// **'Reversed'**
  String get multiBranchStatusReversed;

  /// No description provided for @multiBranchStatusPosted.
  ///
  /// In en, this message translates to:
  /// **'Posted'**
  String get multiBranchStatusPosted;

  /// No description provided for @multiBranchStatusDraft.
  ///
  /// In en, this message translates to:
  /// **'Draft'**
  String get multiBranchStatusDraft;

  /// No description provided for @multiBranchStatusPublished.
  ///
  /// In en, this message translates to:
  /// **'Published'**
  String get multiBranchStatusPublished;

  /// No description provided for @multiBranchHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get multiBranchHistory;

  /// No description provided for @multiBranchLedger.
  ///
  /// In en, this message translates to:
  /// **'Inter-branch ledger'**
  String get multiBranchLedger;

  /// No description provided for @multiBranchNoInterBranch.
  ///
  /// In en, this message translates to:
  /// **'No inter-branch entries yet.'**
  String get multiBranchNoInterBranch;

  /// No description provided for @multiBranchPostInterBranch.
  ///
  /// In en, this message translates to:
  /// **'Post inter-branch entry'**
  String get multiBranchPostInterBranch;

  /// No description provided for @multiBranchAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount (minor)'**
  String get multiBranchAmount;

  /// No description provided for @multiBranchDescription.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get multiBranchDescription;

  /// No description provided for @multiBranchSubmitInterBranch.
  ///
  /// In en, this message translates to:
  /// **'Request entry'**
  String get multiBranchSubmitInterBranch;

  /// No description provided for @multiBranchInterBranchRequested.
  ///
  /// In en, this message translates to:
  /// **'Inter-branch entry requested. It waits for a second approval.'**
  String get multiBranchInterBranchRequested;

  /// No description provided for @multiBranchInterBranchApproved.
  ///
  /// In en, this message translates to:
  /// **'Inter-branch entry approved and posted.'**
  String get multiBranchInterBranchApproved;

  /// No description provided for @multiBranchApproveInterBranch.
  ///
  /// In en, this message translates to:
  /// **'Approve entry'**
  String get multiBranchApproveInterBranch;

  /// No description provided for @multiBranchConsolidated.
  ///
  /// In en, this message translates to:
  /// **'Consolidated books'**
  String get multiBranchConsolidated;

  /// No description provided for @multiBranchNetted.
  ///
  /// In en, this message translates to:
  /// **'Netted balances'**
  String get multiBranchNetted;

  /// No description provided for @multiBranchNoNetted.
  ///
  /// In en, this message translates to:
  /// **'No netted balances yet.'**
  String get multiBranchNoNetted;

  /// No description provided for @multiBranchEliminations.
  ///
  /// In en, this message translates to:
  /// **'Inter-branch eliminations'**
  String get multiBranchEliminations;

  /// No description provided for @multiBranchGroupNet.
  ///
  /// In en, this message translates to:
  /// **'Group net (must be zero)'**
  String get multiBranchGroupNet;

  /// No description provided for @multiBranchNetPosition.
  ///
  /// In en, this message translates to:
  /// **'Net position'**
  String get multiBranchNetPosition;

  /// No description provided for @multiBranchFeeStructures.
  ///
  /// In en, this message translates to:
  /// **'Group fee structures'**
  String get multiBranchFeeStructures;

  /// No description provided for @multiBranchNoFees.
  ///
  /// In en, this message translates to:
  /// **'No group fee structures yet.'**
  String get multiBranchNoFees;

  /// No description provided for @multiBranchCreateStructure.
  ///
  /// In en, this message translates to:
  /// **'Create group fee structure'**
  String get multiBranchCreateStructure;

  /// No description provided for @multiBranchStructureName.
  ///
  /// In en, this message translates to:
  /// **'Structure name'**
  String get multiBranchStructureName;

  /// No description provided for @multiBranchEffectiveFrom.
  ///
  /// In en, this message translates to:
  /// **'Effective from (YYYY-MM-DD)'**
  String get multiBranchEffectiveFrom;

  /// No description provided for @multiBranchHeadCode.
  ///
  /// In en, this message translates to:
  /// **'Head code'**
  String get multiBranchHeadCode;

  /// No description provided for @multiBranchHeadLabel.
  ///
  /// In en, this message translates to:
  /// **'Head label'**
  String get multiBranchHeadLabel;

  /// No description provided for @multiBranchHeadAmount.
  ///
  /// In en, this message translates to:
  /// **'Head amount (minor)'**
  String get multiBranchHeadAmount;

  /// No description provided for @multiBranchHeadLocked.
  ///
  /// In en, this message translates to:
  /// **'Lock this head (no branch override)'**
  String get multiBranchHeadLocked;

  /// No description provided for @multiBranchPublishNow.
  ///
  /// In en, this message translates to:
  /// **'Publish now'**
  String get multiBranchPublishNow;

  /// No description provided for @multiBranchCreateStructureAction.
  ///
  /// In en, this message translates to:
  /// **'Create structure'**
  String get multiBranchCreateStructureAction;

  /// No description provided for @multiBranchStructureCreated.
  ///
  /// In en, this message translates to:
  /// **'Group fee structure created.'**
  String get multiBranchStructureCreated;

  /// No description provided for @multiBranchPublishStructure.
  ///
  /// In en, this message translates to:
  /// **'Publish'**
  String get multiBranchPublishStructure;

  /// No description provided for @multiBranchStructurePublished.
  ///
  /// In en, this message translates to:
  /// **'Group fee structure published.'**
  String get multiBranchStructurePublished;

  /// No description provided for @multiBranchAddOverride.
  ///
  /// In en, this message translates to:
  /// **'Add branch override'**
  String get multiBranchAddOverride;

  /// No description provided for @multiBranchOverrideBranch.
  ///
  /// In en, this message translates to:
  /// **'Override branch ID'**
  String get multiBranchOverrideBranch;

  /// No description provided for @multiBranchOverrideAmount.
  ///
  /// In en, this message translates to:
  /// **'Override amount (minor)'**
  String get multiBranchOverrideAmount;

  /// No description provided for @multiBranchOverrideSaved.
  ///
  /// In en, this message translates to:
  /// **'Branch override saved.'**
  String get multiBranchOverrideSaved;

  /// No description provided for @multiBranchSaveOverride.
  ///
  /// In en, this message translates to:
  /// **'Save override'**
  String get multiBranchSaveOverride;

  /// No description provided for @multiBranchOverrideReason.
  ///
  /// In en, this message translates to:
  /// **'Override reason'**
  String get multiBranchOverrideReason;

  /// No description provided for @multiBranchVersion.
  ///
  /// In en, this message translates to:
  /// **'Version {version}'**
  String multiBranchVersion(int version);

  /// No description provided for @multiBranchLockedHead.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get multiBranchLockedHead;

  /// No description provided for @multiBranchOverrides.
  ///
  /// In en, this message translates to:
  /// **'Overrides'**
  String get multiBranchOverrides;

  /// No description provided for @navHostel.
  ///
  /// In en, this message translates to:
  /// **'Hostel'**
  String get navHostel;

  /// No description provided for @hostelTitle.
  ///
  /// In en, this message translates to:
  /// **'Hostel and boarding'**
  String get hostelTitle;

  /// No description provided for @hostelCached.
  ///
  /// In en, this message translates to:
  /// **'Showing the saved snapshot. It is not live; changes are queued on this device.'**
  String get hostelCached;

  /// No description provided for @hostelReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only: your role can view the hostel but not change it.'**
  String get hostelReadOnly;

  /// No description provided for @hostelConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change. Review the record and try again.'**
  String get hostelConflict;

  /// No description provided for @hostelQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 change waiting to be sent.} other{{count} changes waiting to be sent.}}'**
  String hostelQueued(int count);

  /// No description provided for @hostelFlush.
  ///
  /// In en, this message translates to:
  /// **'Send queued changes'**
  String get hostelFlush;

  /// No description provided for @hostelStillOffline.
  ///
  /// In en, this message translates to:
  /// **'Still offline. Queued changes stay on this device.'**
  String get hostelStillOffline;

  /// No description provided for @hostelNoticeOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline. The change is queued and will retry.'**
  String get hostelNoticeOffline;

  /// No description provided for @hostelQueuedSent.
  ///
  /// In en, this message translates to:
  /// **'Queued changes sent.'**
  String get hostelQueuedSent;

  /// No description provided for @hostelRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get hostelRetry;

  /// No description provided for @hostelDenied.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission to view hostel operations.'**
  String get hostelDenied;

  /// No description provided for @hostelEmpty.
  ///
  /// In en, this message translates to:
  /// **'No rooms, residents, roll calls or passes yet.'**
  String get hostelEmpty;

  /// No description provided for @hostelErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline and no saved snapshot is available. Reconnect and try again.'**
  String get hostelErrorOffline;

  /// No description provided for @hostelErrorPermission.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission for this action.'**
  String get hostelErrorPermission;

  /// No description provided for @hostelErrorNotFound.
  ///
  /// In en, this message translates to:
  /// **'No matching record was found.'**
  String get hostelErrorNotFound;

  /// No description provided for @hostelErrorConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change.'**
  String get hostelErrorConflict;

  /// No description provided for @hostelErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The request could not be completed.'**
  String get hostelErrorGeneric;

  /// No description provided for @hostelRooms.
  ///
  /// In en, this message translates to:
  /// **'Rooms and beds'**
  String get hostelRooms;

  /// No description provided for @hostelNoRooms.
  ///
  /// In en, this message translates to:
  /// **'No hostel rooms yet.'**
  String get hostelNoRooms;

  /// No description provided for @hostelRoomId.
  ///
  /// In en, this message translates to:
  /// **'Room ID (edit only)'**
  String get hostelRoomId;

  /// No description provided for @hostelRoomName.
  ///
  /// In en, this message translates to:
  /// **'Room name'**
  String get hostelRoomName;

  /// No description provided for @hostelCapacity.
  ///
  /// In en, this message translates to:
  /// **'Capacity'**
  String get hostelCapacity;

  /// No description provided for @hostelWarden.
  ///
  /// In en, this message translates to:
  /// **'Warden'**
  String get hostelWarden;

  /// No description provided for @hostelWing.
  ///
  /// In en, this message translates to:
  /// **'Wing'**
  String get hostelWing;

  /// No description provided for @hostelRoomActive.
  ///
  /// In en, this message translates to:
  /// **'Room is active'**
  String get hostelRoomActive;

  /// No description provided for @hostelSaveRoom.
  ///
  /// In en, this message translates to:
  /// **'Save room'**
  String get hostelSaveRoom;

  /// No description provided for @hostelRoomSaved.
  ///
  /// In en, this message translates to:
  /// **'Room saved.'**
  String get hostelRoomSaved;

  /// No description provided for @hostelOccupied.
  ///
  /// In en, this message translates to:
  /// **'Occupied {count} of {capacity}'**
  String hostelOccupied(int count, int capacity);

  /// No description provided for @hostelResidents.
  ///
  /// In en, this message translates to:
  /// **'Residents'**
  String get hostelResidents;

  /// No description provided for @hostelNoResidents.
  ///
  /// In en, this message translates to:
  /// **'No residents yet.'**
  String get hostelNoResidents;

  /// No description provided for @hostelStudentId.
  ///
  /// In en, this message translates to:
  /// **'Student ID'**
  String get hostelStudentId;

  /// No description provided for @hostelStudentReference.
  ///
  /// In en, this message translates to:
  /// **'Student reference'**
  String get hostelStudentReference;

  /// No description provided for @hostelRoomIdField.
  ///
  /// In en, this message translates to:
  /// **'Room ID'**
  String get hostelRoomIdField;

  /// No description provided for @hostelBedCode.
  ///
  /// In en, this message translates to:
  /// **'Bed code'**
  String get hostelBedCode;

  /// No description provided for @hostelGuardianRef.
  ///
  /// In en, this message translates to:
  /// **'Guardian reference'**
  String get hostelGuardianRef;

  /// No description provided for @hostelReason.
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get hostelReason;

  /// No description provided for @hostelSaveResident.
  ///
  /// In en, this message translates to:
  /// **'Save allocation'**
  String get hostelSaveResident;

  /// No description provided for @hostelResidentSaved.
  ///
  /// In en, this message translates to:
  /// **'Allocation saved.'**
  String get hostelResidentSaved;

  /// No description provided for @hostelTransfer.
  ///
  /// In en, this message translates to:
  /// **'Transfer'**
  String get hostelTransfer;

  /// No description provided for @hostelHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get hostelHistory;

  /// No description provided for @hostelStatusActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get hostelStatusActive;

  /// No description provided for @hostelStatusOnLeave.
  ///
  /// In en, this message translates to:
  /// **'On leave'**
  String get hostelStatusOnLeave;

  /// No description provided for @hostelStatusCheckedOut.
  ///
  /// In en, this message translates to:
  /// **'Checked out'**
  String get hostelStatusCheckedOut;

  /// No description provided for @hostelRollCalls.
  ///
  /// In en, this message translates to:
  /// **'Night roll call and lights-out'**
  String get hostelRollCalls;

  /// No description provided for @hostelNoRollCalls.
  ///
  /// In en, this message translates to:
  /// **'No roll-call records yet.'**
  String get hostelNoRollCalls;

  /// No description provided for @hostelRollDate.
  ///
  /// In en, this message translates to:
  /// **'Roll-call date (YYYY-MM-DD)'**
  String get hostelRollDate;

  /// No description provided for @hostelSession.
  ///
  /// In en, this message translates to:
  /// **'Session'**
  String get hostelSession;

  /// No description provided for @hostelSessionEvening.
  ///
  /// In en, this message translates to:
  /// **'Evening'**
  String get hostelSessionEvening;

  /// No description provided for @hostelSessionNight.
  ///
  /// In en, this message translates to:
  /// **'Night'**
  String get hostelSessionNight;

  /// No description provided for @hostelResidentId.
  ///
  /// In en, this message translates to:
  /// **'Resident ID'**
  String get hostelResidentId;

  /// No description provided for @hostelRollStatus.
  ///
  /// In en, this message translates to:
  /// **'Roll status'**
  String get hostelRollStatus;

  /// No description provided for @hostelRollPresent.
  ///
  /// In en, this message translates to:
  /// **'Present'**
  String get hostelRollPresent;

  /// No description provided for @hostelRollAbsent.
  ///
  /// In en, this message translates to:
  /// **'Absent'**
  String get hostelRollAbsent;

  /// No description provided for @hostelRollOnLeave.
  ///
  /// In en, this message translates to:
  /// **'On leave'**
  String get hostelRollOnLeave;

  /// No description provided for @hostelLightsOut.
  ///
  /// In en, this message translates to:
  /// **'Lights-out time (HH:MM)'**
  String get hostelLightsOut;

  /// No description provided for @hostelNote.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get hostelNote;

  /// No description provided for @hostelRecordRollCall.
  ///
  /// In en, this message translates to:
  /// **'Record roll call'**
  String get hostelRecordRollCall;

  /// No description provided for @hostelRollSaved.
  ///
  /// In en, this message translates to:
  /// **'Roll call recorded.'**
  String get hostelRollSaved;

  /// No description provided for @hostelAlerts.
  ///
  /// In en, this message translates to:
  /// **'Guardian alerts'**
  String get hostelAlerts;

  /// No description provided for @hostelNoAlerts.
  ///
  /// In en, this message translates to:
  /// **'No guardian alerts yet.'**
  String get hostelNoAlerts;

  /// No description provided for @hostelAlertBody.
  ///
  /// In en, this message translates to:
  /// **'{reference}: {message}'**
  String hostelAlertBody(String reference, String message);

  /// No description provided for @hostelPasses.
  ///
  /// In en, this message translates to:
  /// **'Leave-out and visitor passes'**
  String get hostelPasses;

  /// No description provided for @hostelNoPasses.
  ///
  /// In en, this message translates to:
  /// **'No passes yet.'**
  String get hostelNoPasses;

  /// No description provided for @hostelPassType.
  ///
  /// In en, this message translates to:
  /// **'Pass type'**
  String get hostelPassType;

  /// No description provided for @hostelPassLeave.
  ///
  /// In en, this message translates to:
  /// **'Leave-out'**
  String get hostelPassLeave;

  /// No description provided for @hostelPassVisitor.
  ///
  /// In en, this message translates to:
  /// **'Visitor'**
  String get hostelPassVisitor;

  /// No description provided for @hostelFromDate.
  ///
  /// In en, this message translates to:
  /// **'From date (YYYY-MM-DD)'**
  String get hostelFromDate;

  /// No description provided for @hostelToDate.
  ///
  /// In en, this message translates to:
  /// **'To date (YYYY-MM-DD)'**
  String get hostelToDate;

  /// No description provided for @hostelVisitorName.
  ///
  /// In en, this message translates to:
  /// **'Visitor name'**
  String get hostelVisitorName;

  /// No description provided for @hostelVisitorContact.
  ///
  /// In en, this message translates to:
  /// **'Visitor contact'**
  String get hostelVisitorContact;

  /// No description provided for @hostelPurpose.
  ///
  /// In en, this message translates to:
  /// **'Purpose'**
  String get hostelPurpose;

  /// No description provided for @hostelRequestPass.
  ///
  /// In en, this message translates to:
  /// **'Request pass'**
  String get hostelRequestPass;

  /// No description provided for @hostelPassRequested.
  ///
  /// In en, this message translates to:
  /// **'Pass requested.'**
  String get hostelPassRequested;

  /// No description provided for @hostelPassCode.
  ///
  /// In en, this message translates to:
  /// **'Pass code {code} — keep it safe; shown once.'**
  String hostelPassCode(String code);

  /// No description provided for @hostelApprovePass.
  ///
  /// In en, this message translates to:
  /// **'Guardian approve'**
  String get hostelApprovePass;

  /// No description provided for @hostelExitPass.
  ///
  /// In en, this message translates to:
  /// **'Check out'**
  String get hostelExitPass;

  /// No description provided for @hostelReturnPass.
  ///
  /// In en, this message translates to:
  /// **'Record return'**
  String get hostelReturnPass;

  /// No description provided for @hostelVisitorCheckin.
  ///
  /// In en, this message translates to:
  /// **'Visitor check in'**
  String get hostelVisitorCheckin;

  /// No description provided for @hostelVisitorCheckout.
  ///
  /// In en, this message translates to:
  /// **'Visitor check out'**
  String get hostelVisitorCheckout;

  /// No description provided for @hostelPassApproved.
  ///
  /// In en, this message translates to:
  /// **'Pass approved.'**
  String get hostelPassApproved;

  /// No description provided for @hostelPassExited.
  ///
  /// In en, this message translates to:
  /// **'Leave checkout recorded.'**
  String get hostelPassExited;

  /// No description provided for @hostelPassReturned.
  ///
  /// In en, this message translates to:
  /// **'Return recorded.'**
  String get hostelPassReturned;

  /// No description provided for @hostelVisitorIn.
  ///
  /// In en, this message translates to:
  /// **'Visitor checked in.'**
  String get hostelVisitorIn;

  /// No description provided for @hostelVisitorOut.
  ///
  /// In en, this message translates to:
  /// **'Visitor checked out.'**
  String get hostelVisitorOut;

  /// No description provided for @hostelPassCodeField.
  ///
  /// In en, this message translates to:
  /// **'Visitor OTP code'**
  String get hostelPassCodeField;

  /// No description provided for @hostelPassStatusPendingGuardian.
  ///
  /// In en, this message translates to:
  /// **'Pending guardian'**
  String get hostelPassStatusPendingGuardian;

  /// No description provided for @hostelPassStatusApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get hostelPassStatusApproved;

  /// No description provided for @hostelPassStatusCheckedOut.
  ///
  /// In en, this message translates to:
  /// **'Checked out'**
  String get hostelPassStatusCheckedOut;

  /// No description provided for @hostelPassStatusReturned.
  ///
  /// In en, this message translates to:
  /// **'Returned'**
  String get hostelPassStatusReturned;

  /// No description provided for @hostelPassStatusPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get hostelPassStatusPending;

  /// No description provided for @hostelPassStatusCheckedIn.
  ///
  /// In en, this message translates to:
  /// **'Checked in'**
  String get hostelPassStatusCheckedIn;

  /// No description provided for @hostelPassStatusVisitorOut.
  ///
  /// In en, this message translates to:
  /// **'Checked out'**
  String get hostelPassStatusVisitorOut;

  /// No description provided for @hostelLateReturn.
  ///
  /// In en, this message translates to:
  /// **'Late return'**
  String get hostelLateReturn;

  /// No description provided for @hostelMovements.
  ///
  /// In en, this message translates to:
  /// **'Movement log'**
  String get hostelMovements;

  /// No description provided for @hostelNoMovements.
  ///
  /// In en, this message translates to:
  /// **'No movements yet.'**
  String get hostelNoMovements;

  /// No description provided for @hostelMoveLeaveExit.
  ///
  /// In en, this message translates to:
  /// **'Leave exit'**
  String get hostelMoveLeaveExit;

  /// No description provided for @hostelMoveLeaveReturn.
  ///
  /// In en, this message translates to:
  /// **'Leave return'**
  String get hostelMoveLeaveReturn;

  /// No description provided for @hostelMoveVisitorIn.
  ///
  /// In en, this message translates to:
  /// **'Visitor in'**
  String get hostelMoveVisitorIn;

  /// No description provided for @hostelMoveVisitorOut.
  ///
  /// In en, this message translates to:
  /// **'Visitor out'**
  String get hostelMoveVisitorOut;

  /// No description provided for @hostelMoveBedTransfer.
  ///
  /// In en, this message translates to:
  /// **'Bed transfer'**
  String get hostelMoveBedTransfer;

  /// No description provided for @hostelMoveBedAllocation.
  ///
  /// In en, this message translates to:
  /// **'Bed allocation'**
  String get hostelMoveBedAllocation;

  /// No description provided for @navGoLive.
  ///
  /// In en, this message translates to:
  /// **'Go-live'**
  String get navGoLive;

  /// No description provided for @goLiveTitle.
  ///
  /// In en, this message translates to:
  /// **'Go-live readiness and parallel run'**
  String get goLiveTitle;

  /// No description provided for @goLiveCached.
  ///
  /// In en, this message translates to:
  /// **'Showing the saved snapshot. It is not live; changes are queued on this device.'**
  String get goLiveCached;

  /// No description provided for @goLiveReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only: your role can view go-live records but not change them.'**
  String get goLiveReadOnly;

  /// No description provided for @goLiveConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change. Review the record and try again.'**
  String get goLiveConflict;

  /// No description provided for @goLiveQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 change waiting to be sent.} other{{count} changes waiting to be sent.}}'**
  String goLiveQueued(num count);

  /// No description provided for @goLiveFlush.
  ///
  /// In en, this message translates to:
  /// **'Send queued changes'**
  String get goLiveFlush;

  /// No description provided for @goLiveStillOffline.
  ///
  /// In en, this message translates to:
  /// **'Still offline. Queued changes stay on this device.'**
  String get goLiveStillOffline;

  /// No description provided for @goLiveNoticeOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline. The change is queued and will retry.'**
  String get goLiveNoticeOffline;

  /// No description provided for @goLiveQueuedSent.
  ///
  /// In en, this message translates to:
  /// **'Queued changes sent.'**
  String get goLiveQueuedSent;

  /// No description provided for @goLiveRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get goLiveRetry;

  /// No description provided for @goLiveDenied.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission to view go-live records.'**
  String get goLiveDenied;

  /// No description provided for @goLiveEmpty.
  ///
  /// In en, this message translates to:
  /// **'No gates, sign-off or parallel-run days recorded yet.'**
  String get goLiveEmpty;

  /// No description provided for @goLiveErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline and no saved snapshot is available. Reconnect and try again.'**
  String get goLiveErrorOffline;

  /// No description provided for @goLiveErrorPermission.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission for this action.'**
  String get goLiveErrorPermission;

  /// No description provided for @goLiveErrorNotFound.
  ///
  /// In en, this message translates to:
  /// **'No matching record was found.'**
  String get goLiveErrorNotFound;

  /// No description provided for @goLiveErrorConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change.'**
  String get goLiveErrorConflict;

  /// No description provided for @goLiveErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The request could not be completed.'**
  String get goLiveErrorGeneric;

  /// No description provided for @goLiveGates.
  ///
  /// In en, this message translates to:
  /// **'Readiness gates'**
  String get goLiveGates;

  /// No description provided for @goLiveGateKey.
  ///
  /// In en, this message translates to:
  /// **'Gate'**
  String get goLiveGateKey;

  /// No description provided for @goLiveGateStatus.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get goLiveGateStatus;

  /// No description provided for @goLiveGateOwner.
  ///
  /// In en, this message translates to:
  /// **'Gate owner'**
  String get goLiveGateOwner;

  /// No description provided for @goLiveGateEvidence.
  ///
  /// In en, this message translates to:
  /// **'Evidence'**
  String get goLiveGateEvidence;

  /// No description provided for @goLiveGateWaiverReason.
  ///
  /// In en, this message translates to:
  /// **'Waiver reason'**
  String get goLiveGateWaiverReason;

  /// No description provided for @goLiveGateData.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get goLiveGateData;

  /// No description provided for @goLiveGateTraining.
  ///
  /// In en, this message translates to:
  /// **'Training'**
  String get goLiveGateTraining;

  /// No description provided for @goLiveGateHardware.
  ///
  /// In en, this message translates to:
  /// **'Hardware'**
  String get goLiveGateHardware;

  /// No description provided for @goLiveGateBackups.
  ///
  /// In en, this message translates to:
  /// **'Backups'**
  String get goLiveGateBackups;

  /// No description provided for @goLiveGateApprovals.
  ///
  /// In en, this message translates to:
  /// **'Approvals'**
  String get goLiveGateApprovals;

  /// No description provided for @goLiveGatePending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get goLiveGatePending;

  /// No description provided for @goLiveGateGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get goLiveGateGreen;

  /// No description provided for @goLiveGateWaived.
  ///
  /// In en, this message translates to:
  /// **'Waived'**
  String get goLiveGateWaived;

  /// No description provided for @goLiveSaveGate.
  ///
  /// In en, this message translates to:
  /// **'Save gate'**
  String get goLiveSaveGate;

  /// No description provided for @goLiveGateSaved.
  ///
  /// In en, this message translates to:
  /// **'Gate saved.'**
  String get goLiveGateSaved;

  /// No description provided for @goLiveOwnerLine.
  ///
  /// In en, this message translates to:
  /// **'Owner: {owner}'**
  String goLiveOwnerLine(Object owner);

  /// No description provided for @goLiveEvidenceLine.
  ///
  /// In en, this message translates to:
  /// **'Evidence: {evidence}'**
  String goLiveEvidenceLine(Object evidence);

  /// No description provided for @goLiveWaiverLine.
  ///
  /// In en, this message translates to:
  /// **'Waived: {reason}'**
  String goLiveWaiverLine(Object reason);

  /// No description provided for @goLiveGateOwnerRequired.
  ///
  /// In en, this message translates to:
  /// **'Gate owner is required.'**
  String get goLiveGateOwnerRequired;

  /// No description provided for @goLiveGateEvidenceRequired.
  ///
  /// In en, this message translates to:
  /// **'Evidence is required for a green gate.'**
  String get goLiveGateEvidenceRequired;

  /// No description provided for @goLiveGateWaiverRequired.
  ///
  /// In en, this message translates to:
  /// **'A reason is required to waive a gate.'**
  String get goLiveGateWaiverRequired;

  /// No description provided for @goLiveSignoff.
  ///
  /// In en, this message translates to:
  /// **'Owner sign-off and rollback plan'**
  String get goLiveSignoff;

  /// No description provided for @goLiveOwnerName.
  ///
  /// In en, this message translates to:
  /// **'Owner name'**
  String get goLiveOwnerName;

  /// No description provided for @goLiveRollbackPlan.
  ///
  /// In en, this message translates to:
  /// **'Rollback plan'**
  String get goLiveRollbackPlan;

  /// No description provided for @goLiveSignoffNote.
  ///
  /// In en, this message translates to:
  /// **'Sign-off note'**
  String get goLiveSignoffNote;

  /// No description provided for @goLiveSignOff.
  ///
  /// In en, this message translates to:
  /// **'Record sign-off'**
  String get goLiveSignOff;

  /// No description provided for @goLiveSignoffSaved.
  ///
  /// In en, this message translates to:
  /// **'Sign-off recorded.'**
  String get goLiveSignoffSaved;

  /// No description provided for @goLiveSignoffMissing.
  ///
  /// In en, this message translates to:
  /// **'Not signed off yet.'**
  String get goLiveSignoffMissing;

  /// No description provided for @goLiveSignedOffBy.
  ///
  /// In en, this message translates to:
  /// **'Signed off by {by} at {at}'**
  String goLiveSignedOffBy(Object at, Object by);

  /// No description provided for @goLiveOwnerNameLine.
  ///
  /// In en, this message translates to:
  /// **'Owner: {owner}'**
  String goLiveOwnerNameLine(Object owner);

  /// No description provided for @goLiveSignoffRequired.
  ///
  /// In en, this message translates to:
  /// **'Owner name and rollback plan are required.'**
  String get goLiveSignoffRequired;

  /// No description provided for @goLiveStatus.
  ///
  /// In en, this message translates to:
  /// **'Go-live status'**
  String get goLiveStatus;

  /// No description provided for @goLiveStatusNotReady.
  ///
  /// In en, this message translates to:
  /// **'Not ready'**
  String get goLiveStatusNotReady;

  /// No description provided for @goLiveStatusReady.
  ///
  /// In en, this message translates to:
  /// **'Ready for cut-over'**
  String get goLiveStatusReady;

  /// No description provided for @goLiveStatusLive.
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get goLiveStatusLive;

  /// No description provided for @goLiveBlockers.
  ///
  /// In en, this message translates to:
  /// **'Blockers'**
  String get goLiveBlockers;

  /// No description provided for @goLiveNoBlockers.
  ///
  /// In en, this message translates to:
  /// **'No blockers. All gates are green or waived, readiness is complete, and sign-off and rollback plan are recorded.'**
  String get goLiveNoBlockers;

  /// No description provided for @goLiveBlockerGate.
  ///
  /// In en, this message translates to:
  /// **'Gate not ready: {gate}'**
  String goLiveBlockerGate(Object gate);

  /// No description provided for @goLiveBlockerSignoff.
  ///
  /// In en, this message translates to:
  /// **'Owner sign-off is missing.'**
  String get goLiveBlockerSignoff;

  /// No description provided for @goLiveBlockerRollback.
  ///
  /// In en, this message translates to:
  /// **'Rollback plan is missing.'**
  String get goLiveBlockerRollback;

  /// No description provided for @goLiveCutoverNote.
  ///
  /// In en, this message translates to:
  /// **'Cut-over note'**
  String get goLiveCutoverNote;

  /// No description provided for @goLiveCutover.
  ///
  /// In en, this message translates to:
  /// **'Record go-live'**
  String get goLiveCutover;

  /// No description provided for @goLiveCutoverSaved.
  ///
  /// In en, this message translates to:
  /// **'Go-live recorded.'**
  String get goLiveCutoverSaved;

  /// No description provided for @goLiveLiveBy.
  ///
  /// In en, this message translates to:
  /// **'Live by {by} at {at}'**
  String goLiveLiveBy(Object at, Object by);

  /// No description provided for @goLiveParallelDays.
  ///
  /// In en, this message translates to:
  /// **'Parallel-run daily comparison'**
  String get goLiveParallelDays;

  /// No description provided for @goLiveNoParallelDays.
  ///
  /// In en, this message translates to:
  /// **'No parallel-run days recorded yet.'**
  String get goLiveNoParallelDays;

  /// No description provided for @goLiveDayDate.
  ///
  /// In en, this message translates to:
  /// **'Date (YYYY-MM-DD)'**
  String get goLiveDayDate;

  /// No description provided for @goLiveSourceLabel.
  ///
  /// In en, this message translates to:
  /// **'Register name'**
  String get goLiveSourceLabel;

  /// No description provided for @goLiveDayNote.
  ///
  /// In en, this message translates to:
  /// **'Day note'**
  String get goLiveDayNote;

  /// No description provided for @goLiveMetricKey.
  ///
  /// In en, this message translates to:
  /// **'Metric key'**
  String get goLiveMetricKey;

  /// No description provided for @goLiveMetricLabel.
  ///
  /// In en, this message translates to:
  /// **'Metric label'**
  String get goLiveMetricLabel;

  /// No description provided for @goLiveRegisterValue.
  ///
  /// In en, this message translates to:
  /// **'Register value'**
  String get goLiveRegisterValue;

  /// No description provided for @goLiveSystemValue.
  ///
  /// In en, this message translates to:
  /// **'CampusCore value'**
  String get goLiveSystemValue;

  /// No description provided for @goLiveAddMetric.
  ///
  /// In en, this message translates to:
  /// **'Add metric'**
  String get goLiveAddMetric;

  /// No description provided for @goLiveRemoveMetric.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get goLiveRemoveMetric;

  /// No description provided for @goLiveMetricsReady.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 metric ready to record.} other{{count} metrics ready to record.}}'**
  String goLiveMetricsReady(num count);

  /// No description provided for @goLiveMetricsEmpty.
  ///
  /// In en, this message translates to:
  /// **'Add at least one metric before recording the day.'**
  String get goLiveMetricsEmpty;

  /// No description provided for @goLiveDayFieldsError.
  ///
  /// In en, this message translates to:
  /// **'Date, register name and at least one metric are required.'**
  String get goLiveDayFieldsError;

  /// No description provided for @goLiveMetricFieldsError.
  ///
  /// In en, this message translates to:
  /// **'Metric key and label are required.'**
  String get goLiveMetricFieldsError;

  /// No description provided for @goLiveMetricValuesError.
  ///
  /// In en, this message translates to:
  /// **'Enter whole numbers of zero or more for the values.'**
  String get goLiveMetricValuesError;

  /// No description provided for @goLiveMetricDuplicate.
  ///
  /// In en, this message translates to:
  /// **'That metric key is already in this day.'**
  String get goLiveMetricDuplicate;

  /// No description provided for @goLiveMetricAdded.
  ///
  /// In en, this message translates to:
  /// **'Metric added.'**
  String get goLiveMetricAdded;

  /// No description provided for @goLiveRecordDay.
  ///
  /// In en, this message translates to:
  /// **'Record day'**
  String get goLiveRecordDay;

  /// No description provided for @goLiveDaySaved.
  ///
  /// In en, this message translates to:
  /// **'Parallel-run day recorded.'**
  String get goLiveDaySaved;

  /// No description provided for @goLiveDayLine.
  ///
  /// In en, this message translates to:
  /// **'{date} · {source}'**
  String goLiveDayLine(Object date, Object source);

  /// No description provided for @goLiveDayMatched.
  ///
  /// In en, this message translates to:
  /// **'All metrics matched.'**
  String get goLiveDayMatched;

  /// No description provided for @goLiveDayVariance.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 difference found.} other{{count} differences found.}}'**
  String goLiveDayVariance(num count);

  /// No description provided for @goLiveMetricLine.
  ///
  /// In en, this message translates to:
  /// **'{label}: register {register}, CampusCore {system}, difference {difference}'**
  String goLiveMetricLine(
    Object difference,
    Object label,
    Object register,
    Object system,
  );

  /// No description provided for @goLiveVariances.
  ///
  /// In en, this message translates to:
  /// **'Open differences'**
  String get goLiveVariances;

  /// No description provided for @goLiveNoVariances.
  ///
  /// In en, this message translates to:
  /// **'No differences to explain.'**
  String get goLiveNoVariances;

  /// No description provided for @goLiveVarianceOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get goLiveVarianceOpen;

  /// No description provided for @goLiveVarianceResolved.
  ///
  /// In en, this message translates to:
  /// **'Resolved'**
  String get goLiveVarianceResolved;

  /// No description provided for @goLiveVarianceExplanation.
  ///
  /// In en, this message translates to:
  /// **'Explanation'**
  String get goLiveVarianceExplanation;

  /// No description provided for @goLiveResolveVariance.
  ///
  /// In en, this message translates to:
  /// **'Save explanation'**
  String get goLiveResolveVariance;

  /// No description provided for @goLiveVarianceSaved.
  ///
  /// In en, this message translates to:
  /// **'Explanation saved.'**
  String get goLiveVarianceSaved;

  /// No description provided for @goLiveExplanationRequired.
  ///
  /// In en, this message translates to:
  /// **'An explanation is required.'**
  String get goLiveExplanationRequired;

  /// No description provided for @goLiveVarianceResolvedLine.
  ///
  /// In en, this message translates to:
  /// **'Explained by {by} at {at}'**
  String goLiveVarianceResolvedLine(Object at, Object by);

  /// No description provided for @navSetupReadiness.
  ///
  /// In en, this message translates to:
  /// **'Setup readiness'**
  String get navSetupReadiness;

  /// No description provided for @setupTitle.
  ///
  /// In en, this message translates to:
  /// **'Setup readiness'**
  String get setupTitle;

  /// No description provided for @setupReadinessPercent.
  ///
  /// In en, this message translates to:
  /// **'Setup readiness {percent}%'**
  String setupReadinessPercent(Object percent);

  /// No description provided for @setupNextStep.
  ///
  /// In en, this message translates to:
  /// **'Next best step: {step}'**
  String setupNextStep(Object step);

  /// No description provided for @setupComplete.
  ///
  /// In en, this message translates to:
  /// **'All setup steps are resolved. Go-live can be approved.'**
  String get setupComplete;

  /// No description provided for @setupEmpty.
  ///
  /// In en, this message translates to:
  /// **'No setup steps are recorded yet. Start with campus.'**
  String get setupEmpty;

  /// No description provided for @setupReadOnly.
  ///
  /// In en, this message translates to:
  /// **'You can view setup progress. A tenant admin can change the steps.'**
  String get setupReadOnly;

  /// No description provided for @setupDenied.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission to view setup readiness.'**
  String get setupDenied;

  /// No description provided for @setupCached.
  ///
  /// In en, this message translates to:
  /// **'Showing the saved snapshot. Changes cannot load while offline.'**
  String get setupCached;

  /// No description provided for @setupErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline and no saved snapshot is available. Reconnect and try again.'**
  String get setupErrorOffline;

  /// No description provided for @setupErrorPermission.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission for this action.'**
  String get setupErrorPermission;

  /// No description provided for @setupErrorNotFound.
  ///
  /// In en, this message translates to:
  /// **'No matching record was found.'**
  String get setupErrorNotFound;

  /// No description provided for @setupErrorConflict.
  ///
  /// In en, this message translates to:
  /// **'A rule or conflict stopped that change.'**
  String get setupErrorConflict;

  /// No description provided for @setupErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The request could not be completed.'**
  String get setupErrorGeneric;

  /// No description provided for @setupRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get setupRetry;

  /// No description provided for @setupNote.
  ///
  /// In en, this message translates to:
  /// **'Note (optional)'**
  String get setupNote;

  /// No description provided for @setupMarkDone.
  ///
  /// In en, this message translates to:
  /// **'Mark done'**
  String get setupMarkDone;

  /// No description provided for @setupSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get setupSkip;

  /// No description provided for @setupReopen.
  ///
  /// In en, this message translates to:
  /// **'Open again'**
  String get setupReopen;

  /// No description provided for @setupSaved.
  ///
  /// In en, this message translates to:
  /// **'Setup step saved.'**
  String get setupSaved;

  /// No description provided for @setupSkipped.
  ///
  /// In en, this message translates to:
  /// **'Setup step skipped.'**
  String get setupSkipped;

  /// No description provided for @setupReopened.
  ///
  /// In en, this message translates to:
  /// **'Setup step opened again.'**
  String get setupReopened;

  /// No description provided for @setupNoticeOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline. The step change is queued and will retry.'**
  String get setupNoticeOffline;

  /// No description provided for @setupQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued changes: {count}'**
  String setupQueued(Object count);

  /// No description provided for @setupFlush.
  ///
  /// In en, this message translates to:
  /// **'Send queued changes'**
  String get setupFlush;

  /// No description provided for @setupStillOffline.
  ///
  /// In en, this message translates to:
  /// **'Still offline. Queued changes stay on this device.'**
  String get setupStillOffline;

  /// No description provided for @setupQueuedSent.
  ///
  /// In en, this message translates to:
  /// **'Queued setup changes sent.'**
  String get setupQueuedSent;

  /// No description provided for @setupStatusTodo.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get setupStatusTodo;

  /// No description provided for @setupStatusDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get setupStatusDone;

  /// No description provided for @setupStatusSkipped.
  ///
  /// In en, this message translates to:
  /// **'Skipped'**
  String get setupStatusSkipped;

  /// No description provided for @setupStepCampus.
  ///
  /// In en, this message translates to:
  /// **'Campus'**
  String get setupStepCampus;

  /// No description provided for @setupStepClasses.
  ///
  /// In en, this message translates to:
  /// **'Classes and sections'**
  String get setupStepClasses;

  /// No description provided for @setupStepSubjects.
  ///
  /// In en, this message translates to:
  /// **'Subjects'**
  String get setupStepSubjects;

  /// No description provided for @setupStepTeachers.
  ///
  /// In en, this message translates to:
  /// **'Teachers'**
  String get setupStepTeachers;

  /// No description provided for @setupStepFeePlans.
  ///
  /// In en, this message translates to:
  /// **'Fee plans'**
  String get setupStepFeePlans;

  /// No description provided for @setupStepStudents.
  ///
  /// In en, this message translates to:
  /// **'Students'**
  String get setupStepStudents;

  /// No description provided for @setupStepIDCards.
  ///
  /// In en, this message translates to:
  /// **'ID cards'**
  String get setupStepIDCards;

  /// No description provided for @setupStepAttendance.
  ///
  /// In en, this message translates to:
  /// **'Attendance'**
  String get setupStepAttendance;

  /// No description provided for @setupStepCommunication.
  ///
  /// In en, this message translates to:
  /// **'Communication'**
  String get setupStepCommunication;

  /// No description provided for @setupDependsOn.
  ///
  /// In en, this message translates to:
  /// **'Needs: {steps}'**
  String setupDependsOn(Object steps);

  /// No description provided for @setupUnlocks.
  ///
  /// In en, this message translates to:
  /// **'Unlocks: {steps}'**
  String setupUnlocks(Object steps);

  /// No description provided for @setupUpdatedBy.
  ///
  /// In en, this message translates to:
  /// **'Marked by {actor} at {at}'**
  String setupUpdatedBy(Object actor, Object at);

  /// No description provided for @setupConfigTitle.
  ///
  /// In en, this message translates to:
  /// **'Numbering, late fee and receipt header'**
  String get setupConfigTitle;

  /// No description provided for @setupNumberingTitle.
  ///
  /// In en, this message translates to:
  /// **'Document numbering'**
  String get setupNumberingTitle;

  /// No description provided for @setupNumberingAdmission.
  ///
  /// In en, this message translates to:
  /// **'Admission number'**
  String get setupNumberingAdmission;

  /// No description provided for @setupNumberingReceipt.
  ///
  /// In en, this message translates to:
  /// **'Receipt number'**
  String get setupNumberingReceipt;

  /// No description provided for @setupNumberingVoucher.
  ///
  /// In en, this message translates to:
  /// **'Voucher number'**
  String get setupNumberingVoucher;

  /// No description provided for @setupNumberingPattern.
  ///
  /// In en, this message translates to:
  /// **'Pattern'**
  String get setupNumberingPattern;

  /// No description provided for @setupNumberingNext.
  ///
  /// In en, this message translates to:
  /// **'Next number'**
  String get setupNumberingNext;

  /// No description provided for @setupNumberingExample.
  ///
  /// In en, this message translates to:
  /// **'Live example: {example}'**
  String setupNumberingExample(String example);

  /// No description provided for @setupNumberingHelp.
  ///
  /// In en, this message translates to:
  /// **'Use {year} for the year and {seq} for the number.'**
  String setupNumberingHelp(String year, String seq);

  /// No description provided for @setupNumberingInvalid.
  ///
  /// In en, this message translates to:
  /// **'Each pattern needs {seq} once and no other braces.'**
  String setupNumberingInvalid(String seq);

  /// No description provided for @setupAdmissionNumberTooLong.
  ///
  /// In en, this message translates to:
  /// **'Admission numbers must be 40 characters or fewer.'**
  String get setupAdmissionNumberTooLong;

  /// No description provided for @setupLateFeeTitle.
  ///
  /// In en, this message translates to:
  /// **'Late-fee rule'**
  String get setupLateFeeTitle;

  /// No description provided for @setupLateFeeEnabled.
  ///
  /// In en, this message translates to:
  /// **'Charge a late fee'**
  String get setupLateFeeEnabled;

  /// No description provided for @setupLateFeeGrace.
  ///
  /// In en, this message translates to:
  /// **'Grace days'**
  String get setupLateFeeGrace;

  /// No description provided for @setupLateFeeAmount.
  ///
  /// In en, this message translates to:
  /// **'Fee amount (rupees)'**
  String get setupLateFeeAmount;

  /// No description provided for @setupLateFeeFrequency.
  ///
  /// In en, this message translates to:
  /// **'How often'**
  String get setupLateFeeFrequency;

  /// No description provided for @setupLateFeeOneTime.
  ///
  /// In en, this message translates to:
  /// **'One time'**
  String get setupLateFeeOneTime;

  /// No description provided for @setupLateFeeWeekly.
  ///
  /// In en, this message translates to:
  /// **'Every week'**
  String get setupLateFeeWeekly;

  /// No description provided for @setupLateFeeMonthly.
  ///
  /// In en, this message translates to:
  /// **'Every month'**
  String get setupLateFeeMonthly;

  /// No description provided for @setupLateFeeSummary.
  ///
  /// In en, this message translates to:
  /// **'After {grace} grace days: {amount} {frequency}'**
  String setupLateFeeSummary(int grace, String amount, String frequency);

  /// No description provided for @setupLateFeeDisabled.
  ///
  /// In en, this message translates to:
  /// **'Late fee is off.'**
  String get setupLateFeeDisabled;

  /// No description provided for @setupReceiptHeaderTitle.
  ///
  /// In en, this message translates to:
  /// **'Receipt header'**
  String get setupReceiptHeaderTitle;

  /// No description provided for @setupReceiptNameLatin.
  ///
  /// In en, this message translates to:
  /// **'School name (English)'**
  String get setupReceiptNameLatin;

  /// No description provided for @setupReceiptNameUrdu.
  ///
  /// In en, this message translates to:
  /// **'School name (Urdu)'**
  String get setupReceiptNameUrdu;

  /// No description provided for @setupReceiptAddress.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get setupReceiptAddress;

  /// No description provided for @setupReceiptFooter.
  ///
  /// In en, this message translates to:
  /// **'Footer'**
  String get setupReceiptFooter;

  /// No description provided for @setupReceiptPreviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Live receipt header preview'**
  String get setupReceiptPreviewTitle;

  /// No description provided for @setupReceiptPreviewPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'School name'**
  String get setupReceiptPreviewPlaceholder;

  /// No description provided for @setupReceiptPreviewReceipt.
  ///
  /// In en, this message translates to:
  /// **'RECEIPT'**
  String get setupReceiptPreviewReceipt;

  /// No description provided for @setupConfigSave.
  ///
  /// In en, this message translates to:
  /// **'Save setup details'**
  String get setupConfigSave;

  /// No description provided for @setupConfigSaved.
  ///
  /// In en, this message translates to:
  /// **'Numbering, late fee and receipt header saved.'**
  String get setupConfigSaved;

  /// No description provided for @setupConfigNoticeOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline. The configuration change is queued and will retry.'**
  String get setupConfigNoticeOffline;

  /// No description provided for @setupConfigInvalidAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid fee amount in rupees.'**
  String get setupConfigInvalidAmount;

  /// No description provided for @setupConfigInvalidGrace.
  ///
  /// In en, this message translates to:
  /// **'Grace days must be a whole number from 0 to 60.'**
  String get setupConfigInvalidGrace;

  /// No description provided for @setupConfigInvalidNext.
  ///
  /// In en, this message translates to:
  /// **'Next number must be a whole number from 1 to 999999999.'**
  String get setupConfigInvalidNext;

  /// No description provided for @goLiveBlockerSetup.
  ///
  /// In en, this message translates to:
  /// **'Setup step not complete: {step}'**
  String goLiveBlockerSetup(String step);

  /// No description provided for @crashTitle.
  ///
  /// In en, this message translates to:
  /// **'Crash reports'**
  String get crashTitle;

  /// No description provided for @crashStartupBody.
  ///
  /// In en, this message translates to:
  /// **'CampusCore keeps a local diagnostic log. With your permission, it can also send redacted crash reports to help fix problems. No personal, school or financial data is included. You can change this later in Settings.'**
  String get crashStartupBody;

  /// No description provided for @crashAllow.
  ///
  /// In en, this message translates to:
  /// **'Allow crash reports'**
  String get crashAllow;

  /// No description provided for @crashDeny.
  ///
  /// In en, this message translates to:
  /// **'Do not send'**
  String get crashDeny;

  /// No description provided for @crashSaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save the crash-report choice.'**
  String get crashSaveError;

  /// No description provided for @crashPanelTitle.
  ///
  /// In en, this message translates to:
  /// **'Crash reports and diagnostics'**
  String get crashPanelTitle;

  /// No description provided for @crashClearLog.
  ///
  /// In en, this message translates to:
  /// **'Clear log'**
  String get crashClearLog;

  /// No description provided for @crashRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get crashRefresh;

  /// No description provided for @crashUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Crash-report settings are available after a workspace opens.'**
  String get crashUnavailable;

  /// No description provided for @crashConsentPrompt.
  ///
  /// In en, this message translates to:
  /// **'Crash reports are off. Choose whether CampusCore may send redacted crash reports to help fix problems.'**
  String get crashConsentPrompt;

  /// No description provided for @crashConsentAllowed.
  ///
  /// In en, this message translates to:
  /// **'Crash reports are allowed. Only redacted build, error type and stack text are sent.'**
  String get crashConsentAllowed;

  /// No description provided for @crashConsentOff.
  ///
  /// In en, this message translates to:
  /// **'Crash reports are off. Nothing is sent.'**
  String get crashConsentOff;

  /// No description provided for @crashReadChoiceError.
  ///
  /// In en, this message translates to:
  /// **'Could not read the crash-report choice.'**
  String get crashReadChoiceError;

  /// No description provided for @crashReadLogsError.
  ///
  /// In en, this message translates to:
  /// **'Could not read the crash logs.'**
  String get crashReadLogsError;

  /// No description provided for @crashClearError.
  ///
  /// In en, this message translates to:
  /// **'Could not clear the crash logs.'**
  String get crashClearError;

  /// No description provided for @crashLoadingLog.
  ///
  /// In en, this message translates to:
  /// **'Loading crash log...'**
  String get crashLoadingLog;

  /// No description provided for @crashNoLocal.
  ///
  /// In en, this message translates to:
  /// **'No local crash records yet.'**
  String get crashNoLocal;

  /// No description provided for @crashNoSent.
  ///
  /// In en, this message translates to:
  /// **'No crash reports have been sent.'**
  String get crashNoSent;

  /// No description provided for @crashLocalLog.
  ///
  /// In en, this message translates to:
  /// **'Local crash log'**
  String get crashLocalLog;

  /// No description provided for @crashSentLog.
  ///
  /// In en, this message translates to:
  /// **'Sent crash reports'**
  String get crashSentLog;

  /// No description provided for @crashBuildLabel.
  ///
  /// In en, this message translates to:
  /// **'build {build}'**
  String crashBuildLabel(String build);

  /// No description provided for @crashTypeLabel.
  ///
  /// In en, this message translates to:
  /// **'Type: {type}'**
  String crashTypeLabel(String type);

  /// No description provided for @crashReasonLabel.
  ///
  /// In en, this message translates to:
  /// **'Reason: {reason}'**
  String crashReasonLabel(String reason);

  /// No description provided for @settingsProfileTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings profile'**
  String get settingsProfileTitle;

  /// No description provided for @settingsProfileIntro.
  ///
  /// In en, this message translates to:
  /// **'Export or import non-secret preferences, shortcuts and layouts. Files never include passwords, keys or school data.'**
  String get settingsProfileIntro;

  /// No description provided for @settingsProfilePathLabel.
  ///
  /// In en, this message translates to:
  /// **'Profile file path'**
  String get settingsProfilePathLabel;

  /// No description provided for @settingsProfileBrowse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get settingsProfileBrowse;

  /// No description provided for @settingsProfileExport.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get settingsProfileExport;

  /// No description provided for @settingsProfilePreview.
  ///
  /// In en, this message translates to:
  /// **'Preview import'**
  String get settingsProfilePreview;

  /// No description provided for @settingsProfileExportPathError.
  ///
  /// In en, this message translates to:
  /// **'Enter a file path for the export.'**
  String get settingsProfileExportPathError;

  /// No description provided for @settingsProfileWriteError.
  ///
  /// In en, this message translates to:
  /// **'Could not write the settings profile file.'**
  String get settingsProfileWriteError;

  /// No description provided for @settingsProfileExported.
  ///
  /// In en, this message translates to:
  /// **'Settings profile exported to {path}.'**
  String settingsProfileExported(String path);

  /// No description provided for @settingsProfilePreviewPathError.
  ///
  /// In en, this message translates to:
  /// **'Enter a file path to preview an import.'**
  String get settingsProfilePreviewPathError;

  /// No description provided for @settingsProfileReadError.
  ///
  /// In en, this message translates to:
  /// **'Could not read the settings profile file.'**
  String get settingsProfileReadError;

  /// No description provided for @settingsProfileStoredReadError.
  ///
  /// In en, this message translates to:
  /// **'Could not read the saved settings. Defaults are used.'**
  String get settingsProfileStoredReadError;

  /// No description provided for @settingsProfileSaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save the imported settings profile.'**
  String get settingsProfileSaveError;

  /// No description provided for @settingsProfileImported.
  ///
  /// In en, this message translates to:
  /// **'Settings profile imported.'**
  String get settingsProfileImported;

  /// No description provided for @settingsProfileCancelled.
  ///
  /// In en, this message translates to:
  /// **'Import cancelled.'**
  String get settingsProfileCancelled;

  /// No description provided for @settingsProfileChangesTitle.
  ///
  /// In en, this message translates to:
  /// **'Changes to import'**
  String get settingsProfileChangesTitle;

  /// No description provided for @settingsProfileConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm import'**
  String get settingsProfileConfirm;

  /// No description provided for @settingsProfileNoChanges.
  ///
  /// In en, this message translates to:
  /// **'No changes to import.'**
  String get settingsProfileNoChanges;

  /// No description provided for @settingsProfileClosePreview.
  ///
  /// In en, this message translates to:
  /// **'Close preview'**
  String get settingsProfileClosePreview;

  /// No description provided for @settingsProfilePickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose settings profile'**
  String get settingsProfilePickerTitle;

  /// No description provided for @settingsProfilePickerUp.
  ///
  /// In en, this message translates to:
  /// **'Up one folder'**
  String get settingsProfilePickerUp;

  /// No description provided for @settingsProfilePickerOpenError.
  ///
  /// In en, this message translates to:
  /// **'Could not open this folder.'**
  String get settingsProfilePickerOpenError;

  /// No description provided for @settingsProfilePickerEmpty.
  ///
  /// In en, this message translates to:
  /// **'No .json files in this folder.'**
  String get settingsProfilePickerEmpty;

  /// No description provided for @settingsProfileEmptyValue.
  ///
  /// In en, this message translates to:
  /// **'empty'**
  String get settingsProfileEmptyValue;

  /// No description provided for @settingsProfileKindAdded.
  ///
  /// In en, this message translates to:
  /// **'added'**
  String get settingsProfileKindAdded;

  /// No description provided for @settingsProfileKindChanged.
  ///
  /// In en, this message translates to:
  /// **'changed'**
  String get settingsProfileKindChanged;

  /// No description provided for @settingsProfileKindRemoved.
  ///
  /// In en, this message translates to:
  /// **'removed'**
  String get settingsProfileKindRemoved;

  /// No description provided for @settingsProfileErrorNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'The file contains a key or action that is not allowed.'**
  String get settingsProfileErrorNotAllowed;

  /// No description provided for @settingsProfileErrorInvalidValue.
  ///
  /// In en, this message translates to:
  /// **'The file contains a value that is not supported.'**
  String get settingsProfileErrorInvalidValue;

  /// No description provided for @settingsProfileErrorTooManyEntries.
  ///
  /// In en, this message translates to:
  /// **'The file has too many entries in one section.'**
  String get settingsProfileErrorTooManyEntries;

  /// No description provided for @settingsProfileErrorTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The settings profile file is too large.'**
  String get settingsProfileErrorTooLarge;

  /// No description provided for @settingsProfileErrorInvalidJson.
  ///
  /// In en, this message translates to:
  /// **'The settings profile is not valid JSON.'**
  String get settingsProfileErrorInvalidJson;

  /// No description provided for @settingsProfileErrorInvalidShape.
  ///
  /// In en, this message translates to:
  /// **'The settings profile shape is not supported.'**
  String get settingsProfileErrorInvalidShape;

  /// No description provided for @settingsProfileErrorUnknownField.
  ///
  /// In en, this message translates to:
  /// **'The settings profile has an unknown top-level field.'**
  String get settingsProfileErrorUnknownField;

  /// No description provided for @settingsProfileErrorWrongFormat.
  ///
  /// In en, this message translates to:
  /// **'The settings profile format is not supported.'**
  String get settingsProfileErrorWrongFormat;

  /// No description provided for @settingsProfileErrorUnsupportedVersion.
  ///
  /// In en, this message translates to:
  /// **'The settings profile version is not supported.'**
  String get settingsProfileErrorUnsupportedVersion;

  /// No description provided for @osLimitUnsupportedOs.
  ///
  /// In en, this message translates to:
  /// **'This operating system is not supported.'**
  String get osLimitUnsupportedOs;

  /// No description provided for @osLimitUnsupportedArch.
  ///
  /// In en, this message translates to:
  /// **'This app needs a 64-bit device.'**
  String get osLimitUnsupportedArch;

  /// No description provided for @osLimitTooOld.
  ///
  /// In en, this message translates to:
  /// **'This operating system version is too old.'**
  String get osLimitTooOld;

  /// No description provided for @osLimitHardwareMissing.
  ///
  /// In en, this message translates to:
  /// **'This device has no supported biometric hardware.'**
  String get osLimitHardwareMissing;

  /// No description provided for @osAboutTitle.
  ///
  /// In en, this message translates to:
  /// **'About is limited on this device'**
  String get osAboutTitle;

  /// No description provided for @osSettingsProfileTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings profile is not available'**
  String get osSettingsProfileTitle;

  /// No description provided for @osCrashReportingTitle.
  ///
  /// In en, this message translates to:
  /// **'Crash reporting is limited on this device'**
  String get osCrashReportingTitle;

  /// No description provided for @osDeepLinksTitle.
  ///
  /// In en, this message translates to:
  /// **'Deep links are not available'**
  String get osDeepLinksTitle;

  /// No description provided for @osNotificationPreferencesTitle.
  ///
  /// In en, this message translates to:
  /// **'Notification preferences are not available'**
  String get osNotificationPreferencesTitle;

  /// No description provided for @osBiometricAppLockTitle.
  ///
  /// In en, this message translates to:
  /// **'Biometric unlock is not available'**
  String get osBiometricAppLockTitle;

  /// No description provided for @osAboutBody.
  ///
  /// In en, this message translates to:
  /// **'Use the help or status page, or contact support.'**
  String get osAboutBody;

  /// No description provided for @osSettingsProfileBody.
  ///
  /// In en, this message translates to:
  /// **'Export and import are off. Theme and language still work in this session.'**
  String get osSettingsProfileBody;

  /// No description provided for @osCrashReportingBody.
  ///
  /// In en, this message translates to:
  /// **'Crash reports are not sent. Only the local diagnostic log is kept.'**
  String get osCrashReportingBody;

  /// No description provided for @osDeepLinksBody.
  ///
  /// In en, this message translates to:
  /// **'CampusCore links cannot open on this device. Open the screen manually.'**
  String get osDeepLinksBody;

  /// No description provided for @osNotificationPreferencesBody.
  ///
  /// In en, this message translates to:
  /// **'Alerts still show in the in-app list.'**
  String get osNotificationPreferencesBody;

  /// No description provided for @osBiometricAppLockBody.
  ///
  /// In en, this message translates to:
  /// **'PIN and recovery-code unlock still work.'**
  String get osBiometricAppLockBody;

  /// No description provided for @osAboutAlternative.
  ///
  /// In en, this message translates to:
  /// **'Use the help or status page, or contact support.'**
  String get osAboutAlternative;

  /// No description provided for @osSettingsProfileAlternative.
  ///
  /// In en, this message translates to:
  /// **'Set preferences manually. Theme and language still work in this session.'**
  String get osSettingsProfileAlternative;

  /// No description provided for @osCrashReportingAlternative.
  ///
  /// In en, this message translates to:
  /// **'Open the local diagnostic log below.'**
  String get osCrashReportingAlternative;

  /// No description provided for @osDeepLinksAlternative.
  ///
  /// In en, this message translates to:
  /// **'Open the screen manually.'**
  String get osDeepLinksAlternative;

  /// No description provided for @osNotificationPreferencesAlternative.
  ///
  /// In en, this message translates to:
  /// **'Read notices in the in-app list.'**
  String get osNotificationPreferencesAlternative;

  /// No description provided for @osBiometricAppLockAlternative.
  ///
  /// In en, this message translates to:
  /// **'Use PIN or recovery code.'**
  String get osBiometricAppLockAlternative;

  /// No description provided for @osAboutDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'About CampusCore'**
  String get osAboutDialogTitle;

  /// No description provided for @osAboutNoticeHeading.
  ///
  /// In en, this message translates to:
  /// **'About is not available on this device'**
  String get osAboutNoticeHeading;

  /// No description provided for @osAboutNoticeUnsupportedOs.
  ///
  /// In en, this message translates to:
  /// **'This platform is not a supported CampusCore client. Use a supported Windows, Android, iOS or macOS device.'**
  String get osAboutNoticeUnsupportedOs;

  /// No description provided for @osAboutNoticeUnsupportedArch.
  ///
  /// In en, this message translates to:
  /// **'CampusCore needs a 64-bit device. This device reports a 32-bit platform.'**
  String get osAboutNoticeUnsupportedArch;

  /// No description provided for @osAboutNoticeTooOld.
  ///
  /// In en, this message translates to:
  /// **'This operating system is older than the supported version. Update the operating system to use About and system information.'**
  String get osAboutNoticeTooOld;

  /// No description provided for @osAboutNoticeHardwareMissing.
  ///
  /// In en, this message translates to:
  /// **'This device does not have the hardware this feature needs.'**
  String get osAboutNoticeHardwareMissing;

  /// No description provided for @osAboutNoticeAlternative.
  ///
  /// In en, this message translates to:
  /// **'Contact your school administrator for help with this device.'**
  String get osAboutNoticeAlternative;

  /// No description provided for @osNotificationDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Notification preferences'**
  String get osNotificationDialogTitle;

  /// No description provided for @osNotificationNoticeHeading.
  ///
  /// In en, this message translates to:
  /// **'Notification preferences are not available on this device'**
  String get osNotificationNoticeHeading;

  /// No description provided for @osNotificationNoticeMessage.
  ///
  /// In en, this message translates to:
  /// **'This operating system does not support this feature. Alerts still show inside CampusCore.'**
  String get osNotificationNoticeMessage;

  /// No description provided for @osNotificationNoticeAlternative.
  ///
  /// In en, this message translates to:
  /// **'Keep reading alerts inside the app'**
  String get osNotificationNoticeAlternative;

  /// No description provided for @osDeepLinkDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'CampusCore link'**
  String get osDeepLinkDialogTitle;

  /// No description provided for @osDeepLinksInvalidMessage.
  ///
  /// In en, this message translates to:
  /// **'This link is not valid or has expired. Open the screen manually.'**
  String get osDeepLinksInvalidMessage;

  /// No description provided for @crashExportLog.
  ///
  /// In en, this message translates to:
  /// **'Export log'**
  String get crashExportLog;

  /// No description provided for @crashExportSaved.
  ///
  /// In en, this message translates to:
  /// **'Exported redacted log to {path}.'**
  String crashExportSaved(String path);

  /// No description provided for @crashExportError.
  ///
  /// In en, this message translates to:
  /// **'Could not export the crash log.'**
  String get crashExportError;

  /// No description provided for @crashDurationLabel.
  ///
  /// In en, this message translates to:
  /// **'Took {ms} ms'**
  String crashDurationLabel(int ms);

  /// No description provided for @crashPolicyTitle.
  ///
  /// In en, this message translates to:
  /// **'Crash policy'**
  String get crashPolicyTitle;

  /// No description provided for @crashPolicyCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Crash reporting policy'**
  String get crashPolicyCardTitle;

  /// No description provided for @crashPolicyBody.
  ///
  /// In en, this message translates to:
  /// **'Allow CampusCore to accept redacted crash reports from this school. Reports contain only the build, error type and redacted stack text. No personal, school or financial data is sent.'**
  String get crashPolicyBody;

  /// No description provided for @crashPolicyAllowTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow crash uploads'**
  String get crashPolicyAllowTitle;

  /// No description provided for @crashPolicyAllowed.
  ///
  /// In en, this message translates to:
  /// **'Crash reporting is allowed for this school.'**
  String get crashPolicyAllowed;

  /// No description provided for @crashPolicyOff.
  ///
  /// In en, this message translates to:
  /// **'Crash reporting is off for this school.'**
  String get crashPolicyOff;

  /// No description provided for @crashPolicyReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only access. A platform operator with crash-policy manage permission can change this.'**
  String get crashPolicyReadOnly;

  /// No description provided for @crashPolicyImmediateNote.
  ///
  /// In en, this message translates to:
  /// **'The upload route applies a change immediately. Clients read the policy at their next start.'**
  String get crashPolicyImmediateNote;

  /// No description provided for @crashPolicySave.
  ///
  /// In en, this message translates to:
  /// **'Save policy'**
  String get crashPolicySave;

  /// No description provided for @crashPolicySavedAllowed.
  ///
  /// In en, this message translates to:
  /// **'Crash reporting allowed for this school.'**
  String get crashPolicySavedAllowed;

  /// No description provided for @crashPolicySavedOff.
  ///
  /// In en, this message translates to:
  /// **'Crash reporting turned off for this school.'**
  String get crashPolicySavedOff;

  /// No description provided for @crashPolicyDeniedTitle.
  ///
  /// In en, this message translates to:
  /// **'Access denied'**
  String get crashPolicyDeniedTitle;

  /// No description provided for @crashPolicyPermissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Crash-policy permission is required.'**
  String get crashPolicyPermissionRequired;

  /// No description provided for @crashPolicyRecheck.
  ///
  /// In en, this message translates to:
  /// **'Recheck access'**
  String get crashPolicyRecheck;

  /// No description provided for @crashPolicyOfflineTitle.
  ///
  /// In en, this message translates to:
  /// **'Console API offline'**
  String get crashPolicyOfflineTitle;

  /// No description provided for @crashPolicyOfflineBody.
  ///
  /// In en, this message translates to:
  /// **'Check the connection and try again. No policy change was saved.'**
  String get crashPolicyOfflineBody;

  /// No description provided for @crashPolicyApiUnreachable.
  ///
  /// In en, this message translates to:
  /// **'The console API is unreachable.'**
  String get crashPolicyApiUnreachable;

  /// No description provided for @crashPolicyLoadErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Unable to load the crash-reporting policy'**
  String get crashPolicyLoadErrorTitle;

  /// No description provided for @crashPolicySomethingWrong.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong.'**
  String get crashPolicySomethingWrong;

  /// No description provided for @crashPolicyLoadError.
  ///
  /// In en, this message translates to:
  /// **'Failed to load the crash-reporting policy.'**
  String get crashPolicyLoadError;

  /// No description provided for @crashPolicySaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save the crash-reporting policy.'**
  String get crashPolicySaveError;

  /// No description provided for @crashPolicyRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get crashPolicyRetry;

  /// No description provided for @navDefaulters.
  ///
  /// In en, this message translates to:
  /// **'Fee follow-up'**
  String get navDefaulters;

  /// No description provided for @defaulterTitle.
  ///
  /// In en, this message translates to:
  /// **'Fee follow-up'**
  String get defaulterTitle;

  /// No description provided for @defaulterSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Ageing, polite reminders, call tasks and promises to pay'**
  String get defaulterSubtitle;

  /// No description provided for @defaulterReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only access. A user with fee follow-up permission can send reminders and record promises.'**
  String get defaulterReadOnly;

  /// No description provided for @defaulterOfflineBanner.
  ///
  /// In en, this message translates to:
  /// **'Showing the last loaded list. This device is offline.'**
  String get defaulterOfflineBanner;

  /// No description provided for @defaulterQueuedBanner.
  ///
  /// In en, this message translates to:
  /// **'Changes waiting to sync: {count}.'**
  String defaulterQueuedBanner(int count);

  /// No description provided for @defaulterFlush.
  ///
  /// In en, this message translates to:
  /// **'Sync waiting changes'**
  String get defaulterFlush;

  /// No description provided for @defaulterFlushDone.
  ///
  /// In en, this message translates to:
  /// **'Waiting changes synced.'**
  String get defaulterFlushDone;

  /// No description provided for @defaulterRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get defaulterRefresh;

  /// No description provided for @defaulterQueuedNotice.
  ///
  /// In en, this message translates to:
  /// **'Saved on this device. It will sync when the connection returns.'**
  String get defaulterQueuedNotice;

  /// No description provided for @defaulterSavedStage.
  ///
  /// In en, this message translates to:
  /// **'{stage} recorded.'**
  String defaulterSavedStage(String stage);

  /// No description provided for @defaulterSavedPromise.
  ///
  /// In en, this message translates to:
  /// **'Promise to pay saved.'**
  String get defaulterSavedPromise;

  /// No description provided for @defaulterSavedDecision.
  ///
  /// In en, this message translates to:
  /// **'Promise marked {decision}.'**
  String defaulterSavedDecision(String decision);

  /// No description provided for @defaulterErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Unable to load fee follow-up'**
  String get defaulterErrorTitle;

  /// No description provided for @defaulterErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device cannot reach the server.'**
  String get defaulterErrorOffline;

  /// No description provided for @defaulterErrorPermission.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission to open fee follow-up.'**
  String get defaulterErrorPermission;

  /// No description provided for @defaulterErrorNotFound.
  ///
  /// In en, this message translates to:
  /// **'The record was not found in this branch.'**
  String get defaulterErrorNotFound;

  /// No description provided for @defaulterErrorConflict.
  ///
  /// In en, this message translates to:
  /// **'This change conflicts with the current record. Refresh and try again.'**
  String get defaulterErrorConflict;

  /// No description provided for @defaulterErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The request could not be completed.'**
  String get defaulterErrorGeneric;

  /// No description provided for @defaulterEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No outstanding fee balances'**
  String get defaulterEmptyTitle;

  /// No description provided for @defaulterEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'There are no overdue balances in this branch.'**
  String get defaulterEmptyBody;

  /// No description provided for @defaulterFamilyFallback.
  ///
  /// In en, this message translates to:
  /// **'Family'**
  String get defaulterFamilyFallback;

  /// No description provided for @defaulterTotalLabel.
  ///
  /// In en, this message translates to:
  /// **'Total outstanding'**
  String get defaulterTotalLabel;

  /// No description provided for @defaulterOldestDue.
  ///
  /// In en, this message translates to:
  /// **'Oldest open charge: {date}'**
  String defaulterOldestDue(String date);

  /// No description provided for @defaulterDaysOverdue.
  ///
  /// In en, this message translates to:
  /// **'{days} days overdue'**
  String defaulterDaysOverdue(int days);

  /// No description provided for @defaulterBucketCurrent.
  ///
  /// In en, this message translates to:
  /// **'Due today or later'**
  String get defaulterBucketCurrent;

  /// No description provided for @defaulterBucket1to7.
  ///
  /// In en, this message translates to:
  /// **'1-7 days'**
  String get defaulterBucket1to7;

  /// No description provided for @defaulterBucket8to30.
  ///
  /// In en, this message translates to:
  /// **'8-30 days'**
  String get defaulterBucket8to30;

  /// No description provided for @defaulterBucket31to60.
  ///
  /// In en, this message translates to:
  /// **'31-60 days'**
  String get defaulterBucket31to60;

  /// No description provided for @defaulterBucket61plus.
  ///
  /// In en, this message translates to:
  /// **'61+ days'**
  String get defaulterBucket61plus;

  /// No description provided for @defaulterStageReminder.
  ///
  /// In en, this message translates to:
  /// **'Reminder'**
  String get defaulterStageReminder;

  /// No description provided for @defaulterStageCall.
  ///
  /// In en, this message translates to:
  /// **'Call'**
  String get defaulterStageCall;

  /// No description provided for @defaulterStageMeeting.
  ///
  /// In en, this message translates to:
  /// **'Meeting'**
  String get defaulterStageMeeting;

  /// No description provided for @defaulterStageNone.
  ///
  /// In en, this message translates to:
  /// **'No action due'**
  String get defaulterStageNone;

  /// No description provided for @defaulterCurrentStage.
  ///
  /// In en, this message translates to:
  /// **'Last stage: {stage}'**
  String defaulterCurrentStage(String stage);

  /// No description provided for @defaulterNextStage.
  ///
  /// In en, this message translates to:
  /// **'Next step: {stage}'**
  String defaulterNextStage(String stage);

  /// No description provided for @defaulterActionReminder.
  ///
  /// In en, this message translates to:
  /// **'Send reminder'**
  String get defaulterActionReminder;

  /// No description provided for @defaulterActionCall.
  ///
  /// In en, this message translates to:
  /// **'Create call task'**
  String get defaulterActionCall;

  /// No description provided for @defaulterActionMeeting.
  ///
  /// In en, this message translates to:
  /// **'Schedule meeting'**
  String get defaulterActionMeeting;

  /// No description provided for @defaulterRecordStageTitle.
  ///
  /// In en, this message translates to:
  /// **'Record {stage}'**
  String defaulterRecordStageTitle(String stage);

  /// No description provided for @defaulterStageMessageLabel.
  ///
  /// In en, this message translates to:
  /// **'Message (dignity-safe wording)'**
  String get defaulterStageMessageLabel;

  /// No description provided for @defaulterStageToneHint.
  ///
  /// In en, this message translates to:
  /// **'Do not use shaming or threatening words. The server refuses them.'**
  String get defaulterStageToneHint;

  /// No description provided for @defaulterStageMessageRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a message.'**
  String get defaulterStageMessageRequired;

  /// No description provided for @defaulterDefaultMessageReminder.
  ///
  /// In en, this message translates to:
  /// **'Assalam-o-Alaikum. This is a polite reminder that a school fee balance is outstanding. If it is already paid, please ignore this message. Thank you.'**
  String get defaulterDefaultMessageReminder;

  /// No description provided for @defaulterDefaultMessageCall.
  ///
  /// In en, this message translates to:
  /// **'Assalam-o-Alaikum. We would like a short phone call to agree on a comfortable payment plan for the school fee balance. Please tell us a suitable time. Thank you.'**
  String get defaulterDefaultMessageCall;

  /// No description provided for @defaulterDefaultMessageMeeting.
  ///
  /// In en, this message translates to:
  /// **'Assalam-o-Alaikum. We would appreciate a brief meeting at your convenience to review the school fee balance and agree on a payment plan for your family. Thank you.'**
  String get defaulterDefaultMessageMeeting;

  /// No description provided for @defaulterPromiseOpen.
  ///
  /// In en, this message translates to:
  /// **'Promise open'**
  String get defaulterPromiseOpen;

  /// No description provided for @defaulterPromiseKept.
  ///
  /// In en, this message translates to:
  /// **'Promise kept'**
  String get defaulterPromiseKept;

  /// No description provided for @defaulterPromiseBroken.
  ///
  /// In en, this message translates to:
  /// **'Promise broken'**
  String get defaulterPromiseBroken;

  /// No description provided for @defaulterPromiseCancelled.
  ///
  /// In en, this message translates to:
  /// **'Promise cancelled'**
  String get defaulterPromiseCancelled;

  /// No description provided for @defaulterPromiseLabel.
  ///
  /// In en, this message translates to:
  /// **'Promise {amount} due {date}'**
  String defaulterPromiseLabel(String amount, String date);

  /// No description provided for @defaulterCreatePromise.
  ///
  /// In en, this message translates to:
  /// **'Promise to pay'**
  String get defaulterCreatePromise;

  /// No description provided for @defaulterPromiseAmountLabel.
  ///
  /// In en, this message translates to:
  /// **'Promise amount'**
  String get defaulterPromiseAmountLabel;

  /// No description provided for @defaulterPromiseDateLabel.
  ///
  /// In en, this message translates to:
  /// **'Promised date (YYYY-MM-DD)'**
  String get defaulterPromiseDateLabel;

  /// No description provided for @defaulterPromiseNoteLabel.
  ///
  /// In en, this message translates to:
  /// **'Note (optional)'**
  String get defaulterPromiseNoteLabel;

  /// No description provided for @defaulterPromiseInvalidAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter a positive amount with up to two decimals.'**
  String get defaulterPromiseInvalidAmount;

  /// No description provided for @defaulterPromiseInvalidDate.
  ///
  /// In en, this message translates to:
  /// **'Enter the date as YYYY-MM-DD.'**
  String get defaulterPromiseInvalidDate;

  /// No description provided for @defaulterPromiseNoteRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a short reason.'**
  String get defaulterPromiseNoteRequired;

  /// No description provided for @defaulterMarkKept.
  ///
  /// In en, this message translates to:
  /// **'Mark kept'**
  String get defaulterMarkKept;

  /// No description provided for @defaulterMarkBroken.
  ///
  /// In en, this message translates to:
  /// **'Mark broken'**
  String get defaulterMarkBroken;

  /// No description provided for @defaulterCancelPromise.
  ///
  /// In en, this message translates to:
  /// **'Cancel promise'**
  String get defaulterCancelPromise;

  /// No description provided for @defaulterDecisionNoteLabel.
  ///
  /// In en, this message translates to:
  /// **'Reason or note'**
  String get defaulterDecisionNoteLabel;

  /// No description provided for @defaulterDecisionTitle.
  ///
  /// In en, this message translates to:
  /// **'Mark promise {decision}'**
  String defaulterDecisionTitle(String decision);

  /// No description provided for @defaulterCallTasksTitle.
  ///
  /// In en, this message translates to:
  /// **'Call and meeting tasks'**
  String get defaulterCallTasksTitle;

  /// No description provided for @defaulterCallTaskItem.
  ///
  /// In en, this message translates to:
  /// **'{stage} task for {student}'**
  String defaulterCallTaskItem(String stage, String student);

  /// No description provided for @defaulterSummary.
  ///
  /// In en, this message translates to:
  /// **'Families: {families} · Open tasks: {tasks}'**
  String defaulterSummary(int families, int tasks);

  /// No description provided for @defaulterOpenPromiseLabel.
  ///
  /// In en, this message translates to:
  /// **'Open promise'**
  String get defaulterOpenPromiseLabel;

  /// No description provided for @defaulterNoNextStage.
  ///
  /// In en, this message translates to:
  /// **'No next step due'**
  String get defaulterNoNextStage;

  /// No description provided for @navWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Desktop workspace'**
  String get navWorkspace;

  /// No description provided for @workspaceTitle.
  ///
  /// In en, this message translates to:
  /// **'Desktop workspace'**
  String get workspaceTitle;

  /// No description provided for @workspaceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Move the workspace safely, check the storage budget and see first-sync progress.'**
  String get workspaceSubtitle;

  /// No description provided for @workspaceReadOnlyNote.
  ///
  /// In en, this message translates to:
  /// **'You can view this screen. Changing the workspace or removing files needs the Tenant Admin role.'**
  String get workspaceReadOnlyNote;

  /// No description provided for @workspaceLoadErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'The workspace details did not load'**
  String get workspaceLoadErrorTitle;

  /// No description provided for @workspaceLoadErrorBody.
  ///
  /// In en, this message translates to:
  /// **'The local workspace could not be read. Your saved work is still safe on this device.'**
  String get workspaceLoadErrorBody;

  /// No description provided for @workspaceRelocationTitle.
  ///
  /// In en, this message translates to:
  /// **'Workspace relocation'**
  String get workspaceRelocationTitle;

  /// No description provided for @workspaceRelocationBody.
  ///
  /// In en, this message translates to:
  /// **'The folder is copied, checked and switched with a pointer. The old copy stays until you remove it after a restart.'**
  String get workspaceRelocationBody;

  /// No description provided for @workspaceCurrentPath.
  ///
  /// In en, this message translates to:
  /// **'Current path'**
  String get workspaceCurrentPath;

  /// No description provided for @workspaceTargetLabel.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get workspaceTargetLabel;

  /// No description provided for @workspaceTargetHint.
  ///
  /// In en, this message translates to:
  /// **'Full path of a new or empty folder'**
  String get workspaceTargetHint;

  /// No description provided for @workspaceRelocateAction.
  ///
  /// In en, this message translates to:
  /// **'Move workspace'**
  String get workspaceRelocateAction;

  /// No description provided for @workspaceTargetRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a target folder.'**
  String get workspaceTargetRequired;

  /// No description provided for @workspaceRelocationSuccess.
  ///
  /// In en, this message translates to:
  /// **'The workspace moved. Restart the app to open the new folder.'**
  String get workspaceRelocationSuccess;

  /// No description provided for @workspacePendingCopy.
  ///
  /// In en, this message translates to:
  /// **'Old copy: {path}'**
  String workspacePendingCopy(String path);

  /// No description provided for @workspaceFinalizeOldCopy.
  ///
  /// In en, this message translates to:
  /// **'Remove old copy'**
  String get workspaceFinalizeOldCopy;

  /// No description provided for @workspaceRestartTitle.
  ///
  /// In en, this message translates to:
  /// **'Restart the app'**
  String get workspaceRestartTitle;

  /// No description provided for @workspaceRestartBody.
  ///
  /// In en, this message translates to:
  /// **'The workspace path changed. Restart the app to use the new folder.'**
  String get workspaceRestartBody;

  /// No description provided for @workspaceRestartAction.
  ///
  /// In en, this message translates to:
  /// **'Restart now'**
  String get workspaceRestartAction;

  /// No description provided for @workspaceActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Action failed: {code}'**
  String workspaceActionFailed(String code);

  /// No description provided for @workspaceStorageTitle.
  ///
  /// In en, this message translates to:
  /// **'Storage budget'**
  String get workspaceStorageTitle;

  /// No description provided for @workspaceStorageBody.
  ///
  /// In en, this message translates to:
  /// **'Old media is removed first. Unsynced or queued attachments and non-media folders are never removed.'**
  String get workspaceStorageBody;

  /// No description provided for @workspaceStorageSummary.
  ///
  /// In en, this message translates to:
  /// **'{used} used of {budget}'**
  String workspaceStorageSummary(String used, String budget);

  /// No description provided for @workspaceStorageProtected.
  ///
  /// In en, this message translates to:
  /// **'Protected: {protected} · Reclaimable: {reclaimable}'**
  String workspaceStorageProtected(String protected, String reclaimable);

  /// No description provided for @workspaceStorageShortfall.
  ///
  /// In en, this message translates to:
  /// **'Short by {amount}. Protected or recent files were not removed.'**
  String workspaceStorageShortfall(String amount);

  /// No description provided for @workspacePrefetchOrder.
  ///
  /// In en, this message translates to:
  /// **'Prefetch order'**
  String get workspacePrefetchOrder;

  /// No description provided for @workspaceEnforceStorageAction.
  ///
  /// In en, this message translates to:
  /// **'Remove cold media now'**
  String get workspaceEnforceStorageAction;

  /// No description provided for @workspacePriorityToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get workspacePriorityToday;

  /// No description provided for @workspacePriorityFees.
  ///
  /// In en, this message translates to:
  /// **'Fees'**
  String get workspacePriorityFees;

  /// No description provided for @workspacePriorityPeople.
  ///
  /// In en, this message translates to:
  /// **'People'**
  String get workspacePriorityPeople;

  /// No description provided for @workspacePriorityHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get workspacePriorityHistory;

  /// No description provided for @workspaceFirstSyncTitle.
  ///
  /// In en, this message translates to:
  /// **'First sync'**
  String get workspaceFirstSyncTitle;

  /// No description provided for @workspaceFirstSyncBody.
  ///
  /// In en, this message translates to:
  /// **'Today\'s classes, fees and people come first. History comes later.'**
  String get workspaceFirstSyncBody;

  /// No description provided for @workspaceFirstSyncEmpty.
  ///
  /// In en, this message translates to:
  /// **'No first sync is saved on this device yet.'**
  String get workspaceFirstSyncEmpty;

  /// No description provided for @workspaceFirstSyncComplete.
  ///
  /// In en, this message translates to:
  /// **'First sync complete'**
  String get workspaceFirstSyncComplete;

  /// No description provided for @workspaceFirstSyncInProgress.
  ///
  /// In en, this message translates to:
  /// **'First sync in progress'**
  String get workspaceFirstSyncInProgress;

  /// No description provided for @workspaceFirstSyncCursor.
  ///
  /// In en, this message translates to:
  /// **'Cursor {cursor} · Applied {applied} · Skipped {skipped}'**
  String workspaceFirstSyncCursor(
    String cursor,
    String applied,
    String skipped,
  );

  /// No description provided for @workspaceFirstSyncSize.
  ///
  /// In en, this message translates to:
  /// **'Size estimate: {size}'**
  String workspaceFirstSyncSize(String size);

  /// No description provided for @multiBranchDelegationTitle.
  ///
  /// In en, this message translates to:
  /// **'Branch Manager delegation'**
  String get multiBranchDelegationTitle;

  /// No description provided for @multiBranchDelegationHelp.
  ///
  /// In en, this message translates to:
  /// **'Choose which setting areas Branch Managers may change. Super Admin can lock a row.'**
  String get multiBranchDelegationHelp;

  /// No description provided for @multiBranchDelegationEmpty.
  ///
  /// In en, this message translates to:
  /// **'No setting areas are listed.'**
  String get multiBranchDelegationEmpty;

  /// No description provided for @multiBranchDelegationAdminOnly.
  ///
  /// In en, this message translates to:
  /// **'Admin-only'**
  String get multiBranchDelegationAdminOnly;

  /// No description provided for @multiBranchDelegationDelegable.
  ///
  /// In en, this message translates to:
  /// **'Delegable'**
  String get multiBranchDelegationDelegable;

  /// No description provided for @multiBranchDelegationLocked.
  ///
  /// In en, this message translates to:
  /// **'Locked by Super Admin'**
  String get multiBranchDelegationLocked;

  /// No description provided for @multiBranchDelegationLockedBy.
  ///
  /// In en, this message translates to:
  /// **'Locked by {actor}'**
  String multiBranchDelegationLockedBy(String actor);

  /// No description provided for @multiBranchDelegationMode.
  ///
  /// In en, this message translates to:
  /// **'Branch Managers: {mode}'**
  String multiBranchDelegationMode(String mode);

  /// No description provided for @multiBranchDelegationSaved.
  ///
  /// In en, this message translates to:
  /// **'Delegation matrix updated.'**
  String get multiBranchDelegationSaved;

  /// No description provided for @multiBranchAreaBranding.
  ///
  /// In en, this message translates to:
  /// **'Branding and identity'**
  String get multiBranchAreaBranding;

  /// No description provided for @multiBranchAreaStaff.
  ///
  /// In en, this message translates to:
  /// **'Staff and roles'**
  String get multiBranchAreaStaff;

  /// No description provided for @multiBranchAreaFees.
  ///
  /// In en, this message translates to:
  /// **'Fees and finance'**
  String get multiBranchAreaFees;

  /// No description provided for @multiBranchAreaAdmissions.
  ///
  /// In en, this message translates to:
  /// **'Admissions'**
  String get multiBranchAreaAdmissions;

  /// No description provided for @multiBranchAreaAcademics.
  ///
  /// In en, this message translates to:
  /// **'Academics and timetable'**
  String get multiBranchAreaAcademics;

  /// No description provided for @multiBranchAreaAttendance.
  ///
  /// In en, this message translates to:
  /// **'Attendance'**
  String get multiBranchAreaAttendance;

  /// No description provided for @multiBranchAreaCommunication.
  ///
  /// In en, this message translates to:
  /// **'Notices and communication'**
  String get multiBranchAreaCommunication;

  /// No description provided for @multiBranchAreaTransport.
  ///
  /// In en, this message translates to:
  /// **'Transport'**
  String get multiBranchAreaTransport;

  /// No description provided for @multiBranchAreaHostel.
  ///
  /// In en, this message translates to:
  /// **'Hostel'**
  String get multiBranchAreaHostel;

  /// No description provided for @multiBranchAreaPolicies.
  ///
  /// In en, this message translates to:
  /// **'Policies and consent'**
  String get multiBranchAreaPolicies;

  /// No description provided for @multiBranchLockRow.
  ///
  /// In en, this message translates to:
  /// **'Lock row'**
  String get multiBranchLockRow;

  /// No description provided for @multiBranchUnlockRow.
  ///
  /// In en, this message translates to:
  /// **'Unlock row'**
  String get multiBranchUnlockRow;

  /// No description provided for @multiBranchLockReason.
  ///
  /// In en, this message translates to:
  /// **'Reason for this change'**
  String get multiBranchLockReason;

  /// No description provided for @multiBranchLockReasonRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a reason.'**
  String get multiBranchLockReasonRequired;

  /// No description provided for @multiBranchRowLocked.
  ///
  /// In en, this message translates to:
  /// **'Row locked.'**
  String get multiBranchRowLocked;

  /// No description provided for @multiBranchRowUnlocked.
  ///
  /// In en, this message translates to:
  /// **'Row unlocked.'**
  String get multiBranchRowUnlocked;

  /// No description provided for @multiBranchDelegationUnlocked.
  ///
  /// In en, this message translates to:
  /// **'Open to change'**
  String get multiBranchDelegationUnlocked;

  /// No description provided for @multiBranchCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get multiBranchCancel;

  /// No description provided for @navOfflinePlatform.
  ///
  /// In en, this message translates to:
  /// **'Offline platform'**
  String get navOfflinePlatform;

  /// No description provided for @offlinePlatformTitle.
  ///
  /// In en, this message translates to:
  /// **'Offline platform'**
  String get offlinePlatformTitle;

  /// No description provided for @offlinePlatformSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Offline tier registry, Urdu search, register and CNIC OCR, and the device readiness self-test.'**
  String get offlinePlatformSubtitle;

  /// No description provided for @offlinePlatformReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read only: your role can view this page but cannot change it.'**
  String get offlinePlatformReadOnly;

  /// No description provided for @offlineRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get offlineRetry;

  /// No description provided for @offlineErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'The request could not be completed.'**
  String get offlineErrorGeneric;

  /// No description provided for @offlineErrorOffline.
  ///
  /// In en, this message translates to:
  /// **'This device is offline and no saved report is available. Reconnect and try again.'**
  String get offlineErrorOffline;

  /// No description provided for @offlineDenied.
  ///
  /// In en, this message translates to:
  /// **'This page needs offline platform read permission.'**
  String get offlineDenied;

  /// No description provided for @offlineTierRegistryTitle.
  ///
  /// In en, this message translates to:
  /// **'Offline tier registry'**
  String get offlineTierRegistryTitle;

  /// No description provided for @offlineTierCounts.
  ///
  /// In en, this message translates to:
  /// **'T1 offline: {t1} · T2 queued: {t2} · T3 online only: {t3}'**
  String offlineTierCounts(int t1, int t2, int t3);

  /// No description provided for @offlineTierSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search features (Urdu or English)'**
  String get offlineTierSearchHint;

  /// No description provided for @offlineTierEmpty.
  ///
  /// In en, this message translates to:
  /// **'No feature matches that search.'**
  String get offlineTierEmpty;

  /// No description provided for @offlineSearchTitle.
  ///
  /// In en, this message translates to:
  /// **'On-device Urdu search'**
  String get offlineSearchTitle;

  /// No description provided for @offlineSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Small spelling mistakes are allowed; search runs offline.'**
  String get offlineSearchHint;

  /// No description provided for @offlineOcrTitle.
  ///
  /// In en, this message translates to:
  /// **'Register and CNIC OCR'**
  String get offlineOcrTitle;

  /// No description provided for @offlineOcrHelp.
  ///
  /// In en, this message translates to:
  /// **'Read the document on this device or an Edge Node, check every field and confirm it.'**
  String get offlineOcrHelp;

  /// No description provided for @offlineOcrKindLabel.
  ///
  /// In en, this message translates to:
  /// **'Document kind'**
  String get offlineOcrKindLabel;

  /// No description provided for @offlineOcrKindRegister.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get offlineOcrKindRegister;

  /// No description provided for @offlineOcrKindCnic.
  ///
  /// In en, this message translates to:
  /// **'CNIC'**
  String get offlineOcrKindCnic;

  /// No description provided for @offlineOcrScan.
  ///
  /// In en, this message translates to:
  /// **'Read document'**
  String get offlineOcrScan;

  /// No description provided for @offlineOcrNoEngine.
  ///
  /// In en, this message translates to:
  /// **'The OCR engine is not connected on this device.'**
  String get offlineOcrNoEngine;

  /// No description provided for @offlineOcrNoFields.
  ///
  /// In en, this message translates to:
  /// **'No readable fields were found. Check the image and try again.'**
  String get offlineOcrNoFields;

  /// No description provided for @offlineOcrConfidence.
  ///
  /// In en, this message translates to:
  /// **'confidence {confidence}%'**
  String offlineOcrConfidence(int confidence);

  /// No description provided for @offlineOcrConfirmField.
  ///
  /// In en, this message translates to:
  /// **'I checked this field'**
  String get offlineOcrConfirmField;

  /// No description provided for @offlineOcrCorrectValue.
  ///
  /// In en, this message translates to:
  /// **'Correct value'**
  String get offlineOcrCorrectValue;

  /// No description provided for @offlineOcrNeedsReview.
  ///
  /// In en, this message translates to:
  /// **'Low confidence: check this field before confirming.'**
  String get offlineOcrNeedsReview;

  /// No description provided for @offlineOcrConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm fields'**
  String get offlineOcrConfirm;

  /// No description provided for @offlineOcrConfirmAll.
  ///
  /// In en, this message translates to:
  /// **'Confirm every field before saving.'**
  String get offlineOcrConfirmAll;

  /// No description provided for @offlineOcrSaved.
  ///
  /// In en, this message translates to:
  /// **'OCR fields confirmed and saved.'**
  String get offlineOcrSaved;

  /// No description provided for @offlineOcrQueued.
  ///
  /// In en, this message translates to:
  /// **'Saved locally and queued to sync.'**
  String get offlineOcrQueued;

  /// No description provided for @offlineFieldName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get offlineFieldName;

  /// No description provided for @offlineFieldGuardian.
  ///
  /// In en, this message translates to:
  /// **'Parent or guardian'**
  String get offlineFieldGuardian;

  /// No description provided for @offlineFieldAdmissionNo.
  ///
  /// In en, this message translates to:
  /// **'Admission number'**
  String get offlineFieldAdmissionNo;

  /// No description provided for @offlineFieldClass.
  ///
  /// In en, this message translates to:
  /// **'Class'**
  String get offlineFieldClass;

  /// No description provided for @offlineFieldCnic.
  ///
  /// In en, this message translates to:
  /// **'CNIC number'**
  String get offlineFieldCnic;

  /// No description provided for @offlineFieldDob.
  ///
  /// In en, this message translates to:
  /// **'Date of birth'**
  String get offlineFieldDob;

  /// No description provided for @offlineFieldAddress.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get offlineFieldAddress;

  /// No description provided for @offlineSelfTestTitle.
  ///
  /// In en, this message translates to:
  /// **'Offline capability self-test'**
  String get offlineSelfTestTitle;

  /// No description provided for @offlineSelfTestHelp.
  ///
  /// In en, this message translates to:
  /// **'Runs eight probes; a service is never healthy without an observed probe result.'**
  String get offlineSelfTestHelp;

  /// No description provided for @offlineSelfTestRun.
  ///
  /// In en, this message translates to:
  /// **'Run self-test'**
  String get offlineSelfTestRun;

  /// No description provided for @offlineSelfTestSubmit.
  ///
  /// In en, this message translates to:
  /// **'Save report'**
  String get offlineSelfTestSubmit;

  /// No description provided for @offlineSelfTestNoProbes.
  ///
  /// In en, this message translates to:
  /// **'The self-test probes are not connected on this device.'**
  String get offlineSelfTestNoProbes;

  /// No description provided for @offlineSelfTestEmpty.
  ///
  /// In en, this message translates to:
  /// **'No self-test has run yet.'**
  String get offlineSelfTestEmpty;

  /// No description provided for @offlineSelfTestHealthy.
  ///
  /// In en, this message translates to:
  /// **'All probes passed.'**
  String get offlineSelfTestHealthy;

  /// No description provided for @offlineSelfTestAttention.
  ///
  /// In en, this message translates to:
  /// **'Some probes need attention.'**
  String get offlineSelfTestAttention;

  /// No description provided for @offlineSelfTestBlocked.
  ///
  /// In en, this message translates to:
  /// **'A probe is blocked or did not run.'**
  String get offlineSelfTestBlocked;

  /// No description provided for @offlineSelfTestSaved.
  ///
  /// In en, this message translates to:
  /// **'Self-test report saved.'**
  String get offlineSelfTestSaved;

  /// No description provided for @offlineSelfTestQueued.
  ///
  /// In en, this message translates to:
  /// **'Report saved locally and queued to sync.'**
  String get offlineSelfTestQueued;

  /// No description provided for @offlineSelfTestCannotSubmit.
  ///
  /// In en, this message translates to:
  /// **'All eight probes must run before the report can be saved.'**
  String get offlineSelfTestCannotSubmit;

  /// No description provided for @offlineSelfTestLatest.
  ///
  /// In en, this message translates to:
  /// **'Last saved report'**
  String get offlineSelfTestLatest;

  /// No description provided for @offlineSelfTestRemediation.
  ///
  /// In en, this message translates to:
  /// **'Remediation'**
  String get offlineSelfTestRemediation;

  /// No description provided for @offlineSelfTestTiers.
  ///
  /// In en, this message translates to:
  /// **'Tiers kept: T1 {t1} · T2 {t2} · T3 {t3}'**
  String offlineSelfTestTiers(int t1, int t2, int t3);

  /// No description provided for @offlineProbeLocalDatabase.
  ///
  /// In en, this message translates to:
  /// **'Local database'**
  String get offlineProbeLocalDatabase;

  /// No description provided for @offlineProbeKeys.
  ///
  /// In en, this message translates to:
  /// **'Keys'**
  String get offlineProbeKeys;

  /// No description provided for @offlineProbeCacheAge.
  ///
  /// In en, this message translates to:
  /// **'Cache age'**
  String get offlineProbeCacheAge;

  /// No description provided for @offlineProbePrinterBridge.
  ///
  /// In en, this message translates to:
  /// **'Printer bridge'**
  String get offlineProbePrinterBridge;

  /// No description provided for @offlineProbeQueueCapacity.
  ///
  /// In en, this message translates to:
  /// **'Queue capacity'**
  String get offlineProbeQueueCapacity;

  /// No description provided for @offlineProbeModelPackSignature.
  ///
  /// In en, this message translates to:
  /// **'Model pack signature'**
  String get offlineProbeModelPackSignature;

  /// No description provided for @offlineProbeEdgeNode.
  ///
  /// In en, this message translates to:
  /// **'Edge node'**
  String get offlineProbeEdgeNode;

  /// No description provided for @offlineProbeLeaseFreshness.
  ///
  /// In en, this message translates to:
  /// **'Lease freshness'**
  String get offlineProbeLeaseFreshness;

  /// No description provided for @offlineProbePass.
  ///
  /// In en, this message translates to:
  /// **'Pass'**
  String get offlineProbePass;

  /// No description provided for @offlineProbeWarn.
  ///
  /// In en, this message translates to:
  /// **'Warning'**
  String get offlineProbeWarn;

  /// No description provided for @offlineProbeBlock.
  ///
  /// In en, this message translates to:
  /// **'Blocked'**
  String get offlineProbeBlock;

  /// No description provided for @offlineQueued.
  ///
  /// In en, this message translates to:
  /// **'{count} changes are queued.'**
  String offlineQueued(int count);

  /// No description provided for @offlineFlush.
  ///
  /// In en, this message translates to:
  /// **'Send queue'**
  String get offlineFlush;

  /// No description provided for @offlineSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved.'**
  String get offlineSaved;

  /// No description provided for @offlineActionFailed.
  ///
  /// In en, this message translates to:
  /// **'The action could not be completed.'**
  String get offlineActionFailed;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ur'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ur':
      return AppLocalizationsUr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
