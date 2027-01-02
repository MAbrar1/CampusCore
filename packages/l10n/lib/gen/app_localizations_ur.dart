// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Urdu (`ur`).
class AppLocalizationsUr extends AppLocalizations {
  AppLocalizationsUr([String locale = 'ur']) : super(locale);

  @override
  String get appTitle => 'کیمپس کور';

  @override
  String get identitySetupTitle => 'اپنے اسکول کی شناخت ترتیب دیں';

  @override
  String get identitySetupBody =>
      'اسکول کا نام، لوگو اور رنگ آپ کا ایڈمنسٹریٹر طے کرتا ہے۔ کچھ پہلے سے بھرا ہوا نہیں ہے۔';

  @override
  String get offlineStatus => 'آف لائن';

  @override
  String get syncPending => 'تبدیلیاں ہم وقت ہونے کی منتظر ہیں';

  @override
  String get syncedStatus => 'ہم وقت';

  @override
  String get reviewNeeded => 'جائزہ درکار';

  @override
  String get syncNow => 'ابھی ہم وقت کریں';

  @override
  String get navHome => 'ہوم';

  @override
  String get navFees => 'فیس';

  @override
  String get navAttendance => 'حاضری';

  @override
  String get navGate => 'گیٹ';

  @override
  String get navMessages => 'پیغامات';

  @override
  String get navStudents => 'طلبہ';

  @override
  String get navTeacher => 'استاد';

  @override
  String get navAcademics => 'تعلیمات';

  @override
  String get navTimetable => 'ٹائم ٹیبل';

  @override
  String get navExam => 'امتحانات';

  @override
  String get navQuran => 'قرآن';

  @override
  String get navStaff => 'عملہ';

  @override
  String get navWorkload => 'ورک لوڈ';

  @override
  String get navPayroll => 'پے رول';

  @override
  String get navTransport => 'ٹرانسپورٹ';

  @override
  String get navStores => 'اسٹورز';

  @override
  String get navLibrary => 'لائبریری';

  @override
  String get navSafety => 'حفاظت اور بہبود';

  @override
  String get navConsent => 'رضامیت اور گورننس';

  @override
  String get navPrincipal => 'پرنسپل ڈیش بورڈ';

  @override
  String get navPublic => 'عوامی ویب سائٹ';

  @override
  String get navLifecycle => 'لائف سائیکل';

  @override
  String get navMultiBranch => 'ملٹی برانچ';

  @override
  String get navAi => 'اے آئی اسسٹنٹ';

  @override
  String get navCopilot => 'کوپائلٹ';

  @override
  String get navPrivateFinance => 'ذاتی مالیات';

  @override
  String get navParent => 'والدین ایپ';

  @override
  String get navSettings => 'ترتیبات';

  @override
  String get actionSave => 'محفوظ کریں';

  @override
  String get actionCancel => 'منسوخ کریں';

  @override
  String get actionRetry => 'دوبارہ کوشش کریں';

  @override
  String get actionConfirm => 'تصدیق کریں';

  @override
  String get actionExport => 'برآمد کریں';

  @override
  String get emptyTitle => 'ابھی یہاں کچھ نہیں';

  @override
  String get errorTitle => 'کچھ غلط ہو گیا';

  @override
  String get deniedTitle => 'آپ کو رسائی حاصل نہیں';

  @override
  String deniedBody(String roles) {
    return 'اپنے ایڈمنسٹریٹر سے رسائی دینے والا کردار مانگیں: $roles۔';
  }

  @override
  String get feeDue => 'واجب الادا فیس';

  @override
  String get feeCollect => 'وصول کریں اور رسید چھاپیں';

  @override
  String get feeReversalHint => 'درستی الٹ اندراج سے ہوتی ہے، ترمیم سے نہیں۔';

  @override
  String get attendancePresent => 'حاضر';

  @override
  String get attendanceAbsent => 'غیر حاضر';

  @override
  String get attendanceLate => 'دیر سے';

  @override
  String get attendanceExcused => 'رخصت';

  @override
  String trialEndsIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days دن میں',
      one: '1 دن میں',
      zero: 'آج',
    );
    return 'آزمائش $_temp0 ختم ہوگی';
  }

  @override
  String get lockedNotice =>
      'یہ اسکول مقفل ہے۔ آپ اب بھی اپنا ڈیٹا برآمد کر سکتے ہیں۔';

  @override
  String get identitySetupNote =>
      'آپ کے اسکول کا نام ہر رسید پر چھپتا ہے۔ اسے اس ڈیوائس پر ایک بار مقرر کریں؛ پہلے ڈیوائس کو رجسٹر کریں۔';

  @override
  String get identitySetupCta => 'شناخت ترتیب دیں';

  @override
  String get consoleTitle => 'کیمپس کور پلیٹ فارم کنسول';

  @override
  String get consoleScaffoldBody =>
      'پلیٹ فارم کنسول کا فریم ورک۔ ٹیننٹ یا بلنگ کنٹرولز دکھانے سے پہلے پلیٹ فارم SSO، ایم ایف اے، ڈیوائس بائنڈنگ اور سرور کے نافذ کردہ دائرہ اختیار کو منسلک کریں۔';

  @override
  String get modulePending =>
      'یہ ماڈیول بعد کے مرحلے میں بنایا جائے گا۔ اس اسکرین پر کوئی فرضی ڈیٹا نہیں ہے۔';

  @override
  String get navigationMenu => 'نیویگیشن';

  @override
  String get navSync => 'ہم وقتی';

  @override
  String get syncCentreTitle => 'ہم وقتی مرکز';

  @override
  String get syncCentreSubtitle =>
      'کچھ ضائع نہیں ہوتا۔ ہر قطار میں لگی تبدیلی اور ہر تضاد آسان زبان میں۔';

  @override
  String get syncQueued => 'قطار میں تبدیلیاں';

  @override
  String syncOldest(String age) {
    return 'سب سے پرانی $age';
  }

  @override
  String get syncLastSync => 'آخری ہم وقتی';

  @override
  String get syncNever => 'ابھی نہیں';

  @override
  String get syncConflicts => 'تضادات';

  @override
  String get syncNeedsPerson => 'ایک شخص درکار ہے';

  @override
  String get syncDeviceLease => 'ڈیوائس لیز';

  @override
  String get syncLeaseValid => 'درست';

  @override
  String get syncLeaseExpiring => 'جلد تجدید';

  @override
  String get syncLeaseReadOnly => 'صرف پڑھنے کے لیے';

  @override
  String get syncLeaseExpired => 'ختم';

  @override
  String syncLeaseRenewsIn(String age) {
    return 'تجدید $age میں';
  }

  @override
  String get syncCloudReachable => 'کلاؤڈ دستیاب';

  @override
  String get syncOfflineTitle => 'انٹرنیٹ نہیں';

  @override
  String get syncOfflineBody =>
      'حاضری، فیس وصولی، گیٹ اسکین اور نمبرات اس ڈیوائس پر کام کرتے رہتے ہیں۔ یہ یہاں محفوظ ہوتے ہیں اور رابطہ آنے پر بھیجے جاتے ہیں۔';

  @override
  String get syncReadOnlyTitle => 'صرف پڑھنے کے لیے';

  @override
  String get syncReadOnlyBody =>
      'ڈیوائس لیز پرانی ہے۔ آپ پڑھ اور برآمد کر سکتے ہیں، مگر نئی خصوصی تبدیلیاں روک دی جاتی ہیں۔';

  @override
  String get syncReviewNeeded => 'جائزہ درکار';

  @override
  String get syncThisDevice => 'یہ ڈیوائس';

  @override
  String get syncCloud => 'کلاؤڈ';

  @override
  String get syncNewOperationNote =>
      'آپ کا انتخاب نئی تبدیلی کے طور پر محفوظ ہوتا ہے۔ پرانا ریکارڈ کبھی ترمیم نہیں ہوتا۔';

  @override
  String get syncKeepLocal => 'اس ڈیوائس کا ورژن رکھیں';

  @override
  String get syncKeepServer => 'کلاؤڈ کا ورژن رکھیں';

  @override
  String get syncOutboxTitle => 'آؤٹ باکس';

  @override
  String get syncEntryStateQueued => 'قطار میں';

  @override
  String get syncEntryStateSending => 'بھیجا جا رہا ہے';

  @override
  String get syncEntryStateRejected => 'مسترد';

  @override
  String get syncEntryStateConflict => 'تضاد';

  @override
  String get syncEmptyTitle => 'سب تبدیلیاں پہنچ گئیں';

  @override
  String get syncEmptyBody =>
      'ہم وقتی کے لیے کچھ انتظار میں نہیں اور جائزے کے لیے کوئی تضاد نہیں۔';

  @override
  String get syncErrorBody =>
      'ہم وقتی مرکز پڑھا نہیں جا سکا۔ آپ کی محفوظ تبدیلیاں اس ڈیوائس پر محفوظ ہیں۔';

  @override
  String get syncResolved => 'نئی تبدیلی کے طور پر محفوظ ہو گیا۔';

  @override
  String get syncResolveFailed => 'انتخاب محفوظ نہیں ہو سکا۔ دوبارہ کوشش کریں۔';

  @override
  String get syncDeniedBody =>
      'اپنے ایڈمنسٹریٹر سے ہم وقتی جائزے کا کردار مانگیں۔';

  @override
  String get syncJustNow => 'ابھی';

  @override
  String syncMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count منٹ پہلے',
      one: '1 منٹ پہلے',
    );
    return '$_temp0';
  }

  @override
  String syncHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count گھنٹے پہلے',
      one: '1 گھنٹہ پہلے',
    );
    return '$_temp0';
  }

  @override
  String syncDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count دن پہلے',
      one: '1 دن پہلے',
    );
    return '$_temp0';
  }

  @override
  String syncAttemptCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کوششیں',
      one: '1 کوشش',
    );
    return '$_temp0';
  }

  @override
  String get navLateEntries => 'دیر سے درج';

  @override
  String get lateEntriesTitle => 'دیر سے درج ریکارڈ';

  @override
  String get lateEntriesSubtitle =>
      'بجلی بند ہونے کے بعد درج ریکارڈ۔ اصل وقت اور درج کرنے کا وقت دونوں دکھائے جاتے ہیں۔';

  @override
  String get lateEntriesEmptyTitle => 'کوئی دیر سے درج ریکارڈ نہیں';

  @override
  String get lateEntriesEmptyBody =>
      'جب عملہ بجلی بند ہونے کے بعد ریکارڈ درج کرتا ہے، وہ یہاں ثبوت کے ساتھ نظر آتا ہے۔';

  @override
  String get lateEntriesErrorTitle => 'دیر سے درج ریکارڈ نہیں کھلا';

  @override
  String get lateEntriesErrorBody =>
      'مقامی آؤٹ باکس نہیں پڑھا جا سکا۔ آپ کا محفوظ کام اس ڈیوائس پر محفوظ ہے۔';

  @override
  String get lateEntriesRetry => 'دوبارہ کوشش کریں';

  @override
  String get lateEntriesOriginalTime => 'اصل وقت';

  @override
  String get lateEntriesEnteredTime => 'درج کرنے کا وقت';

  @override
  String get lateEntriesEnteredBy => 'درج کرنے والا';

  @override
  String get printAuditTitle => 'پرنٹ آڈٹ';

  @override
  String get printAuditSubtitle =>
      'اس ڈیوائس پر خرچ ہوئے نمبر اور قطار میں لگے صفحات۔ فہرست صرف پڑھتی ہے، رسید نہیں بدلتی۔';

  @override
  String get printAuditEmptyTitle => 'ابھی کوئی پرنٹ ریکارڈ نہیں';

  @override
  String get printAuditEmptyBody =>
      'جب یہ ڈیوائس رسید نمبر جاری کرے یا صفحہ پرنٹ کرے، ریکارڈ یہاں دکھے گا۔';

  @override
  String get printAuditErrorTitle => 'پرنٹ آڈٹ لوڈ نہیں ہوا';

  @override
  String get printAuditErrorBody =>
      'مقامی پرنٹ ریکارڈ پڑھے نہیں جا سکے۔ آپ کی محفوظ رسیدیں اس ڈیوائس پر محفوظ ہیں۔';

  @override
  String get printAuditRetry => 'دوبارہ کوشش کریں';

  @override
  String get printAuditNumberIssued => 'نمبر جاری';

  @override
  String get printAuditQueued => 'قطار میں';

  @override
  String get printAuditPrinted => 'چھپ گیا';

  @override
  String get printAuditFailed => 'ناکام';

  @override
  String get printAuditNumber => 'نمبر';

  @override
  String get printAuditOpen => 'پرنٹ آڈٹ';

  @override
  String printAuditAttempts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کوششیں',
      one: '1 کوشش',
    );
    return '$_temp0';
  }

  @override
  String get actionClose => 'بند کریں';

  @override
  String get reversalsTitle => 'الٹ اندراجات';

  @override
  String get reversalsSubtitle =>
      'ہر الٹ اندراج الگ ریکارڈ ہے۔ اصل رسید کبھی نہیں بدلتی اور اس کے ساتھ کھلی رہتی ہے۔';

  @override
  String get reversalsEmptyTitle => 'ابھی کوئی الٹ اندراج نہیں';

  @override
  String get reversalsEmptyBody =>
      'جب کوئی رسید الٹی جائے، تو اندراج یہاں اصل رسید کے لنک کے ساتھ دکھے گا۔';

  @override
  String get reversalsErrorTitle => 'الٹ اندراجات لوڈ نہیں ہوئے';

  @override
  String get reversalsErrorBody =>
      'مقامی لیجر پڑھا نہیں جا سکا۔ آپ کی محفوظ رسیدیں اب بھی محفوظ ہیں۔';

  @override
  String reversalsApprovedBy(String name) {
    return 'منظور کنندہ $name';
  }

  @override
  String reversalsOriginalReceipt(String reference) {
    return 'اصل رسید $reference';
  }

  @override
  String reversalsOriginalTitle(String reference) {
    return 'رسید $reference';
  }

  @override
  String get reversalsOriginalMissing =>
      'اصل رسید اس ڈیوائس پر نہیں، مگر الٹ اندراج ریکارڈ پر ہے۔ چھپی ہوئی کاپی کے لیے اکاؤنٹنٹ سے پوچھیں۔';

  @override
  String reversalsAdvanceKept(String amount) {
    return 'پیشگی محفوظ: $amount';
  }

  @override
  String reversalsUnchanged(String time) {
    return '$time کو محفوظ ہوا۔ یہ رسید نہیں بدلی؛ الٹ اندراج ایک نیا اندراج ہے۔';
  }

  @override
  String get navCash => 'نقد بندش';

  @override
  String get cashTitle => 'نقد دن بند کریں';

  @override
  String get cashSubtitle =>
      'اپنا کاؤنٹر کھولیں، لیجر کی نقد رقم دیکھیں، پھر دن بند کریں۔';

  @override
  String get cashOpenHeading => 'کاؤنٹر کھولیں';

  @override
  String get cashCounter => 'کاؤنٹر کوڈ';

  @override
  String get cashCounterRequired => 'کاؤنٹر کوڈ لکھیں۔';

  @override
  String get cashOpeningFloat => 'ابتدائی نقد';

  @override
  String get cashOpenDay => 'دن کھولیں';

  @override
  String get cashOpening => 'کھل رہا ہے…';

  @override
  String get cashLedgerCash => 'لیجر کی نقد رقم';

  @override
  String get cashUnlinked => 'بغیر دن کی نقد';

  @override
  String get cashUnlinkedHelp =>
      'اس تاریخ کی نقد جو کسی نقد دن کی نہیں۔ بندش سے پہلے اسے حل کریں۔';

  @override
  String get cashExpenses => 'دراز سے ادا شدہ اخراجات';

  @override
  String get cashCloseDay => 'دن بند کریں';

  @override
  String get cashClosing => 'بند ہو رہا ہے…';

  @override
  String get cashSlip => 'پرچی';

  @override
  String get cashTotalHandover => 'حوالے کی رقم';

  @override
  String get cashCodeTitle => 'تصدیقی کوڈ';

  @override
  String get cashCodeOnce =>
      'یہ کوڈ صرف ایک بار دکھتا ہے۔ حوالے سے پہلے اسے پرچی پر لکھیں۔';

  @override
  String get cashQueuedTitle => 'بھیجنے کے منتظر';

  @override
  String get cashQueuedEmpty => 'کوئی چیز منتظر نہیں۔';

  @override
  String get cashQueuedSaved =>
      'سرور نے جواب نہیں دیا۔ بندش اپنی کلید کے ساتھ محفوظ ہے اور بعد میں بھیجی جائے گی۔';

  @override
  String get cashQueuedSend => 'منتظر اشیاء بھیجیں';

  @override
  String cashQueuedAttempts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کوششیں',
      one: '1 کوشش',
      zero: 'ابھی نہیں بھیجی',
    );
    return '$_temp0';
  }

  @override
  String get cashQueuedSent => 'منتظر اشیاء بھیج دی گئیں۔';

  @override
  String cashQueuedRemain(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count چیزیں ابھی منتظر ہیں۔',
      one: '1 چیز ابھی منتظر ہے۔',
    );
    return '$_temp0';
  }

  @override
  String get cashNotCollector =>
      'صرف وہی کیشیئر دن بند کر سکتا ہے جس نے کھولا تھا۔';

  @override
  String get cashDayClosed => 'یہ نقد دن پہلے ہی بند ہے۔';

  @override
  String get cashNotConfigured => 'اس ڈیوائس پر نقد راستے ترتیب نہیں دیے گئے۔';

  @override
  String get cashErrorScope => 'درخواست میں برانچ یا کیشیئر موجود نہیں۔';

  @override
  String get cashErrorAmount => 'رقم روپے میں لکھیں، مثلاً 5000 یا 5000.50۔';

  @override
  String get cashErrorLoad => 'نقد ریکارڈ لوڈ نہیں ہوئے۔';

  @override
  String get cashRetry => 'دوبارہ کوشش کریں';

  @override
  String get cashInboxOpen => 'حوالہ ان باکس';

  @override
  String get cashInboxTitle => 'حوالہ ان باکس';

  @override
  String get cashInboxSubtitle =>
      'دوسرا شخص ہر پرچی گنے، فرق کی وجہ لکھے اور نتیجہ محفوظ کرے۔';

  @override
  String get cashInboxEmptyTitle => 'کوئی پرچی منتظر نہیں';

  @override
  String get cashInboxEmptyBody =>
      'جب کوئی کاؤنٹر دن بند کرے گا، پرچی گنتی کے لیے یہاں دکھے گی۔';

  @override
  String get cashInboxExpected => 'متوقع';

  @override
  String get cashInboxCounted => 'گنی گئی نقد';

  @override
  String get cashInboxReason => 'فرق کی وجہ';

  @override
  String get cashInboxOutcomeDispute => 'اس گنتی پر اعتراض';

  @override
  String get cashInboxClosedBy => 'بند کرنے والا';

  @override
  String get cashInboxSubmit => 'گنتی محفوظ کریں';

  @override
  String get cashInboxCancel => 'منسوخ کریں';

  @override
  String get cashInboxReceived => 'گنتی محفوظ ہو گئی';

  @override
  String get cashInboxApprover => 'منظوری دینے والا';

  @override
  String get cashInboxVariance => 'فرق';

  @override
  String get cashReceiverIsCloser =>
      'جس نے دن بند کیا وہی اسے وصول نہیں کر سکتا۔';

  @override
  String get cashReasonRequired => 'فرق کی مختصر وجہ لکھیں۔';

  @override
  String get cashAlreadyReceived => 'یہ پرچی پہلے ہی وصول ہو چکی ہے۔';

  @override
  String get cashReceiptRejected =>
      'گنتی نے نقد قاعدہ توڑا۔ رقوم دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String get cashInboxCodeHelp =>
      'پرچی پر چھپا کوڈ ثابت کرتا ہے کہ کاغذ آپ کے پاس ہے۔';

  @override
  String get cashReopen => 'دن دوبارہ کھولیں';

  @override
  String get cashReopenTitle => 'یہ نقد دن دوبارہ کھولیں؟';

  @override
  String get cashReopenBody =>
      'دن دوبارہ کھل جائے گا اور پرانی پرچی منسوخ سمجھی جائے گی۔ وجہ آڈٹ ریکارڈ میں جائے گی۔';

  @override
  String get cashReopenReason => 'دوبارہ کھولنے کی وجہ';

  @override
  String get cashReopenConfirm => 'دوبارہ کھولیں';

  @override
  String get cashReopenDone => 'دن دوبارہ کھل گیا۔ درستی کر کے پھر بند کریں۔';

  @override
  String get cashReopenNotAllowed => 'صرف بند یا متنازع دن دوبارہ کھل سکتا ہے۔';

  @override
  String get cashVerifyTitle => 'چھپی پرچی جانچیں';

  @override
  String get cashVerifySlipNo => 'پرچی نمبر';

  @override
  String get cashVerifyCode => 'تصدیقی کوڈ';

  @override
  String get cashVerifyAction => 'کوڈ جانچیں';

  @override
  String get cashVerifyValid => 'کوڈ اس پرچی سے میل کھاتا ہے۔';

  @override
  String get cashVerifyInvalid => 'کوڈ اس پرچی سے میل نہیں کھاتا۔';

  @override
  String get cashVerifyCodeRequired => 'پرچی نمبر اور چھپا ہوا کوڈ لکھیں۔';

  @override
  String get cashExpenseTitle => 'دراز کے اخراجات';

  @override
  String get cashExpenseNoCategory =>
      'اس برانچ میں خرچ کی کوئی قسم نہیں۔ دفتر سے کہیں کہ شامل کرے۔';

  @override
  String get cashExpenseCategory => 'قسم';

  @override
  String cashExpenseCap(String amount) {
    return 'حد $amount';
  }

  @override
  String get cashExpenseAmount => 'رقم';

  @override
  String get cashExpenseNote => 'نوٹ (اختیاری)';

  @override
  String get cashExpenseAdd => 'خرچ شامل کریں';

  @override
  String get cashExpenseAdded => 'خرچ شامل ہو گیا۔';

  @override
  String get cashExpenseRecorded => 'درج ہو گیا، منظوری ضروری نہیں۔';

  @override
  String get cashExpenseAwaiting =>
      'منظوری کا منتظر۔ یہ ابھی حوالگی سے کم نہیں ہوتا۔';

  @override
  String get cashExpenseApproved => 'منظور ہو گیا۔';

  @override
  String get cashExpenseRejected => 'رد ہو گیا۔ یہ حوالگی سے کم نہیں ہوتا۔';

  @override
  String get cashExpenseApprove => 'منظور کریں';

  @override
  String get cashExpenseReject => 'رد کریں';

  @override
  String get cashExpenseDecisionReason => 'فیصلے کی وجہ';

  @override
  String get cashExpenseDecisionReasonRequired =>
      'رد کرنے کے لیے مختصر وجہ لکھیں۔';

  @override
  String get cashExpensePendingClose =>
      'ایک خرچ ابھی منظوری کا منتظر ہے۔ بند کرنے سے پہلے اسے منظور یا رد کریں۔';

  @override
  String get cashExpenseCategoryInvalid =>
      'یہ خرچ کی قسم اس برانچ میں فعال نہیں۔';

  @override
  String get cashExpensePhotoRequired => 'اس خرچ کی قسم کے لیے تصویر ضروری ہے۔';

  @override
  String get cashExpenseSelfDecision =>
      'جس نے خرچ درج کیا وہی اسے منظور یا رد نہیں کر سکتا۔';

  @override
  String get cashExpenseAlreadyDecided => 'اس خرچ پر پہلے ہی دوسرا فیصلہ ہے۔';

  @override
  String get cashExpenseLoadFailed => 'خرچ کی اقسام لوڈ نہیں ہوئیں۔';

  @override
  String get cashExpensePhotoTake => 'تصویر لیں';

  @override
  String get cashExpensePhotoRetake => 'دوسری تصویر لیں';

  @override
  String get cashExpensePhotoReady => 'تصویر بھیجنے کے لیے تیار ہے۔';

  @override
  String get cashExpensePhotoNeeded =>
      'اس قسم کے لیے تصویر ضروری ہے۔ خرچ شامل کرنے سے پہلے تصویر لیں۔';

  @override
  String get cashExpensePhotoAttached => 'تصویر تیار ہے۔';

  @override
  String get cashExpensePhotoInvalid =>
      'تصویر قبول نہیں ہوئی۔ 5 MB سے کم JPEG، PNG یا WebP تصویر استعمال کریں۔';

  @override
  String get cashReopenApprover => 'منظور کرنے والا';

  @override
  String get cashReopenApproverHelp =>
      'اس برانچ کے فعال عملے سے منتخب کریں۔ ایک ہی شخص دوبارہ کھول کر منظور نہیں کر سکتا۔';

  @override
  String get cashReopenApproverRequired => 'دوسرا شخص منتخب کریں۔';

  @override
  String get cashReopenNoApprover =>
      'منظوری کے لیے کوئی فعال عملہ دستیاب نہیں۔ دفتر سے کہیں کہ شامل کرے۔';

  @override
  String get cashReopenDualRequired =>
      'اس دوبارہ کھولنے کی منظوری دوسرا، مختلف شخص دے۔';

  @override
  String get cashApprovalsOpen => 'منظوریاں';

  @override
  String get cashApprovalsTitle => 'خرچ کی منظوریاں';

  @override
  String get cashApprovalsSubtitle =>
      'اس برانچ کے وہ دراز اخراجات جو حد سے زیادہ ہیں اور دوسرے شخص کی منظوری کے منتظر ہیں۔';

  @override
  String get cashApprovalsEmptyTitle => 'کوئی خرچ منتظر نہیں';

  @override
  String get cashApprovalsEmptyBody =>
      'حد سے زیادہ خرچ یہاں دوسرے شخص کی منظوری یا رد کے لیے دکھے گا۔';

  @override
  String get cashApprovalsEnteredBy => 'درج کرنے والا';

  @override
  String get cashHistoryOpen => 'نقد تاریخ';

  @override
  String get cashHistoryTitle => 'نقد دن کی تاریخ';

  @override
  String get cashHistorySubtitle =>
      'بند اور متنازع دن، ان کے فرق اور رسید منظور کرنے والے کے ساتھ۔ یہ فہرست کسی دن کو نہیں بدلتی۔';

  @override
  String get cashHistoryEmptyTitle => 'ابھی کوئی دن بند نہیں';

  @override
  String get cashHistoryEmptyBody =>
      'جب دن بند ہوگا، یہاں اس کی گنتی اور منظور کرنے والا دکھے گا۔';

  @override
  String get cashHistoryTotal => 'حوالے کیا';

  @override
  String get cashHistoryCounted => 'گنا';

  @override
  String get cashHistoryVariance => 'فرق';

  @override
  String get cashHistoryApprover => 'منظوری دینے والا';

  @override
  String get cashHistoryNoReceipt => 'ابھی گنا نہیں گیا';

  @override
  String get cashToHandOver => 'حوالے کرنے کے لیے';

  @override
  String get cashExpenseQueuedBeforeClose =>
      'پہلے منتظر اخراجات بھیجے جائیں گے، پھر دن بند ہوگا۔ بندش بھیجنے کی فہرست میں محفوظ ہے۔';

  @override
  String get cashHistoryAccepted => 'قبول';

  @override
  String get cashHistoryWithVariance => 'فرق کے ساتھ قبول';

  @override
  String get cashHistoryDisputed => 'متنازع';

  @override
  String get cashPhotoView => 'تصویر دیکھیں';

  @override
  String get cashPhotoTitle => 'خرچ کی تصویر';

  @override
  String get cashPhotoLoadFailed => 'تصویر لوڈ نہیں ہوئی۔';

  @override
  String get cashPhotoClose => 'بند کریں';

  @override
  String get cashHistoryExpenses => 'اخراجات';

  @override
  String get cashHistoryHideExpenses => 'اخراجات چھپائیں';

  @override
  String get cashHistoryNoExpenses => 'اس دن کوئی خرچ نہیں۔';

  @override
  String get cashHistoryExpensesFailed => 'اخراجات لوڈ نہیں ہوئے۔';

  @override
  String get cashExpenseQueued =>
      'سرور نے جواب نہیں دیا۔ خرچ اور اس کی تصویر اسی ڈیوائس پر محفوظ ہیں اور بعد میں بھیجے جائیں گے۔';

  @override
  String get cashExpenseQueueTitle => 'بھیجنے کے منتظر اخراجات';

  @override
  String get cashExpenseQueueFull =>
      'آف لائن اخراجات کی فہرست بھر گئی ہے۔ پہلے منتظر اخراجات بھیجیں۔';

  @override
  String get cashExpensePhotoTooLarge =>
      'یہ تصویر اس ڈیوائس پر رکھنے کے لیے بہت بڑی ہے۔ کنکشن آنے پر خرچ شامل کریں۔';

  @override
  String get cashIncomplete => 'نامکمل';

  @override
  String get cashExpensesNotLoaded =>
      'اخراجات لوڈ نہیں ہوئے۔ حوالے کرنے کی رقم نامکمل ہے۔';

  @override
  String get navAdmissions => 'داخلے';

  @override
  String get admissionsTitle => 'داخلے';

  @override
  String get admissionsSubtitle =>
      'انکوائریاں، مراحل، میرٹ، فیس کا تخمینہ اور داخلہ پیک۔';

  @override
  String get admissionsTabInbox => 'ان باکس';

  @override
  String get admissionsTabPipeline => 'پائپ لائن';

  @override
  String get admissionsTabMerit => 'میرٹ';

  @override
  String get admissionsNewEnquiry => 'نئی انکوائری';

  @override
  String get admissionsSearchHint => 'بچے، حوالہ یا فون سے تلاش کریں';

  @override
  String get admissionsEmptyTitle => 'ابھی کوئی انکوائری نہیں';

  @override
  String get admissionsEmptyBody => 'ڈیسک پر درج انکوائریاں یہاں نظر آتی ہیں۔';

  @override
  String get admissionsErrorTitle => 'داخلے لوڈ نہیں ہوئے';

  @override
  String get admissionsRetry => 'دوبارہ کوشش کریں';

  @override
  String get admissionsOfflinePending => 'بھیجنے کے منتظر';

  @override
  String get admissionsSendWaiting => 'منتظر بھیجیں';

  @override
  String get admissionsSaved => 'انکوائری محفوظ ہو گئی';

  @override
  String get admissionsSavedOffline =>
      'اسی ڈیوائس پر محفوظ ہے۔ کنکشن آنے پر بھیج دی جائے گی۔';

  @override
  String get admissionsOfflineReadOnly =>
      'آخری لوڈ فہرست دکھائی جا رہی ہے۔ تبدیلی کے لیے کنکشن درکار ہے۔';

  @override
  String get admissionsNoWrite => 'صرف پڑھنے کی اجازت';

  @override
  String get admissionsDetail => 'انکوائری';

  @override
  String get admissionsHistory => 'مراحل کی تاریخ';

  @override
  String get admissionsChangeStage => 'مرحلہ بدلیں';

  @override
  String get admissionsReasonLabel => 'وجہ';

  @override
  String get admissionsReasonRequired => 'مرحلہ بدلنے سے پہلے وجہ لکھیں۔';

  @override
  String get admissionsAdvance => 'منتقل کریں';

  @override
  String get admissionsQuoteTitle => 'فیس کا تخمینہ';

  @override
  String get admissionsQuoteClass => 'کلاس';

  @override
  String get admissionsQuoteSibling => 'بہن بھائی رعایت (10%)';

  @override
  String get admissionsQuoteScholarship => 'اسکالرشپ %';

  @override
  String get admissionsQuoteGet => 'تخمینہ لیں';

  @override
  String get admissionsQuoteMonthly => 'ماہانہ';

  @override
  String get admissionsQuoteOneTime => 'یکمشت';

  @override
  String get admissionsQuoteDiscount => 'رعایت';

  @override
  String get admissionsQuoteWhatsApp => 'واٹس ایپ پیغام';

  @override
  String get admissionsQuoteCopy => 'پیغام کاپی کریں';

  @override
  String get admissionsQuoteCopied => 'واٹس ایپ پیغام کاپی ہو گیا';

  @override
  String get admissionsQuoteOfflineCached =>
      'آف لائن۔ اس کلاس کا آخری تخمینہ دکھایا جا رہا ہے۔';

  @override
  String get admissionsPackTitle => 'داخلہ پیک';

  @override
  String get admissionsPackOpen => 'داخلہ پیک دیکھیں';

  @override
  String get admissionsPackPrice => 'فارم کی قیمت';

  @override
  String get admissionsBooks => 'کتابیں';

  @override
  String get admissionsUniforms => 'یونیفارم';

  @override
  String get admissionsChecklist => 'دستاویزات کی فہرست';

  @override
  String get admissionsDeclaration => 'اقرار نامہ';

  @override
  String get admissionsPhoto => 'طالب علم کی تصویر';

  @override
  String get admissionsPackOrder => 'آرڈر';

  @override
  String get admissionsFamilyMatches => 'ملتے جلتے خاندان';

  @override
  String get admissionsFamilyNone =>
      'اس فون یا شناختی کارڈ سے کوئی خاندان نہیں ملا۔';

  @override
  String get admissionsLinkFamily => 'یہ خاندان منسلک کریں';

  @override
  String get admissionsLinkedFamily => 'خاندان سے منسلک';

  @override
  String get admissionsStartNewFamily => 'نیا خاندان بنائیں';

  @override
  String get admissionsChildName => 'بچے کا نام';

  @override
  String get admissionsChildNameUrdu => 'بچے کا نام (اردو)';

  @override
  String get admissionsGuardianName => 'سرپرست کا نام';

  @override
  String get admissionsPhone => 'سرپرست کا فون (+92...)';

  @override
  String get admissionsCnic => 'سرپرست کا شناختی کارڈ (اختیاری)';

  @override
  String get admissionsClass => 'کلاس';

  @override
  String get admissionsAcademicYear => 'تعلیمی سال';

  @override
  String get admissionsNotes => 'نوٹ (اختیاری)';

  @override
  String get admissionsSource => 'ذریعہ';

  @override
  String get admissionsNext => 'اگلا';

  @override
  String get admissionsBack => 'واپس';

  @override
  String get admissionsSubmit => 'انکوائری محفوظ کریں';

  @override
  String get admissionsStepChild => 'بچہ';

  @override
  String get admissionsStepGuardian => 'سرپرست';

  @override
  String get admissionsStepReview => 'جائزہ';

  @override
  String get admissionsChildRequired => 'بچے کا نام اور کلاس لکھیں۔';

  @override
  String get admissionsGuardianRequired => 'سرپرست کا نام اور فون لکھیں۔';

  @override
  String get admissionsDuplicatePhone =>
      'یہ فون پہلے سے ایک انکوائری میں استعمال ہو رہا ہے';

  @override
  String get admissionsDuplicatePhoneHelp =>
      'موجودہ انکوائری کھولیں یا بہن بھائی شامل کرنے کے لیے اس کا خاندان منسلک کریں۔';

  @override
  String get admissionsScoresTitle => 'نمبر';

  @override
  String get admissionsAddScore => 'نمبر شامل کریں';

  @override
  String get admissionsScoreKind => 'قسم';

  @override
  String get admissionsScoreValue => 'نمبر (100 میں سے)';

  @override
  String get admissionsScoreTest => 'ٹیسٹ';

  @override
  String get admissionsScoreInterview => 'انٹرویو';

  @override
  String get admissionsStageEnquiry => 'انکوائری';

  @override
  String get admissionsStageTest => 'ٹیسٹ';

  @override
  String get admissionsStageResult => 'نتیجہ';

  @override
  String get admissionsStageAdmission => 'داخلہ';

  @override
  String get admissionsStageFeePaid => 'فیس ادا';

  @override
  String get admissionsStageLost => 'ضائع';

  @override
  String get admissionsStageCount => 'اس مرحلے میں';

  @override
  String get admissionsMeritEmpty => 'ابھی کوئی نمبر درج نہیں';

  @override
  String get admissionsFamilyShare => 'خاندان اور سرپرست مشترک';

  @override
  String get admissionsReminders => 'یاد دہانیاں';

  @override
  String get admissionsReminderOverdue => 'تاخیر';

  @override
  String get admissionsFollowUp => 'فالو اپ';

  @override
  String get admissionsFollowUpColumn => 'فالو اپ';

  @override
  String get admissionsSetFollowUp => 'فالو اپ مقرر کریں';

  @override
  String get admissionsFollowUpNote => 'فالو اپ نوٹ';

  @override
  String get admissionsFollowUpToday => 'آج';

  @override
  String get admissionsFollowUpTomorrow => 'کل';

  @override
  String get admissionsFollowUpClear => 'فالو اپ ہٹائیں';

  @override
  String get admissionsCall => 'کال کریں';

  @override
  String get admissionsWhatsApp => 'واٹس ایپ';

  @override
  String get admissionsWhatsAppMessage =>
      'السلام علیکم، داخلے کی انکوائری کے بارے میں';

  @override
  String get admissionsConvert => 'داخلے میں تبدیل کریں';

  @override
  String get admissionsConverted => 'داخلے میں تبدیل ہو گیا';

  @override
  String get admissionsDragHint => 'کارڈ کو اگلے مرحلے پر کھینچیں';

  @override
  String get admissionsPrintPdf => 'پی ڈی ایف پرنٹ / محفوظ کریں';

  @override
  String get admissionsPdfDone => 'پی ڈی ایف پرنٹر کو بھیج دی گئی';

  @override
  String get admissionsPdfFailed => 'پی ڈی ایف ناکام';

  @override
  String get admissionsPackQr => 'واپسی ٹریکنگ کیو آر';

  @override
  String get admissionsQuoteUrduPdf => 'اردو پی ڈی ایف';

  @override
  String get admissionsQuotePrintPdf => 'اردو پی ڈی ایف پرنٹ کریں';

  @override
  String get admissionsQuoteShareWhatsApp => 'واٹس ایپ پر بھیجیں';

  @override
  String get admissionsSlaOverdue => 'وقت گزر گیا';

  @override
  String get admissionsNoReminders => 'کوئی فالو اپ باقی نہیں';

  @override
  String get admissionsPrintPack => 'داخلہ پیک پرنٹ کریں';

  @override
  String get admissionsPreviousSchool => 'پچھلا اسکول';

  @override
  String get lifecycleTitle => 'لائف سائیکل، گریجویشن اور ایلومنی';

  @override
  String get lifecycleCached =>
      'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ براہ راست نہیں؛ تبدیلیاں اسی ڈیوائس پر قطار میں ہیں۔';

  @override
  String lifecycleCachedFrom(String at) {
    return 'محفوظ اسنیپ شاٹ $at سے دکھایا جا رہا ہے۔ یہ براہ راست نہیں؛ تبدیلیاں اسی ڈیوائس پر قطار میں ہیں۔';
  }

  @override
  String get lifecycleReadOnly =>
      'صرف پڑھنے کی اجازت: آپ کا کردار ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔';

  @override
  String get lifecycleConflict =>
      'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String lifecycleQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تبدیلیاں بھیجنے کے انتظار میں ہیں۔',
      one: '1 تبدیلی بھیجنے کے انتظار میں ہے۔',
    );
    return '$_temp0';
  }

  @override
  String get lifecycleNoticeQueued =>
      'اس ڈیوائس پر محفوظ ہو گیا۔ کنکشن آنے پر ترتیب سے بھیجا جائے گا۔';

  @override
  String get lifecycleNoticeOffline =>
      'کنکشن نہیں۔ تبدیلی آؤٹ باکس میں محفوظ ہے اور بعد میں بھیجی جائے گی۔';

  @override
  String get lifecycleNoticeStillOffline =>
      'ابھی بھی کنکشن نہیں۔ قطار میں تبدیلیاں اس ڈیوائس پر محفوظ ہیں۔';

  @override
  String get lifecycleNoticeQueuedSent => 'قطار میں تبدیلیاں بھیج دی گئیں۔';

  @override
  String get lifecycleRetry => 'دوبارہ کوشش';

  @override
  String get lifecycleFlush => 'قطار میں تبدیلیاں بھیجیں';

  @override
  String get lifecycleEmpty =>
      'ابھی کوئی لائف سائیکل ریکارڈ نہیں۔ شروع کرنے کے لیے ایک شخص درج کریں۔';

  @override
  String get lifecycleWindows => 'ونڈوز';

  @override
  String lifecycleWindowsSummary(int grace, int undo) {
    return 'گریس ونڈو: $grace دن۔ انڈو ونڈو: $undo دن۔';
  }

  @override
  String get lifecycleGraceDays => 'گریس دن';

  @override
  String get lifecycleUndoDays => 'انڈو دن';

  @override
  String get lifecycleSaveWindows => 'ونڈوز محفوظ کریں';

  @override
  String get lifecyclePeople => 'افراد کی لائف سائیکل';

  @override
  String get lifecycleNoPeople => 'ابھی کوئی شخص نہیں۔';

  @override
  String get lifecycleCohort => 'کوہورٹ';

  @override
  String get lifecycleEffective => 'مؤثر';

  @override
  String get lifecycleGraceUntil => 'گریس تک';

  @override
  String get lifecycleLoginBanned => 'لاگ ان رسائی بند ہے۔';

  @override
  String get lifecycleIdentifierRetired => 'طالب علم شناخت نمبر ریٹائر ہو گیا۔';

  @override
  String get lifecycleParentAccessEnded => 'والدین کی رسائی ختم ہو گئی۔';

  @override
  String get lifecycleClearance => 'کلیئرنس';

  @override
  String get lifecycleDuesPending => 'بقایا واجبات';

  @override
  String get lifecycleHold => 'ہولڈ';

  @override
  String get lifecycleHistory => 'تاریخ';

  @override
  String get lifecycleRegisterPerson => 'شخص درج کریں';

  @override
  String get lifecycleKind => 'قسم (طالب علم/عملہ)';

  @override
  String get lifecycleReference => 'حوالہ';

  @override
  String get lifecycleDuesOutstanding => 'بقایا واجبات (معمولی رقم)';

  @override
  String get lifecycleClearanceHold => 'کلیئرنس ہولڈ';

  @override
  String get lifecycleRegister => 'درج کریں';

  @override
  String get lifecycleApplyTransitionHeading => 'منتقلی یا انڈو کریں';

  @override
  String get lifecyclePersonId => 'شخص آئی ڈی';

  @override
  String get lifecycleToState => 'نئی حالت';

  @override
  String get lifecycleEffectiveDate => 'مؤثر تاریخ';

  @override
  String get lifecycleReason => 'وجہ';

  @override
  String get lifecycleApplyTransition => 'منتقلی نافذ کریں';

  @override
  String get lifecycleTransitionId => 'منتقلی آئی ڈی';

  @override
  String get lifecycleUndoReason => 'انڈو کی وجہ';

  @override
  String get lifecycleUndoTransition => 'منتقلی واپس کریں';

  @override
  String get lifecycleSettingsSaved => 'ونڈوز محفوظ ہو گئیں۔';

  @override
  String get lifecyclePersonRegistered => 'شخص درج ہو گیا۔';

  @override
  String get lifecycleTransitionApplied =>
      'منتقلی نافذ ہو گئی۔ تاریخ کا اندراج محفوظ ہے۔';

  @override
  String get lifecycleTransitionUndone =>
      'منتقلی واپس ہو گئی؛ تصحیح کا اندراج شامل ہو گیا۔';

  @override
  String get lifecycleGraduation => 'گریجویشن';

  @override
  String get lifecyclePreviewDryRun => 'ڈرائی رن پیش منظر';

  @override
  String get lifecycleDryRunSaved =>
      'ڈرائی رن محفوظ ہو گیا۔ کچھ تبدیل نہیں ہوا۔';

  @override
  String lifecycleDryRunResult(String id, int ready, int blocked) {
    return 'ڈرائی رن $id: $ready تیار، $blocked رکے ہوئے۔';
  }

  @override
  String get lifecycleDryRunId => 'ڈرائی رن آئی ڈی';

  @override
  String get lifecycleCommitReason => 'کمیٹ کی وجہ';

  @override
  String get lifecycleCommitGraduation => 'گریجویشن مکمل کریں';

  @override
  String get lifecycleGraduationCommitted =>
      'گریجویشن مکمل ہو گئی۔ افراد پاس آؤٹ ہوئے اور ایلومنی دعوتیں بن گئیں۔';

  @override
  String get lifecycleOverrideBy => 'کلیئرنس اوور رائیڈ (دوسرا شخص)';

  @override
  String get lifecycleOverrideReason => 'اوور رائیڈ کی وجہ';

  @override
  String get lifecyclePeopleUnit => 'افراد';

  @override
  String get lifecycleUndoUntil => 'انڈو تک';

  @override
  String get lifecycleClearanceOverride => 'کلیئرنس اوور رائیڈ';

  @override
  String get lifecycleGraduationRunId => 'گریجویشن رن آئی ڈی';

  @override
  String get lifecycleUndoGraduation => 'گریجویشن واپس کریں';

  @override
  String get lifecycleGraduationUndone =>
      'گریجویشن انڈو ونڈو میں واپس کر دی گئی۔';

  @override
  String get lifecycleCertificates => 'اسناد';

  @override
  String get lifecycleNoCertificates => 'ابھی کوئی سند جاری نہیں ہوئی۔';

  @override
  String get lifecycleDuplicate => 'نقل';

  @override
  String get lifecycleCertificateType => 'قسم (چھٹی، کردار، گریجویشن)';

  @override
  String get lifecycleDuplicateApprovedBy => 'نقل کی منظوری دہندہ';

  @override
  String get lifecycleDuplicateReason => 'نقل کی وجہ';

  @override
  String get lifecycleIssueCertificate => 'سند جاری کریں';

  @override
  String get lifecycleCertificateIssued =>
      'سند شاخ کے منفرد سیریل کے ساتھ جاری ہو گئی۔';

  @override
  String lifecycleVerifyToken(String token, String qr) {
    return 'تصدیقی ٹوکن (ایک بار دکھایا گیا): $token۔ کیو آر: $qr';
  }

  @override
  String get lifecycleAlumni => 'ایلومنی اور عطیات';

  @override
  String get lifecycleNoAlumni => 'ابھی کوئی ایلومنی ریکارڈ نہیں۔';

  @override
  String get lifecycleAlumniId => 'ایلومنی آئی ڈی';

  @override
  String get lifecycleAmountMinor => 'رقم (معمولی)';

  @override
  String get lifecycleCurrency => 'کرنسی';

  @override
  String get lifecycleRecordDonation => 'عطیہ درج کریں';

  @override
  String get lifecycleDonationRecorded =>
      'عطیہ رسید کے ساتھ کھاتے میں درج ہو گیا؛ فیس کے مجموعے میں شامل نہیں۔';

  @override
  String get lifecycleFeeTotalsExcluded => 'فیس مجموعے سے خارج';

  @override
  String get lifecycleJournal => 'جرنل';

  @override
  String get lifecycleRetentionRules => 'برقراری کے اصول';

  @override
  String get lifecycleNoRetention => 'ابھی کوئی برقراری اصول نہیں۔';

  @override
  String get lifecycleDays => 'دن';

  @override
  String get lifecycleDataClass => 'ڈیٹا کلاس';

  @override
  String get lifecycleRetentionDays => 'برقراری کے دن';

  @override
  String get lifecycleSaveRetention => 'برقراری محفوظ کریں';

  @override
  String get lifecycleRetentionSaved => 'برقراری اصول محفوظ ہو گیا۔';

  @override
  String get lifecyclePurges => 'برقراری کی صفائی';

  @override
  String get lifecycleNoPurges => 'ابھی کوئی صفائی درخواست نہیں۔';

  @override
  String get lifecycleScheduledFor => 'شیڈول';

  @override
  String get lifecycleExportOffered => 'ایکسپورٹ پیشکش';

  @override
  String get lifecycleProof => 'ثبوت';

  @override
  String get lifecycleApprovePurge => 'صفائی منظور کریں';

  @override
  String get lifecyclePurgeApproved => 'صفائی کی منظوری دوسرے شخص نے دی۔';

  @override
  String get lifecycleExecutePurge => 'صفائی نافذ کریں';

  @override
  String get lifecyclePurgeExecuted => 'صفائی ثبوت ہیش کے ساتھ مکمل ہوئی۔';

  @override
  String get lifecycleExportBeforePurge => 'صفائی سے پہلے ایکسپورٹ پیش کی گئی';

  @override
  String get lifecycleSchedulePurge => 'صفائی شیڈول کریں';

  @override
  String get lifecyclePurgeScheduled =>
      'صفائی شیڈول ہو گئی۔ اسے دوسرے شخص کی منظوری درکار ہے اور یہ مقررہ وقت پر ہی چلے گی۔';

  @override
  String get lifecycleDenied =>
      'اجازت نہیں: آپ کا کردار لائف سائیکل ریکارڈ نہیں دیکھ سکتا۔';

  @override
  String get lifecycleYes => 'ہاں';

  @override
  String get lifecycleNo => 'نہیں';

  @override
  String get lifecycleErrorOffline =>
      'یہ ڈیوائس سرور تک نہیں پہنچ سکتی۔ کنکشن دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String get lifecycleErrorPermission =>
      'آپ کا کردار اس برانچ میں یہ کام نہیں کر سکتا۔';

  @override
  String get lifecycleErrorConflict =>
      'سرور نے تبدیلی روک دی کیونکہ کوئی اصول پورا نہیں ہوا۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String get lifecycleErrorNotFound =>
      'ریکارڈ نہیں ملا۔ تازہ کریں اور دوبارہ کوشش کریں۔';

  @override
  String get lifecycleErrorGeneric =>
      'لائف سائیکل کی درخواست ناکام ہو گئی۔ دوبارہ کوشش کریں۔';

  @override
  String get lifecycleKindStudent => 'طالب علم';

  @override
  String get lifecycleKindStaff => 'عملہ';

  @override
  String get lifecycleStateActive => 'فعال';

  @override
  String get lifecycleStateGraduating => 'گریجویشن میں';

  @override
  String get lifecycleStatePassedOut => 'پاس آؤٹ';

  @override
  String get lifecycleStateGrace => 'گریس';

  @override
  String get lifecycleStateDeactivated => 'غیر فعال';

  @override
  String get lifecycleStateArchived => 'محفوظ شدہ';

  @override
  String get lifecycleStateVerificationOnly => 'صرف تصدیق';

  @override
  String get lifecycleStateWithdrawn => 'دستبردار';

  @override
  String get lifecycleStateTransferred => 'منتقل';

  @override
  String get lifecycleGradStatusCommitted => 'مکمل';

  @override
  String get lifecycleGradStatusUndone => 'واپس شدہ';

  @override
  String get lifecycleCertTypeLeaving => 'چھٹی';

  @override
  String get lifecycleCertTypeCharacter => 'کردار';

  @override
  String get lifecycleCertTypeGraduation => 'گریجویشن';

  @override
  String get lifecycleCertTypeBonafide => 'تصدیق نامہ';

  @override
  String get lifecycleCertTypeFeeClearance => 'فیس کلیئرنس';

  @override
  String get lifecycleCertTypeTransfer => 'منتقلی سند';

  @override
  String get lifecycleCertStatusValid => 'درست';

  @override
  String get lifecycleCertStatusRevoked => 'منسوخ';

  @override
  String get lifecycleAlumniStatusInvited => 'مدعو';

  @override
  String get lifecyclePurgeStatusScheduled => 'شیڈول شدہ';

  @override
  String get lifecyclePurgeStatusApproved => 'منظور شدہ';

  @override
  String get lifecyclePurgeStatusExecuted => 'مکمل شدہ';

  @override
  String get lifecycleDataClassCertificates => 'اسناد';

  @override
  String get lifecycleDataClassGraduationPreviews => 'گریجویشن پیش منظر';

  @override
  String get lifecycleDataClassAlumniRecords => 'ایلومنی ریکارڈز';

  @override
  String get lifecycleCertificateRevoked =>
      'سند منسوخ ہو گئی۔ عوامی تصدیق اب منسوخ حیثیت دکھاتی ہے۔';

  @override
  String get lifecycleRevokeCertificate => 'سند منسوخ کریں';

  @override
  String get lifecycleRevokeReason => 'منسوخی کی وجہ';

  @override
  String lifecycleCertificateGaps(String serials) {
    return 'سند رجسٹر میں غائب سیریل: $serials۔';
  }

  @override
  String lifecycleCertificateDuplicates(String serials) {
    return 'سند رجسٹر میں دہرے سیریل: $serials۔';
  }

  @override
  String get costTitle => 'استعمال اور لاگت';

  @override
  String get costMonth => 'مہینہ (YYYY-MM)';

  @override
  String get costApply => 'گوشوارہ دکھائیں';

  @override
  String get costBranch => 'برانچ';

  @override
  String get costAllBranches => 'تمام برانچیں';

  @override
  String get costStatement => 'ماہانہ لاگت گوشوارہ';

  @override
  String get costTotal => 'کل';

  @override
  String get costActual => 'حقیقی';

  @override
  String get costEstimated => 'متوقع';

  @override
  String get costEstimateNote =>
      'متوقع اقدار ایپ کے اندازے ہیں، فراہم کنندہ کے انوائس نہیں۔';

  @override
  String get costUnallocated => 'غیر تقسیم شدہ';

  @override
  String get costActiveStudents => 'فعال طلبہ';

  @override
  String get costCostPerStudent => 'فی فعال طالب علم لاگت';

  @override
  String get costNoStudentCount =>
      'اس دائرے کے لیے فعال طلبہ کی تعداد درج نہیں۔';

  @override
  String get costEmpty => 'اس مہینے کوئی لاگت سطر یا بجٹ نہیں۔';

  @override
  String get costLoadFailed =>
      'لاگت گوشوارہ لوڈ نہیں ہو سکا۔ دوبارہ کوشش کریں۔';

  @override
  String get costOffline =>
      'لاگت مرکز کو سرور سے لائیو کنکشن چاہیے۔ کنکشن بحال کر کے دوبارہ کوشش کریں۔';

  @override
  String get costDenied => 'لاگت کی اجازت والا پلیٹ فارم آپریٹر درکار ہے۔';

  @override
  String get costConflict => 'سرور پر بجٹ بدل گیا۔ دوبارہ لوڈ کر کے کوشش کریں۔';

  @override
  String get costRetry => 'دوبارہ کوشش کریں';

  @override
  String get costRecheck => 'رسائی دوبارہ دیکھیں';

  @override
  String get costMeterSaved => 'میٹر واقعہ درج ہو گیا۔';

  @override
  String get costPoolSaved => 'مشترکہ لاگت پول شامل ہو گیا۔';

  @override
  String get costBudgetSaved => 'بجٹ محفوظ ہو گیا۔';

  @override
  String get costActiveSaved => 'فعال طلبہ کی تعداد محفوظ ہو گئی۔';

  @override
  String get costSaveFailed => 'محفوظ نہیں ہو سکا۔ دوبارہ کوشش کریں۔';

  @override
  String get costInvalidAmount => 'درست رقم درج کریں۔';

  @override
  String get costInvalidQuantity => 'درست مقدار درج کریں۔';

  @override
  String get costMissingField => 'پہلے ضروری خانے بھریں۔';

  @override
  String get costMeterForm => 'ایپ میٹر واقعہ درج کریں';

  @override
  String get costPoolForm => 'مشترکہ لاگت پول شامل کریں';

  @override
  String get costBudgetForm => 'بجٹ، حدیں اور انتباہات';

  @override
  String get costActiveForm => 'فعال طلبہ کی تعداد';

  @override
  String get costCategory => 'قسم';

  @override
  String get costProvider => 'فراہم کنندہ / ذریعہ';

  @override
  String get costMetricKey => 'میٹرک';

  @override
  String get costQuantity => 'مقدار';

  @override
  String get costUnit => 'اکائی';

  @override
  String get costUnitRate => 'فی اکائی نرخ';

  @override
  String get costCurrency => 'کرنسی';

  @override
  String get costClassification => 'درجہ بندی';

  @override
  String get costAllocationMethod => 'تقسیم کا طریقہ';

  @override
  String get costInvoiceRef => 'انوائس حوالہ';

  @override
  String get costReason => 'وجہ';

  @override
  String get costRecordMeter => 'میٹر واقعہ درج کریں';

  @override
  String get costPoolDescription => 'تفصیل';

  @override
  String get costPoolTotal => 'کل رقم';

  @override
  String get costBasisMetric => 'استعمال کے حصے کا میٹرک';

  @override
  String get costRecordPool => 'مشترکہ پول شامل کریں';

  @override
  String get costBudgetSoft => 'نرم انتباہ';

  @override
  String get costBudgetHard => 'سخت حد';

  @override
  String get costBudgetAuto => 'مہنگے چینلز خودکار بند کریں';

  @override
  String get costBudgetSave => 'بجٹ محفوظ کریں';

  @override
  String get costBudgetChannels => 'بند کرنے والے چینلز';

  @override
  String get costActiveSave => 'فعال تعداد محفوظ کریں';

  @override
  String get costNoBudgets => 'اس دائرے کے لیے کوئی بجٹ مقرر نہیں۔';

  @override
  String get costLiveMeter => 'لائیو بجٹ میٹر';

  @override
  String costBudgetSpent(String spent, String cap) {
    return 'خرچ $spent از $cap';
  }

  @override
  String get costBudgetOkLevel => 'بجٹ کے اندر';

  @override
  String get costBudgetSoftLevel => 'نرم انتباہ پہنچ گیا';

  @override
  String get costBudgetHardLevel => 'سخت حد پہنچ گئی';

  @override
  String costThrottled(String channels) {
    return 'بند چینلز: $channels';
  }

  @override
  String get costNoThrottle => 'کوئی چینل بند نہیں۔';

  @override
  String get costAlerts => 'انتباہات';

  @override
  String get costAlertSoft => 'نرم انتباہ';

  @override
  String get costAlertHard => 'سخت حد انتباہ';

  @override
  String costLineExplanationMeter(
    String provider,
    String quantity,
    String unit,
    String rate,
    String classification,
    String allocation,
  ) {
    return '$provider · $quantity $unit بمطابق $rate فی $unit۔ $classification لاگت، $allocation۔';
  }

  @override
  String costLineExplanationShared(
    String provider,
    String category,
    String basis,
    String classification,
  ) {
    return '$provider: مشترکہ $category لاگت۔ $basis استعمال کے حصے سے تقسیم۔ $classification۔';
  }

  @override
  String costLineExplanationUnallocated(
    String provider,
    String category,
    String basis,
    String classification,
  ) {
    return '$provider: مشترکہ $category لاگت تقسیم نہیں ہوئی کیونکہ میٹر شدہ $basis استعمال نہیں ملا یا گولائی کا بقیہ رہ گیا۔ $classification۔';
  }

  @override
  String get costAllocationDirect => 'براہ راست';

  @override
  String get costAllocationUsageShare => 'استعمال کے حصے سے تقسیم';

  @override
  String get costAllocationUnallocated => 'غیر تقسیم شدہ';

  @override
  String get costInvoiceNone => 'کوئی انوائس حوالہ نہیں';

  @override
  String get costReconPending => 'مطابقت باقی';

  @override
  String get costReconReconciled => 'مطابق';

  @override
  String get costReconVariance => 'فرق';

  @override
  String get costChannelSms => 'ایس ایم ایس';

  @override
  String get costChannelWhatsapp => 'واٹس ایپ';

  @override
  String get costChannelVoice => 'آواز';

  @override
  String get costChannelAi => 'اے آئی / او سی آر';

  @override
  String get costChannelEmail => 'ای میل';

  @override
  String get costCategoryCloud => 'کلاؤڈ کمپیوٹ / ڈیٹا بیس';

  @override
  String get costCategoryNetwork => 'نیٹ ورک';

  @override
  String get costCategoryStorage => 'اسٹوریج / بیک اپ';

  @override
  String get costCategorySync => 'سنک';

  @override
  String get costCategorySms => 'ایس ایم ایس';

  @override
  String get costCategoryWhatsapp => 'واٹس ایپ';

  @override
  String get costCategoryVoice => 'آواز';

  @override
  String get costCategoryAiOcr => 'اے آئی / او سی آر';

  @override
  String get costCategoryEmail => 'ای میل';

  @override
  String get costCategoryPaymentFees => 'ادائیگی فراہم کنندہ فیس';

  @override
  String get costCategoryHardware => 'ہارڈویئر / سروس';

  @override
  String get costCategoryOther => 'دیگر';

  @override
  String get costSourceMeter => 'میٹر واقعہ';

  @override
  String get costSourceShared => 'مشترکہ تقسیم';

  @override
  String get costSourceUnallocated => 'غیر تقسیم شدہ حصہ';

  @override
  String get multiBranchTitle => 'ملٹی برانچ آپریشنز';

  @override
  String get multiBranchCached =>
      'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ لائیو نہیں؛ تبدیلیاں اس ڈیوائس پر قطار میں ہیں۔';

  @override
  String get multiBranchReadOnly =>
      'صرف پڑھنے کی اجازت: آپ کا کردار گروپ دیکھ سکتا ہے، بدل نہیں سکتا۔';

  @override
  String get multiBranchConflict =>
      'کوئی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String multiBranchQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تبدیلیاں بھیجنے کے منتظر ہیں۔',
      one: '1 تبدیلی بھیجنے کے منتظر ہے۔',
    );
    return '$_temp0';
  }

  @override
  String get multiBranchFlush => 'قطار میں تبدیلیاں بھیجیں';

  @override
  String get multiBranchQueuedSent => 'قطار میں تبدیلیاں بھیج دی گئیں۔';

  @override
  String get multiBranchStillOffline =>
      'اب بھی آف لائن۔ قطار میں تبدیلیاں اسی ڈیوائس پر رہیں گی۔';

  @override
  String get multiBranchNoticeOffline =>
      'یہ ڈیوائس آف لائن ہے۔ تبدیلی قطار میں ہے اور دوبارہ کوشش ہوگی۔';

  @override
  String get multiBranchRetry => 'دوبارہ کوشش کریں';

  @override
  String get multiBranchDenied =>
      'آپ کو ملٹی برانچ آپریشنز دیکھنے کی اجازت نہیں۔';

  @override
  String get multiBranchEmpty =>
      'ابھی کوئی برانچ اعداد و شمار، منتقلی، بین البرانچ اندراج یا گروپ فیس ڈھانچہ نہیں۔';

  @override
  String get multiBranchErrorOffline =>
      'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ اسنیپ شاٹ موجود نہیں۔ دوبارہ کوشش کریں۔';

  @override
  String get multiBranchErrorPermission => 'آپ کو اس عمل کی اجازت نہیں۔';

  @override
  String get multiBranchErrorNotFound => 'کوئی مماثل ریکارڈ نہیں ملا۔';

  @override
  String get multiBranchErrorConflict => 'کوئی اصول یا تضاد نے تبدیلی روک دی۔';

  @override
  String get multiBranchErrorGeneric => 'درخواست مکمل نہیں ہو سکی۔';

  @override
  String get multiBranchDashboard => 'گروپ ڈیش بورڈ';

  @override
  String get multiBranchLiveTotals => 'لائیو مجموعے (صرف تازہ برانچیں)';

  @override
  String multiBranchFreshBranches(int count) {
    return 'تازہ برانچیں: $count';
  }

  @override
  String multiBranchStaleBranches(int count) {
    return 'پرانی برانچیں: $count';
  }

  @override
  String get multiBranchActiveStudents => 'فعال طلبہ';

  @override
  String get multiBranchCollected => 'جمع شدہ فیس';

  @override
  String get multiBranchPerStudent => 'فی طالب علم جمع';

  @override
  String get multiBranchAttendance => 'حاضری';

  @override
  String get multiBranchExpenses => 'اخراجات';

  @override
  String get multiBranchHealth => 'صحت';

  @override
  String multiBranchRank(int rank) {
    return 'درجہ $rank';
  }

  @override
  String get multiBranchStaleBadge => 'پرانی';

  @override
  String multiBranchRiskStale(int hours) {
    return 'پرانی: $hours گھنٹے سے سنک نہیں';
  }

  @override
  String get multiBranchRiskLowCollection => 'کم وصولی';

  @override
  String get multiBranchRiskLowAttendance => 'کم حاضری';

  @override
  String get multiBranchPendingApproval => 'دوسری منظوری کا منتظر';

  @override
  String get multiBranchBrief => 'مالک کا صبح کا خلاصہ';

  @override
  String multiBranchBriefLine(String branch, String issue) {
    return '$branch — $issue';
  }

  @override
  String multiBranchFromTo(String from, String to) {
    return '$from سے $to';
  }

  @override
  String get multiBranchNoBranches => 'ابھی کوئی برانچ اعداد و شمار نہیں۔';

  @override
  String get multiBranchRecordBranch => 'برانچ اعداد و شمار محفوظ کریں';

  @override
  String get multiBranchMinorUnits => 'رقوم چھوٹی اکائیوں (پیسوں) میں ہیں۔';

  @override
  String get multiBranchBranchId => 'برانچ آئی ڈی';

  @override
  String get multiBranchBranchName => 'برانچ کا نام';

  @override
  String get multiBranchAsOfDate => 'تاریخ (YYYY-MM-DD)';

  @override
  String get multiBranchFeeCollected => 'جمع شدہ فیس (چھوٹی اکائی)';

  @override
  String get multiBranchFeeExpected => 'متوقع فیس (چھوٹی اکائی)';

  @override
  String get multiBranchAttendancePresent => 'حاضر';

  @override
  String get multiBranchAttendanceTotal => 'کل حاضری';

  @override
  String get multiBranchCashIn => 'نقد آمد (چھوٹی اکائی)';

  @override
  String get multiBranchSaveBranch => 'برانچ اعداد و شمار محفوظ کریں';

  @override
  String get multiBranchBranchSaved => 'برانچ اعداد و شمار محفوظ ہو گئے۔';

  @override
  String get multiBranchTransfers => 'طلبہ کی منتقلی';

  @override
  String get multiBranchNoTransfers => 'ابھی کوئی طالب علم منتقلی نہیں۔';

  @override
  String get multiBranchRequestTransfer => 'طالب علم منتقلی کی درخواست';

  @override
  String get multiBranchStudentId => 'طالب علم آئی ڈی';

  @override
  String get multiBranchStudentRef => 'طالب علم حوالہ';

  @override
  String get multiBranchFromBranch => 'بھیجنے والی برانچ آئی ڈی';

  @override
  String get multiBranchToBranch => 'وصول کرنے والی برانچ آئی ڈی';

  @override
  String get multiBranchBalance => 'منتقل بیلنس (چھوٹی اکائی)';

  @override
  String get multiBranchReason => 'وجہ';

  @override
  String get multiBranchSubmitTransfer => 'منتقلی کی درخواست کریں';

  @override
  String get multiBranchTransferRequested =>
      'منتقلی کی درخواست ہو گئی۔ یہ دوسری منظوری کی منتظر ہے۔';

  @override
  String get multiBranchTransferApproved =>
      'منتقلی منظور ہو گئی۔ جوڑے ہوئے لیجر اندراج پوسٹ ہو گئے۔';

  @override
  String get multiBranchApproveTransfer => 'منتقلی منظور کریں';

  @override
  String get multiBranchReverseReason => 'واپسی کی وجہ';

  @override
  String get multiBranchReverseTransfer => 'منتقلی واپس کریں';

  @override
  String get multiBranchTransferReversed =>
      'منتقلی واپس ہو گئی۔ جوڑے ہوئے الٹ اندراج پوسٹ ہو گئے۔';

  @override
  String multiBranchReversibleUntil(String at) {
    return '$at تک واپسی ممکن ہے';
  }

  @override
  String get multiBranchStatusPending => 'زیر التوا';

  @override
  String get multiBranchStatusApproved => 'منظور شدہ';

  @override
  String get multiBranchStatusReversed => 'واپس شدہ';

  @override
  String get multiBranchStatusPosted => 'پوسٹ شدہ';

  @override
  String get multiBranchStatusDraft => 'مسودہ';

  @override
  String get multiBranchStatusPublished => 'شائع شدہ';

  @override
  String get multiBranchHistory => 'تاریخ';

  @override
  String get multiBranchLedger => 'بین البرانچ لیجر';

  @override
  String get multiBranchNoInterBranch => 'ابھی کوئی بین البرانچ اندراج نہیں۔';

  @override
  String get multiBranchPostInterBranch => 'بین البرانچ اندراج درج کریں';

  @override
  String get multiBranchAmount => 'رقم (چھوٹی اکائی)';

  @override
  String get multiBranchDescription => 'تفصیل';

  @override
  String get multiBranchSubmitInterBranch => 'اندراج کی درخواست کریں';

  @override
  String get multiBranchInterBranchRequested =>
      'بین البرانچ اندراج کی درخواست ہو گئی۔ یہ دوسری منظوری کی منتظر ہے۔';

  @override
  String get multiBranchInterBranchApproved =>
      'بین البرانچ اندراج منظور اور پوسٹ ہو گیا۔';

  @override
  String get multiBranchApproveInterBranch => 'اندراج منظور کریں';

  @override
  String get multiBranchConsolidated => 'مجموع کھاتے';

  @override
  String get multiBranchNetted => 'خالص بیلنس';

  @override
  String get multiBranchNoNetted => 'ابھی کوئی خالص بیلنس نہیں۔';

  @override
  String get multiBranchEliminations => 'بین البرانچ خاتمے';

  @override
  String get multiBranchGroupNet => 'گروپ خالص (صفر ہونا چاہیے)';

  @override
  String get multiBranchNetPosition => 'خالص پوزیشن';

  @override
  String get multiBranchFeeStructures => 'گروپ فیس ڈھانچے';

  @override
  String get multiBranchNoFees => 'ابھی کوئی گروپ فیس ڈھانچہ نہیں۔';

  @override
  String get multiBranchCreateStructure => 'گروپ فیس ڈھانچہ بنائیں';

  @override
  String get multiBranchStructureName => 'ڈھانچے کا نام';

  @override
  String get multiBranchEffectiveFrom => 'نافذ تاریخ (YYYY-MM-DD)';

  @override
  String get multiBranchHeadCode => 'مد کا کوڈ';

  @override
  String get multiBranchHeadLabel => 'مد کا نام';

  @override
  String get multiBranchHeadAmount => 'مد کی رقم (چھوٹی اکائی)';

  @override
  String get multiBranchHeadLocked => 'اس مد کو مقفل کریں (برانچ تبدیلی نہیں)';

  @override
  String get multiBranchPublishNow => 'فوراً شائع کریں';

  @override
  String get multiBranchCreateStructureAction => 'ڈھانچہ بنائیں';

  @override
  String get multiBranchStructureCreated => 'گروپ فیس ڈھانچہ بن گیا۔';

  @override
  String get multiBranchPublishStructure => 'شائع کریں';

  @override
  String get multiBranchStructurePublished => 'گروپ فیس ڈھانچہ شائع ہو گیا۔';

  @override
  String get multiBranchAddOverride => 'برانچ تبدیلی شامل کریں';

  @override
  String get multiBranchOverrideBranch => 'تبدیلی والی برانچ آئی ڈی';

  @override
  String get multiBranchOverrideAmount => 'تبدیلی کی رقم (چھوٹی اکائی)';

  @override
  String get multiBranchOverrideSaved => 'برانچ تبدیلی محفوظ ہو گئی۔';

  @override
  String get multiBranchSaveOverride => 'تبدیلی محفوظ کریں';

  @override
  String get multiBranchOverrideReason => 'تبدیلی کی وجہ';

  @override
  String multiBranchVersion(int version) {
    return 'ورژن $version';
  }

  @override
  String get multiBranchLockedHead => 'مقفل';

  @override
  String get multiBranchOverrides => 'تبدیلیاں';

  @override
  String get navHostel => 'ہاسٹل';

  @override
  String get hostelTitle => 'ہاسٹل اور بورڈنگ';

  @override
  String get hostelCached =>
      'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ لائیو نہیں؛ تبدیلیاں اس ڈیوائس پر قطار میں ہیں۔';

  @override
  String get hostelReadOnly =>
      'صرف پڑھنے کی اجازت: آپ کا کردار ہاسٹل دیکھ سکتا ہے، بدل نہیں سکتا۔';

  @override
  String get hostelConflict =>
      'کوئی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String hostelQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تبدیلیاں بھیجنے کے منتظر ہیں۔',
      one: '1 تبدیلی بھیجنے کے منتظر ہے۔',
    );
    return '$_temp0';
  }

  @override
  String get hostelFlush => 'قطار میں تبدیلیاں بھیجیں';

  @override
  String get hostelStillOffline =>
      'ابھی بھی آف لائن۔ قطار میں تبدیلیاں اسی ڈیوائس پر رہیں گی۔';

  @override
  String get hostelNoticeOffline =>
      'یہ ڈیوائس آف لائن ہے۔ تبدیلی قطار میں ہے اور دوبارہ کوشش ہوگی۔';

  @override
  String get hostelQueuedSent => 'قطار میں تبدیلیاں بھیج دی گئیں۔';

  @override
  String get hostelRetry => 'دوبارہ کوشش کریں';

  @override
  String get hostelDenied => 'آپ کو ہاسٹل آپریشنز دیکھنے کی اجازت نہیں۔';

  @override
  String get hostelEmpty => 'ابھی کوئی کمرہ، رہائشی، رول کال یا پاس نہیں۔';

  @override
  String get hostelErrorOffline =>
      'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ اسنیپ شاٹ موجود نہیں۔ دوبارہ کوشش کریں۔';

  @override
  String get hostelErrorPermission => 'آپ کو اس عمل کی اجازت نہیں۔';

  @override
  String get hostelErrorNotFound => 'کوئی مماثل ریکارڈ نہیں ملا۔';

  @override
  String get hostelErrorConflict => 'کوئی اصول یا تضاد نے تبدیلی روک دی۔';

  @override
  String get hostelErrorGeneric => 'درخواست مکمل نہیں ہو سکی۔';

  @override
  String get hostelRooms => 'کمرے اور بستر';

  @override
  String get hostelNoRooms => 'ابھی کوئی ہاسٹل کمرہ نہیں۔';

  @override
  String get hostelRoomId => 'کمرہ آئی ڈی (صرف ترمیم)';

  @override
  String get hostelRoomName => 'کمرے کا نام';

  @override
  String get hostelCapacity => 'گنجائش';

  @override
  String get hostelWarden => 'وارڈن';

  @override
  String get hostelWing => 'وِنگ';

  @override
  String get hostelRoomActive => 'کمرہ فعال ہے';

  @override
  String get hostelSaveRoom => 'کمرہ محفوظ کریں';

  @override
  String get hostelRoomSaved => 'کمرہ محفوظ ہو گیا۔';

  @override
  String hostelOccupied(int count, int capacity) {
    return '$capacity میں سے $count بھرے';
  }

  @override
  String get hostelResidents => 'رہائشی';

  @override
  String get hostelNoResidents => 'ابھی کوئی رہائشی نہیں۔';

  @override
  String get hostelStudentId => 'طالب علم آئی ڈی';

  @override
  String get hostelStudentReference => 'طالب علم حوالہ';

  @override
  String get hostelRoomIdField => 'کمرہ آئی ڈی';

  @override
  String get hostelBedCode => 'بستر کوڈ';

  @override
  String get hostelGuardianRef => 'سرپرست حوالہ';

  @override
  String get hostelReason => 'وجہ';

  @override
  String get hostelSaveResident => 'مختصی محفوظ کریں';

  @override
  String get hostelResidentSaved => 'مختصی محفوظ ہو گئی۔';

  @override
  String get hostelTransfer => 'منتقلی';

  @override
  String get hostelHistory => 'تاریخ';

  @override
  String get hostelStatusActive => 'فعال';

  @override
  String get hostelStatusOnLeave => 'چھٹی پر';

  @override
  String get hostelStatusCheckedOut => 'چیک آؤٹ';

  @override
  String get hostelRollCalls => 'رات کی رول کال اور لائٹس آؤٹ';

  @override
  String get hostelNoRollCalls => 'ابھی کوئی رول کال ریکارڈ نہیں۔';

  @override
  String get hostelRollDate => 'رول کال تاریخ (YYYY-MM-DD)';

  @override
  String get hostelSession => 'سیشن';

  @override
  String get hostelSessionEvening => 'شام';

  @override
  String get hostelSessionNight => 'رات';

  @override
  String get hostelResidentId => 'رہائشی آئی ڈی';

  @override
  String get hostelRollStatus => 'رول کال حیثیت';

  @override
  String get hostelRollPresent => 'حاضر';

  @override
  String get hostelRollAbsent => 'غیر حاضر';

  @override
  String get hostelRollOnLeave => 'چھٹی پر';

  @override
  String get hostelLightsOut => 'لائٹس آؤٹ وقت (HH:MM)';

  @override
  String get hostelNote => 'نوٹ';

  @override
  String get hostelRecordRollCall => 'رول کال درج کریں';

  @override
  String get hostelRollSaved => 'رول کال درج ہو گئی۔';

  @override
  String get hostelAlerts => 'سرپرست الرٹس';

  @override
  String get hostelNoAlerts => 'ابھی کوئی سرپرست الرٹ نہیں۔';

  @override
  String hostelAlertBody(String reference, String message) {
    return '$reference — $message';
  }

  @override
  String get hostelPasses => 'چھٹی اور مہمان پاس';

  @override
  String get hostelNoPasses => 'ابھی کوئی پاس نہیں۔';

  @override
  String get hostelPassType => 'پاس کی قسم';

  @override
  String get hostelPassLeave => 'چھٹی';

  @override
  String get hostelPassVisitor => 'مہمان';

  @override
  String get hostelFromDate => 'سے تاریخ (YYYY-MM-DD)';

  @override
  String get hostelToDate => 'تک تاریخ (YYYY-MM-DD)';

  @override
  String get hostelVisitorName => 'مہمان کا نام';

  @override
  String get hostelVisitorContact => 'مہمان کا رابطہ';

  @override
  String get hostelPurpose => 'مقصد';

  @override
  String get hostelRequestPass => 'پاس کی درخواست کریں';

  @override
  String get hostelPassRequested => 'پاس کی درخواست ہو گئی۔';

  @override
  String hostelPassCode(String code) {
    return 'پاس کوڈ $code — محفوظ رکھیں؛ صرف ایک بار دکھتا ہے۔';
  }

  @override
  String get hostelApprovePass => 'سرپرست منظوری';

  @override
  String get hostelExitPass => 'چیک آؤٹ';

  @override
  String get hostelReturnPass => 'واپسی درج کریں';

  @override
  String get hostelVisitorCheckin => 'مہمان چیک اِن';

  @override
  String get hostelVisitorCheckout => 'مہمان چیک آؤٹ';

  @override
  String get hostelPassApproved => 'پاس منظور ہو گیا۔';

  @override
  String get hostelPassExited => 'چھٹی کا چیک آؤٹ درج ہو گیا۔';

  @override
  String get hostelPassReturned => 'واپسی درج ہو گئی۔';

  @override
  String get hostelVisitorIn => 'مہمان چیک اِن ہو گیا۔';

  @override
  String get hostelVisitorOut => 'مہمان چیک آؤٹ ہو گیا۔';

  @override
  String get hostelPassCodeField => 'مہمان او ٹی پی کوڈ';

  @override
  String get hostelPassStatusPendingGuardian => 'سرپرست کی منظوری کا منتظر';

  @override
  String get hostelPassStatusApproved => 'منظور شدہ';

  @override
  String get hostelPassStatusCheckedOut => 'چیک آؤٹ';

  @override
  String get hostelPassStatusReturned => 'واپس شدہ';

  @override
  String get hostelPassStatusPending => 'زیر التوا';

  @override
  String get hostelPassStatusCheckedIn => 'چیک اِن';

  @override
  String get hostelPassStatusVisitorOut => 'چیک آؤٹ';

  @override
  String get hostelLateReturn => 'تاخیر سے واپسی';

  @override
  String get hostelMovements => 'حرکت کا ریکارڈ';

  @override
  String get hostelNoMovements => 'ابھی کوئی حرکت درج نہیں۔';

  @override
  String get hostelMoveLeaveExit => 'چھٹی روانگی';

  @override
  String get hostelMoveLeaveReturn => 'چھٹی واپسی';

  @override
  String get hostelMoveVisitorIn => 'مہمان آمد';

  @override
  String get hostelMoveVisitorOut => 'مہمان روانگی';

  @override
  String get hostelMoveBedTransfer => 'بستر منتقلی';

  @override
  String get hostelMoveBedAllocation => 'بستر مختصی';

  @override
  String get navGoLive => 'گو-لائیو';

  @override
  String get goLiveTitle => 'گو-لائیو تیاری اور متوازی آزمائش';

  @override
  String get goLiveCached =>
      'محفوظ اسنیپ شاٹ دکھایا جا رہا ہے۔ یہ لائیو نہیں؛ تبدیلیاں اس ڈیوائس پر قطار میں ہیں۔';

  @override
  String get goLiveReadOnly =>
      'صرف پڑھنے کی اجازت: آپ کا کردار گو-لائیو ریکارڈ دیکھ سکتا ہے، بدل نہیں سکتا۔';

  @override
  String get goLiveConflict =>
      'کوئی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String goLiveQueued(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تبدیلیاں بھیجنے کے منتظر ہیں۔',
      one: '1 تبدیلی بھیجنے کے منتظر ہے۔',
    );
    return '$_temp0';
  }

  @override
  String get goLiveFlush => 'قطار میں تبدیلیاں بھیجیں';

  @override
  String get goLiveStillOffline =>
      'اب بھی آف لائن۔ قطار میں تبدیلیاں اسی ڈیوائس پر رہیں گی۔';

  @override
  String get goLiveNoticeOffline =>
      'یہ ڈیوائس آف لائن ہے۔ تبدیلی قطار میں ہے اور دوبارہ کوشش ہوگی۔';

  @override
  String get goLiveQueuedSent => 'قطار میں تبدیلیاں بھیج دی گئیں۔';

  @override
  String get goLiveRetry => 'دوبارہ کوشش کریں';

  @override
  String get goLiveDenied => 'آپ کو گو-لائیو ریکارڈ دیکھنے کی اجازت نہیں۔';

  @override
  String get goLiveEmpty => 'ابھی کوئی گیٹ، دستخط یا متوازی دن درج نہیں۔';

  @override
  String get goLiveErrorOffline =>
      'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ اسنیپ شاٹ نہیں۔ دوبارہ جوڑیں اور کوشش کریں۔';

  @override
  String get goLiveErrorPermission => 'آپ کو اس عمل کی اجازت نہیں۔';

  @override
  String get goLiveErrorNotFound => 'کوئی مماثل ریکارڈ نہیں ملا۔';

  @override
  String get goLiveErrorConflict => 'کوئی اصول یا تضاد نے تبدیلی روک دی۔';

  @override
  String get goLiveErrorGeneric => 'درخواست پوری نہیں ہو سکی۔';

  @override
  String get goLiveGates => 'تیاری کے گیٹس';

  @override
  String get goLiveGateKey => 'گیٹ';

  @override
  String get goLiveGateStatus => 'حالت';

  @override
  String get goLiveGateOwner => 'گیٹ کا ذمہ دار';

  @override
  String get goLiveGateEvidence => 'ثبوت';

  @override
  String get goLiveGateWaiverReason => 'چھوٹ کی وجہ';

  @override
  String get goLiveGateData => 'ڈیٹا';

  @override
  String get goLiveGateTraining => 'تربیت';

  @override
  String get goLiveGateHardware => 'ہارڈ ویئر';

  @override
  String get goLiveGateBackups => 'بیک اپ';

  @override
  String get goLiveGateApprovals => 'منظوریاں';

  @override
  String get goLiveGatePending => 'زیر التوا';

  @override
  String get goLiveGateGreen => 'مکمل';

  @override
  String get goLiveGateWaived => 'چھوٹ';

  @override
  String get goLiveSaveGate => 'گیٹ محفوظ کریں';

  @override
  String get goLiveGateSaved => 'گیٹ محفوظ ہو گیا۔';

  @override
  String goLiveOwnerLine(Object owner) {
    return 'ذمہ دار: $owner';
  }

  @override
  String goLiveEvidenceLine(Object evidence) {
    return 'ثبوت: $evidence';
  }

  @override
  String goLiveWaiverLine(Object reason) {
    return 'چھوٹ: $reason';
  }

  @override
  String get goLiveGateOwnerRequired => 'گیٹ کا ذمہ دار درکار ہے۔';

  @override
  String get goLiveGateEvidenceRequired => 'مکمل گیٹ کے لیے ثبوت درکار ہے۔';

  @override
  String get goLiveGateWaiverRequired => 'چھوٹ کے لیے وجہ درکار ہے۔';

  @override
  String get goLiveSignoff => 'مالک کا دستخط اور واپسی منصوبہ';

  @override
  String get goLiveOwnerName => 'مالک کا نام';

  @override
  String get goLiveRollbackPlan => 'واپسی منصوبہ';

  @override
  String get goLiveSignoffNote => 'دستخط کا نوٹ';

  @override
  String get goLiveSignOff => 'دستخط درج کریں';

  @override
  String get goLiveSignoffSaved => 'دستخط درج ہو گئے۔';

  @override
  String get goLiveSignoffMissing => 'ابھی دستخط نہیں ہوئے۔';

  @override
  String goLiveSignedOffBy(Object at, Object by) {
    return 'دستخط: $by · $at';
  }

  @override
  String goLiveOwnerNameLine(Object owner) {
    return 'مالک: $owner';
  }

  @override
  String get goLiveSignoffRequired => 'مالک کا نام اور واپسی منصوبہ درکار ہے۔';

  @override
  String get goLiveStatus => 'گو-لائیو کی حالت';

  @override
  String get goLiveStatusNotReady => 'تیار نہیں';

  @override
  String get goLiveStatusReady => 'کٹ اوور کے لیے تیار';

  @override
  String get goLiveStatusLive => 'لائیو';

  @override
  String get goLiveBlockers => 'رکاوٹیں';

  @override
  String get goLiveNoBlockers =>
      'کوئی رکاوٹ نہیں۔ تمام گیٹس مکمل یا چھوٹ یافتہ ہیں، تیاری مکمل ہے، اور دستخط اور واپسی منصوبہ درج ہیں۔';

  @override
  String goLiveBlockerGate(Object gate) {
    return 'گیٹ تیار نہیں: $gate';
  }

  @override
  String get goLiveBlockerSignoff => 'مالک کے دستخط نہیں ہیں۔';

  @override
  String get goLiveBlockerRollback => 'واپسی منصوبہ نہیں ہے۔';

  @override
  String get goLiveCutoverNote => 'کٹ اوور نوٹ';

  @override
  String get goLiveCutover => 'گو-لائیو درج کریں';

  @override
  String get goLiveCutoverSaved => 'گو-لائیو درج ہو گیا۔';

  @override
  String goLiveLiveBy(Object at, Object by) {
    return 'لائیو: $by · $at';
  }

  @override
  String get goLiveParallelDays => 'متوازی آزمائش کا روزانہ موازنہ';

  @override
  String get goLiveNoParallelDays => 'ابھی متوازی آزمائش کا کوئی دن درج نہیں۔';

  @override
  String get goLiveDayDate => 'تاریخ (YYYY-MM-DD)';

  @override
  String get goLiveSourceLabel => 'رجسٹر کا نام';

  @override
  String get goLiveDayNote => 'دن کا نوٹ';

  @override
  String get goLiveMetricKey => 'پیمانے کی کنجی';

  @override
  String get goLiveMetricLabel => 'پیمانے کا نام';

  @override
  String get goLiveRegisterValue => 'رجسٹر کی قیمت';

  @override
  String get goLiveSystemValue => 'CampusCore کی قیمت';

  @override
  String get goLiveAddMetric => 'پیمانہ شامل کریں';

  @override
  String get goLiveRemoveMetric => 'ہٹائیں';

  @override
  String goLiveMetricsReady(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count پیمانے درج کرنے کے لیے تیار ہیں۔',
      one: '1 پیمانہ درج کرنے کے لیے تیار ہے۔',
    );
    return '$_temp0';
  }

  @override
  String get goLiveMetricsEmpty =>
      'دن درج کرنے سے پہلے کم از کم ایک پیمانہ شامل کریں۔';

  @override
  String get goLiveDayFieldsError =>
      'تاریخ، رجسٹر کا نام اور کم از کم ایک پیمانہ درکار ہے۔';

  @override
  String get goLiveMetricFieldsError => 'پیمانے کی کنجی اور نام درکار ہیں۔';

  @override
  String get goLiveMetricValuesError =>
      'قیمتیں صفر یا اس سے زیادہ پورے نمبروں میں درج کریں۔';

  @override
  String get goLiveMetricDuplicate =>
      'یہ پیمانے کی کنجی اس دن میں پہلے سے موجود ہے۔';

  @override
  String get goLiveMetricAdded => 'پیمانہ شامل ہو گیا۔';

  @override
  String get goLiveRecordDay => 'دن درج کریں';

  @override
  String get goLiveDaySaved => 'متوازی آزمائش کا دن درج ہو گیا۔';

  @override
  String goLiveDayLine(Object date, Object source) {
    return '$date · $source';
  }

  @override
  String get goLiveDayMatched => 'تمام پیمانے برابر ہیں۔';

  @override
  String goLiveDayVariance(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count فرق ملے۔',
      one: '1 فرق ملا۔',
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
    return '$label: رجسٹر $register، CampusCore $system، فرق $difference';
  }

  @override
  String get goLiveVariances => 'کھلے فرق';

  @override
  String get goLiveNoVariances => 'وضاحت کے لیے کوئی فرق نہیں۔';

  @override
  String get goLiveVarianceOpen => 'کھلا';

  @override
  String get goLiveVarianceResolved => 'حل شدہ';

  @override
  String get goLiveVarianceExplanation => 'وضاحت';

  @override
  String get goLiveResolveVariance => 'وضاحت محفوظ کریں';

  @override
  String get goLiveVarianceSaved => 'وضاحت محفوظ ہو گئی۔';

  @override
  String get goLiveExplanationRequired => 'وضاحت درکار ہے۔';

  @override
  String goLiveVarianceResolvedLine(Object at, Object by) {
    return 'وضاحت: $by · $at';
  }

  @override
  String get navSetupReadiness => 'سیٹ اپ کی تیاری';

  @override
  String get setupTitle => 'سیٹ اپ کی تیاری';

  @override
  String setupReadinessPercent(Object percent) {
    return 'سیٹ اپ کی تیاری $percent٪';
  }

  @override
  String setupNextStep(Object step) {
    return 'اگلا بہترین قدم: $step';
  }

  @override
  String get setupComplete =>
      'سیٹ اپ کے تمام مراحل مکمل ہیں۔ گو لائیو منظور کیا جا سکتا ہے۔';

  @override
  String get setupEmpty =>
      'ابھی کوئی سیٹ اپ مرحلہ درج نہیں۔ کیمپس سے شروع کریں۔';

  @override
  String get setupReadOnly =>
      'آپ سیٹ اپ کی پیش رفت دیکھ سکتے ہیں۔ ٹیننٹ ایڈمن مراحل بدل سکتا ہے۔';

  @override
  String get setupDenied => 'آپ کو سیٹ اپ کی تیاری دیکھنے کی اجازت نہیں۔';

  @override
  String get setupCached =>
      'محفوظ شدہ نقل دکھائی جا رہی ہے۔ آف لائن تبدیلیاں لوڈ نہیں ہو سکتیں۔';

  @override
  String get setupErrorOffline =>
      'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ نقل نہیں۔ دوبارہ کنیکٹ کریں۔';

  @override
  String get setupErrorPermission => 'آپ کو اس عمل کی اجازت نہیں۔';

  @override
  String get setupErrorNotFound => 'متعلقہ ریکارڈ نہیں ملا۔';

  @override
  String get setupErrorConflict => 'کوئی اصول یا تضاد اس تبدیلی کو روک گیا۔';

  @override
  String get setupErrorGeneric => 'درخواست مکمل نہیں ہو سکی۔';

  @override
  String get setupRetry => 'دوبارہ کوشش کریں';

  @override
  String get setupNote => 'نوٹ (اختیاری)';

  @override
  String get setupMarkDone => 'مکمل نشان زد کریں';

  @override
  String get setupSkip => 'چھوڑ دیں';

  @override
  String get setupReopen => 'دوبارہ کھولیں';

  @override
  String get setupSaved => 'سیٹ اپ مرحلہ محفوظ ہو گیا۔';

  @override
  String get setupSkipped => 'سیٹ اپ مرحلہ چھوڑ دیا گیا۔';

  @override
  String get setupReopened => 'سیٹ اپ مرحلہ دوبارہ کھل گیا۔';

  @override
  String get setupNoticeOffline =>
      'یہ ڈیوائس آف لائن ہے۔ تبدیلی قطار میں ہے اور دوبارہ کوشش ہوگی۔';

  @override
  String setupQueued(Object count) {
    return 'قطار میں تبدیلیاں: $count';
  }

  @override
  String get setupFlush => 'قطار میں تبدیلیاں بھیجیں';

  @override
  String get setupStillOffline =>
      'ابھی بھی آف لائن۔ تبدیلیاں اسی ڈیوائس پر رہیں گی۔';

  @override
  String get setupQueuedSent => 'قطار میں تبدیلیاں بھیج دی گئیں۔';

  @override
  String get setupStatusTodo => 'کھلا';

  @override
  String get setupStatusDone => 'مکمل';

  @override
  String get setupStatusSkipped => 'چھوڑ دیا';

  @override
  String get setupStepCampus => 'کیمپس';

  @override
  String get setupStepClasses => 'کلاسز اور سیکشنز';

  @override
  String get setupStepSubjects => 'مضامین';

  @override
  String get setupStepTeachers => 'اساتذہ';

  @override
  String get setupStepFeePlans => 'فیس پلانز';

  @override
  String get setupStepStudents => 'طلباء';

  @override
  String get setupStepIDCards => 'شناختی کارڈز';

  @override
  String get setupStepAttendance => 'حاضری';

  @override
  String get setupStepCommunication => 'رابطہ';

  @override
  String setupDependsOn(Object steps) {
    return 'ضرورت: $steps';
  }

  @override
  String setupUnlocks(Object steps) {
    return 'آگے کھلتا ہے: $steps';
  }

  @override
  String setupUpdatedBy(Object actor, Object at) {
    return '$actor نے $at پر نشان زد کیا';
  }

  @override
  String get setupConfigTitle => 'نمبرنگ، تاخیر فیس اور رسید ہیڈر';

  @override
  String get setupNumberingTitle => 'دستاویز نمبرنگ';

  @override
  String get setupNumberingAdmission => 'داخلہ نمبر';

  @override
  String get setupNumberingReceipt => 'رسید نمبر';

  @override
  String get setupNumberingVoucher => 'واؤچر نمبر';

  @override
  String get setupNumberingPattern => 'فارمیٹ';

  @override
  String get setupNumberingNext => 'اگلا نمبر';

  @override
  String setupNumberingExample(String example) {
    return 'زندہ مثال: $example';
  }

  @override
  String setupNumberingHelp(String year, String seq) {
    return 'سال کے لیے $year اور نمبر کے لیے $seq استعمال کریں۔';
  }

  @override
  String setupNumberingInvalid(String seq) {
    return 'ہر فارمیٹ میں $seq ایک بار ہونا چاہیے اور کوئی اور بریکٹ نہیں۔';
  }

  @override
  String get setupAdmissionNumberTooLong =>
      'داخلہ نمبر 40 حروف یا اس سے کم ہونے چاہئیں۔';

  @override
  String get setupLateFeeTitle => 'تاخیر فیس کا اصول';

  @override
  String get setupLateFeeEnabled => 'تاخیر فیس لیں';

  @override
  String get setupLateFeeGrace => 'رعایتی دن';

  @override
  String get setupLateFeeAmount => 'فیس کی رقم (روپے)';

  @override
  String get setupLateFeeFrequency => 'کتنی بار';

  @override
  String get setupLateFeeOneTime => 'ایک بار';

  @override
  String get setupLateFeeWeekly => 'ہر ہفتے';

  @override
  String get setupLateFeeMonthly => 'ہر ماہ';

  @override
  String setupLateFeeSummary(int grace, String amount, String frequency) {
    return '$grace رعایتی دنوں کے بعد: $amount $frequency';
  }

  @override
  String get setupLateFeeDisabled => 'تاخیر فیس بند ہے۔';

  @override
  String get setupReceiptHeaderTitle => 'رسید ہیڈر';

  @override
  String get setupReceiptNameLatin => 'اسکول کا نام (انگریزی)';

  @override
  String get setupReceiptNameUrdu => 'اسکول کا نام (اردو)';

  @override
  String get setupReceiptAddress => 'پتہ';

  @override
  String get setupReceiptFooter => 'فوٹر';

  @override
  String get setupReceiptPreviewTitle => 'رسید ہیڈر کا زندہ پیش منظر';

  @override
  String get setupReceiptPreviewPlaceholder => 'اسکول کا نام';

  @override
  String get setupReceiptPreviewReceipt => 'رسید';

  @override
  String get setupConfigSave => 'سیٹ اپ تفصیلات محفوظ کریں';

  @override
  String get setupConfigSaved =>
      'نمبرنگ، تاخیر فیس اور رسید ہیڈر محفوظ ہو گئے۔';

  @override
  String get setupConfigNoticeOffline =>
      'یہ ڈیوائس آف لائن ہے۔ ترتیب کی تبدیلی قطار میں ہے اور دوبارہ کوشش ہوگی۔';

  @override
  String get setupConfigInvalidAmount => 'روپوں میں درست فیس رقم درج کریں۔';

  @override
  String get setupConfigInvalidGrace => 'رعایتی دن 0 سے 60 تک پورے نمبر ہوں۔';

  @override
  String get setupConfigInvalidNext =>
      'اگلا نمبر 1 سے 999999999 تک پورا نمبر ہو۔';

  @override
  String goLiveBlockerSetup(String step) {
    return 'سیٹ اپ مرحلہ مکمل نہیں: $step';
  }

  @override
  String get crashTitle => 'کریش رپورٹس';

  @override
  String get crashStartupBody =>
      'کیمپس کور مقامی تشخیصی لاگ رکھتا ہے۔ آپ کی اجازت سے یہ مسائل حل کرنے کے لیے ذاتی معلومات ہٹا کر کریش رپورٹس بھی بھیج سکتا ہے۔ اس میں کوئی ذاتی، اسکولی یا مالی معلومات شامل نہیں ہوتیں۔ آپ اسے بعد میں ترتیبات سے بدل سکتے ہیں۔';

  @override
  String get crashAllow => 'کریش رپورٹس کی اجازت دیں';

  @override
  String get crashDeny => 'نہ بھیجیں';

  @override
  String get crashSaveError => 'کریش رپورٹ کا انتخاب محفوظ نہیں ہو سکا۔';

  @override
  String get crashPanelTitle => 'کریش رپورٹس اور تشخیص';

  @override
  String get crashClearLog => 'لاگ صاف کریں';

  @override
  String get crashRefresh => 'تازہ کریں';

  @override
  String get crashUnavailable =>
      'ورک اسپیس کھلنے کے بعد کریش رپورٹ کی ترتیبات دستیاب ہوں گی۔';

  @override
  String get crashConsentPrompt =>
      'کریش رپورٹس بند ہیں۔ منتخب کریں کہ کیمپس کور مسائل حل کرنے کے لیے ذاتی معلومات ہٹا کر کریش رپورٹس بھیج سکتا ہے یا نہیں۔';

  @override
  String get crashConsentAllowed =>
      'کریش رپورٹس کی اجازت ہے۔ صرف صاف شدہ بلڈ، خرابی کی قسم اور اسٹیک متن بھیجا جاتا ہے۔';

  @override
  String get crashConsentOff => 'کریش رپورٹس بند ہیں۔ کچھ نہیں بھیجا جاتا۔';

  @override
  String get crashReadChoiceError => 'کریش رپورٹ کا انتخاب پڑھا نہیں جا سکا۔';

  @override
  String get crashReadLogsError => 'کریش لاگز پڑھے نہیں جا سکے۔';

  @override
  String get crashClearError => 'کریش لاگز صاف نہیں ہو سکے۔';

  @override
  String get crashLoadingLog => 'کریش لاگ لوڈ ہو رہا ہے...';

  @override
  String get crashNoLocal => 'ابھی کوئی مقامی کریش ریکارڈ نہیں۔';

  @override
  String get crashNoSent => 'ابھی کوئی کریش رپورٹ نہیں بھیجی گئی۔';

  @override
  String get crashLocalLog => 'مقامی کریش لاگ';

  @override
  String get crashSentLog => 'بھیجی گئی کریش رپورٹس';

  @override
  String crashBuildLabel(String build) {
    return 'بلڈ $build';
  }

  @override
  String crashTypeLabel(String type) {
    return 'قسم: $type';
  }

  @override
  String crashReasonLabel(String reason) {
    return 'وجہ: $reason';
  }

  @override
  String get settingsProfileTitle => 'ترتیبات پروفائل';

  @override
  String get settingsProfileIntro =>
      'غیر خفیہ ترجیحات، شارٹ کٹس اور لے آؤٹ برآمد یا درآمد کریں۔ فائلوں میں پاس ورڈ، چابیاں یا اسکولی معلومات کبھی شامل نہیں ہوتیں۔';

  @override
  String get settingsProfilePathLabel => 'پروفائل فائل کا راستہ';

  @override
  String get settingsProfileBrowse => 'براؤز کریں';

  @override
  String get settingsProfileExport => 'برآمد کریں';

  @override
  String get settingsProfilePreview => 'درآمد کا پیش منظر';

  @override
  String get settingsProfileExportPathError =>
      'برآمد کے لیے فائل کا راستہ درج کریں۔';

  @override
  String get settingsProfileWriteError =>
      'ترتیبات پروفائل فائل لکھی نہیں جا سکی۔';

  @override
  String settingsProfileExported(String path) {
    return 'ترتیبات پروفائل $path پر برآمد ہو گیا۔';
  }

  @override
  String get settingsProfilePreviewPathError =>
      'درآمد کا پیش منظر دیکھنے کے لیے فائل کا راستہ درج کریں۔';

  @override
  String get settingsProfileReadError =>
      'ترتیبات پروفائل فائل پڑھی نہیں جا سکی۔';

  @override
  String get settingsProfileStoredReadError =>
      'محفوظ شدہ سیٹنگز پڑھی نہیں جا سکیں۔ طے شدہ اقدار استعمال ہو رہی ہیں۔';

  @override
  String get settingsProfileSaveError =>
      'درآمد شدہ ترتیبات پروفائل محفوظ نہیں ہو سکا۔';

  @override
  String get settingsProfileImported => 'ترتیبات پروفائل درآمد ہو گیا۔';

  @override
  String get settingsProfileCancelled => 'درآمد منسوخ ہو گئی۔';

  @override
  String get settingsProfileChangesTitle => 'درآمد کی تبدیلیاں';

  @override
  String get settingsProfileConfirm => 'درآمد کی تصدیق کریں';

  @override
  String get settingsProfileNoChanges => 'درآمد کے لیے کوئی تبدیلی نہیں۔';

  @override
  String get settingsProfileClosePreview => 'پیش منظر بند کریں';

  @override
  String get settingsProfilePickerTitle => 'ترتیبات پروفائل منتخب کریں';

  @override
  String get settingsProfilePickerUp => 'ایک فولڈر اوپر';

  @override
  String get settingsProfilePickerOpenError => 'یہ فولڈر کھلا نہیں جا سکا۔';

  @override
  String get settingsProfilePickerEmpty => 'اس فولڈر میں کوئی .json فائل نہیں۔';

  @override
  String get settingsProfileEmptyValue => 'خالی';

  @override
  String get settingsProfileKindAdded => 'شامل';

  @override
  String get settingsProfileKindChanged => 'تبدیل';

  @override
  String get settingsProfileKindRemoved => 'ہٹایا گیا';

  @override
  String get settingsProfileErrorNotAllowed =>
      'فائل میں کوئی کلید یا عمل شامل ہے جس کی اجازت نہیں۔';

  @override
  String get settingsProfileErrorInvalidValue =>
      'فائل میں کوئی غیر معاون قدر ہے۔';

  @override
  String get settingsProfileErrorTooManyEntries =>
      'فائل کے ایک حصے میں بہت زیادہ اندراجات ہیں۔';

  @override
  String get settingsProfileErrorTooLarge => 'ترتیبات پروفائل فائل بہت بڑی ہے۔';

  @override
  String get settingsProfileErrorInvalidJson =>
      'ترتیبات پروفائل درست JSON نہیں ہے۔';

  @override
  String get settingsProfileErrorInvalidShape =>
      'ترتیبات پروفائل کی ساخت معاون نہیں ہے۔';

  @override
  String get settingsProfileErrorUnknownField =>
      'ترتیبات پروفائل میں نامعلوم اعلیٰ سطحی فیلڈ ہے۔';

  @override
  String get settingsProfileErrorWrongFormat =>
      'ترتیبات پروفائل کا فارمیٹ معاون نہیں ہے۔';

  @override
  String get settingsProfileErrorUnsupportedVersion =>
      'ترتیبات پروفائل کا ورژن معاون نہیں ہے۔';

  @override
  String get osLimitUnsupportedOs => 'یہ آپریٹنگ سسٹم معاون نہیں ہے۔';

  @override
  String get osLimitUnsupportedArch => 'اس ایپ کے لیے 64 بٹ ڈیوائس درکار ہے۔';

  @override
  String get osLimitTooOld => 'یہ آپریٹنگ سسٹم ورژن بہت پرانا ہے۔';

  @override
  String get osLimitHardwareMissing =>
      'اس ڈیوائس میں معاون بائیومیٹرک ہارڈویئر نہیں ہے۔';

  @override
  String get osAboutTitle => 'اس ڈیوائس پر تعارف محدود ہے';

  @override
  String get osSettingsProfileTitle => 'ترتیبات پروفائل دستیاب نہیں';

  @override
  String get osCrashReportingTitle => 'اس ڈیوائس پر کریش رپورٹنگ محدود ہے';

  @override
  String get osDeepLinksTitle => 'لنکس دستیاب نہیں';

  @override
  String get osNotificationPreferencesTitle => 'اطلاعات کی ترجیحات دستیاب نہیں';

  @override
  String get osBiometricAppLockTitle => 'بائیومیٹرک ان لاک دستیاب نہیں';

  @override
  String get osAboutBody =>
      'مدد یا حیثیت کے صفحے کا استعمال کریں، یا سپورٹ سے رابطہ کریں۔';

  @override
  String get osSettingsProfileBody =>
      'برآمد اور درآمد بند ہیں۔ اس سیشن میں تھیم اور زبان اب بھی کام کرتے ہیں۔';

  @override
  String get osCrashReportingBody =>
      'کریش رپورٹس نہیں بھیجی جاتیں۔ صرف مقامی تشخیصی لاگ رکھا جاتا ہے۔';

  @override
  String get osDeepLinksBody =>
      'اس ڈیوائس پر کیمپس کور لنکس نہیں کھل سکتے۔ اسکرین کو دستی طور پر کھولیں۔';

  @override
  String get osNotificationPreferencesBody =>
      'الرٹس اب بھی ایپ کی فہرست میں دکھائی دیتے ہیں۔';

  @override
  String get osBiometricAppLockBody =>
      'PIN اور ریکوری کوڈ سے ان لاک اب بھی کام کرتا ہے۔';

  @override
  String get osAboutAlternative =>
      'مدد یا حیثیت کے صفحے کا استعمال کریں، یا سپورٹ سے رابطہ کریں۔';

  @override
  String get osSettingsProfileAlternative =>
      'ترجیحات دستی طور پر مقرر کریں۔ تھیم اور زبان اس سیشن میں اب بھی کام کرتے ہیں۔';

  @override
  String get osCrashReportingAlternative => 'نیچے مقامی تشخیصی لاگ کھولیں۔';

  @override
  String get osDeepLinksAlternative => 'اسکرین کو دستی طور پر کھولیں۔';

  @override
  String get osNotificationPreferencesAlternative =>
      'ایپ کے اندر اطلاعات پڑھتے رہیں۔';

  @override
  String get osBiometricAppLockAlternative => 'PIN یا ریکوری کوڈ استعمال کریں۔';

  @override
  String get osAboutDialogTitle => 'CampusCore کے بارے میں';

  @override
  String get osAboutNoticeHeading => 'اس ڈیوائس پر تعارف دستیاب نہیں';

  @override
  String get osAboutNoticeUnsupportedOs =>
      'یہ پلیٹ فارم CampusCore کے لیے سپورٹڈ نہیں ہے۔ Windows، Android، iOS یا macOS کی سپورٹڈ ڈیوائس استعمال کریں۔';

  @override
  String get osAboutNoticeUnsupportedArch =>
      'CampusCore کے لیے 64-bit ڈیوائس درکار ہے۔ یہ ڈیوائس 32-bit پلیٹ فارم بتاتی ہے۔';

  @override
  String get osAboutNoticeTooOld =>
      'یہ آپریٹنگ سسٹم سپورٹڈ ورژن سے پرانا ہے۔ تعارف اور سسٹم معلومات کے لیے آپریٹنگ سسٹم اپ ڈیٹ کریں۔';

  @override
  String get osAboutNoticeHardwareMissing =>
      'اس ڈیوائس میں اس فیچر کے لیے درکار ہارڈویئر نہیں ہے۔';

  @override
  String get osAboutNoticeAlternative =>
      'اس ڈیوائس کے لیے اپنے اسکول کے ایڈمنسٹریٹر سے رابطہ کریں۔';

  @override
  String get osNotificationDialogTitle => 'اطلاعات کی ترجیحات';

  @override
  String get osNotificationNoticeHeading =>
      'اس ڈیوائس پر اطلاعات کی ترجیحات دستیاب نہیں';

  @override
  String get osNotificationNoticeMessage =>
      'یہ آپریٹنگ سسٹم اس فیچر کو سپورٹ نہیں کرتا۔ الرٹس ایپ کے اندر دکھائی دیتے رہیں گے۔';

  @override
  String get osNotificationNoticeAlternative => 'ایپ کے اندر الرٹس دیکھتے رہیں';

  @override
  String get osDeepLinkDialogTitle => 'کیمپس کور لنک';

  @override
  String get osDeepLinksInvalidMessage =>
      'یہ لنک درست نہیں ہے یا اس کی مدت ختم ہو چکی ہے۔ اسکرین کو دستی طور پر کھولیں۔';

  @override
  String get crashExportLog => 'لاگ ایکسپورٹ کریں';

  @override
  String crashExportSaved(String path) {
    return 'صاف شدہ لاگ $path پر محفوظ کر دیا گیا۔';
  }

  @override
  String get crashExportError => 'کریش لاگ ایکسپورٹ نہیں ہو سکا۔';

  @override
  String crashDurationLabel(int ms) {
    return 'وقت: $ms ملی سیکنڈ';
  }

  @override
  String get crashPolicyTitle => 'کریش پالیسی';

  @override
  String get crashPolicyCardTitle => 'کریش رپورٹنگ پالیسی';

  @override
  String get crashPolicyBody =>
      'کیمپس کور کو اس اسکول سے ذاتی معلومات ہٹا کر کریش رپورٹس وصول کرنے کی اجازت دیں۔ رپورٹس میں صرف بلڈ، خرابی کی قسم اور صاف شدہ اسٹیک متن ہوتا ہے۔ کوئی ذاتی، اسکولی یا مالی معلومات نہیں بھیجی جاتیں۔';

  @override
  String get crashPolicyAllowTitle => 'کریش اپ لوڈز کی اجازت دیں';

  @override
  String get crashPolicyAllowed => 'اس اسکول کے لیے کریش رپورٹنگ کی اجازت ہے۔';

  @override
  String get crashPolicyOff => 'اس اسکول کے لیے کریش رپورٹنگ بند ہے۔';

  @override
  String get crashPolicyReadOnly =>
      'صرف پڑھنے کی اجازت۔ کریش پالیسی کے انتظام کی اجازت والا پلیٹ فارم آپریٹر اسے بدل سکتا ہے۔';

  @override
  String get crashPolicyImmediateNote =>
      'اپ لوڈ راستہ تبدیلی فوراً لاگو کرتا ہے۔ کلائنٹ اگلی بار شروع ہونے پر پالیسی پڑھتے ہیں۔';

  @override
  String get crashPolicySave => 'پالیسی محفوظ کریں';

  @override
  String get crashPolicySavedAllowed =>
      'اس اسکول کے لیے کریش رپورٹنگ کی اجازت دی گئی۔';

  @override
  String get crashPolicySavedOff =>
      'اس اسکول کے لیے کریش رپورٹنگ بند کر دی گئی۔';

  @override
  String get crashPolicyDeniedTitle => 'رسائی سے انکار';

  @override
  String get crashPolicyPermissionRequired => 'کریش پالیسی کی اجازت درکار ہے۔';

  @override
  String get crashPolicyRecheck => 'رسائی دوبارہ چیک کریں';

  @override
  String get crashPolicyOfflineTitle => 'کنسول API آف لائن ہے';

  @override
  String get crashPolicyOfflineBody =>
      'کنکشن چیک کر کے دوبارہ کوشش کریں۔ پالیسی کی کوئی تبدیلی محفوظ نہیں ہوئی۔';

  @override
  String get crashPolicyApiUnreachable => 'کنسول API تک رسائی نہیں ہو رہی۔';

  @override
  String get crashPolicyLoadErrorTitle => 'کریش رپورٹنگ پالیسی لوڈ نہیں ہو سکی';

  @override
  String get crashPolicySomethingWrong => 'کچھ غلط ہو گیا۔';

  @override
  String get crashPolicyLoadError => 'کریش رپورٹنگ پالیسی لوڈ کرنے میں ناکامی۔';

  @override
  String get crashPolicySaveError => 'کریش رپورٹنگ پالیسی محفوظ نہیں ہو سکی۔';

  @override
  String get crashPolicyRetry => 'دوبارہ کوشش کریں';

  @override
  String get navDefaulters => 'فیس فالو اپ';

  @override
  String get defaulterTitle => 'فیس فالو اپ';

  @override
  String get defaulterSubtitle =>
      'عمر رسیدگی، شائستہ یاد دہانی، کال ٹاسک اور ادائیگی کے وعدے';

  @override
  String get defaulterReadOnly =>
      'صرف پڑھنے کی اجازت۔ فیس فالو اپ کی اجازت والا صارف یاد دہانی بھیج سکتا ہے اور وعدے درج کر سکتا ہے۔';

  @override
  String get defaulterOfflineBanner =>
      'آخری لوڈ کردہ فہرست دکھائی جا رہی ہے۔ یہ ڈیوائس آف لائن ہے۔';

  @override
  String defaulterQueuedBanner(int count) {
    return 'سنک ہونے والی تبدیلیاں: $count۔';
  }

  @override
  String get defaulterFlush => 'انتظار میں تبدیلیاں سنک کریں';

  @override
  String get defaulterFlushDone => 'انتظار میں تبدیلیاں سنک ہو گئیں۔';

  @override
  String get defaulterRefresh => 'تازہ کریں';

  @override
  String get defaulterQueuedNotice =>
      'اس ڈیوائس پر محفوظ ہو گیا۔ کنکشن واپس آنے پر سنک ہو گا۔';

  @override
  String defaulterSavedStage(String stage) {
    return '$stage درج ہو گیا۔';
  }

  @override
  String get defaulterSavedPromise => 'ادائیگی کا وعدہ محفوظ ہو گیا۔';

  @override
  String defaulterSavedDecision(String decision) {
    return 'وعدہ $decision کے طور پر درج ہو گیا۔';
  }

  @override
  String get defaulterErrorTitle => 'فیس فالو اپ لوڈ نہیں ہو سکا';

  @override
  String get defaulterErrorOffline => 'یہ ڈیوائس سرور تک نہیں پہنچ سکتی۔';

  @override
  String get defaulterErrorPermission =>
      'آپ کو فیس فالو اپ کھولنے کی اجازت نہیں ہے۔';

  @override
  String get defaulterErrorNotFound => 'یہ ریکارڈ اس برانچ میں نہیں ملا۔';

  @override
  String get defaulterErrorConflict =>
      'یہ تبدیلی موجودہ ریکارڈ سے متصادم ہے۔ تازہ کریں اور دوبارہ کوشش کریں۔';

  @override
  String get defaulterErrorGeneric => 'درخواست مکمل نہیں ہو سکی۔';

  @override
  String get defaulterEmptyTitle => 'فیس کا کوئی بقایا نہیں';

  @override
  String get defaulterEmptyBody =>
      'اس برانچ میں کوئی واجب الادا بقایا نہیں ہے۔';

  @override
  String get defaulterFamilyFallback => 'خاندان';

  @override
  String get defaulterTotalLabel => 'کل بقایا';

  @override
  String defaulterOldestDue(String date) {
    return 'سب سے پرانا کھلا چارج: $date';
  }

  @override
  String defaulterDaysOverdue(int days) {
    return '$days دن تاخیر';
  }

  @override
  String get defaulterBucketCurrent => 'آج یا بعد میں واجب';

  @override
  String get defaulterBucket1to7 => '1-7 دن';

  @override
  String get defaulterBucket8to30 => '8-30 دن';

  @override
  String get defaulterBucket31to60 => '31-60 دن';

  @override
  String get defaulterBucket61plus => '61+ دن';

  @override
  String get defaulterStageReminder => 'یاد دہانی';

  @override
  String get defaulterStageCall => 'کال';

  @override
  String get defaulterStageMeeting => 'ملاقات';

  @override
  String get defaulterStageNone => 'کوئی کارروائی واجب نہیں';

  @override
  String defaulterCurrentStage(String stage) {
    return 'آخری مرحلہ: $stage';
  }

  @override
  String defaulterNextStage(String stage) {
    return 'اگلا قدم: $stage';
  }

  @override
  String get defaulterActionReminder => 'یاد دہانی بھیجیں';

  @override
  String get defaulterActionCall => 'کال ٹاسک بنائیں';

  @override
  String get defaulterActionMeeting => 'ملاقات طے کریں';

  @override
  String defaulterRecordStageTitle(String stage) {
    return '$stage درج کریں';
  }

  @override
  String get defaulterStageMessageLabel => 'پیغام (باوقار الفاظ)';

  @override
  String get defaulterStageToneHint =>
      'شرمندہ کرنے یا دھمکی کے الفاظ استعمال نہ کریں۔ سرور انہیں مسترد کرتا ہے۔';

  @override
  String get defaulterStageMessageRequired => 'پیغام درج کریں۔';

  @override
  String get defaulterDefaultMessageReminder =>
      'السلام علیکم۔ یہ اسکول فیس کے بقایا کی شائستہ یاد دہانی ہے۔ اگر ادائیگی ہو چکی ہے تو اس پیغام کو نظر انداز کریں۔ شکریہ۔';

  @override
  String get defaulterDefaultMessageCall =>
      'السلام علیکم۔ اسکول فیس کے بقایا کے لیے آسانی سے ادائیگی کے منصوبے پر بات کرنے کے لیے ہم مختصر فون کال کرنا چاہیں گے۔ براہ کرم مناسب وقت بتائیں۔ شکریہ۔';

  @override
  String get defaulterDefaultMessageMeeting =>
      'السلام علیکم۔ اسکول فیس کے بقایا کا جائزہ لینے اور آپ کے خاندان کے لیے ادائیگی کا منصوبہ طے کرنے کے لیے ہم آپ کی سہولت کے مطابق مختصر ملاقات چاہیں گے۔ شکریہ۔';

  @override
  String get defaulterPromiseOpen => 'وعدہ کھلا';

  @override
  String get defaulterPromiseKept => 'وعدہ پورا ہوا';

  @override
  String get defaulterPromiseBroken => 'وعدہ ٹوٹا';

  @override
  String get defaulterPromiseCancelled => 'وعدہ منسوخ';

  @override
  String defaulterPromiseLabel(String amount, String date) {
    return 'وعدہ $amount بمطابق $date';
  }

  @override
  String get defaulterCreatePromise => 'ادائیگی کا وعدہ';

  @override
  String get defaulterPromiseAmountLabel => 'وعدے کی رقم';

  @override
  String get defaulterPromiseDateLabel => 'وعدے کی تاریخ (YYYY-MM-DD)';

  @override
  String get defaulterPromiseNoteLabel => 'نوٹ (اختیاری)';

  @override
  String get defaulterPromiseInvalidAmount =>
      'دو اعشاریوں تک مثبت رقم درج کریں۔';

  @override
  String get defaulterPromiseInvalidDate =>
      'تاریخ YYYY-MM-DD کی صورت میں درج کریں۔';

  @override
  String get defaulterPromiseNoteRequired => 'مختصر وجہ درج کریں۔';

  @override
  String get defaulterMarkKept => 'پورا ہوا درج کریں';

  @override
  String get defaulterMarkBroken => 'ٹوٹا درج کریں';

  @override
  String get defaulterCancelPromise => 'وعدہ منسوخ کریں';

  @override
  String get defaulterDecisionNoteLabel => 'وجہ یا نوٹ';

  @override
  String defaulterDecisionTitle(String decision) {
    return 'وعدہ $decision درج کریں';
  }

  @override
  String get defaulterCallTasksTitle => 'کال اور ملاقات کے ٹاسک';

  @override
  String defaulterCallTaskItem(String stage, String student) {
    return '$student کے لیے $stage ٹاسک';
  }

  @override
  String defaulterSummary(int families, int tasks) {
    return 'خاندان: $families · کھلے ٹاسک: $tasks';
  }

  @override
  String get defaulterOpenPromiseLabel => 'کھلا وعدہ';

  @override
  String get defaulterNoNextStage => 'اگلا کوئی قدم واجب نہیں';

  @override
  String get navWorkspace => 'ڈیسک ٹاپ ورک اسپیس';

  @override
  String get workspaceTitle => 'ڈیسک ٹاپ ورک اسپیس';

  @override
  String get workspaceSubtitle =>
      'ورک اسپیس کو محفوظ طریقے سے منتقل کریں، اسٹوریج بجٹ دیکھیں اور پہلی ہم آہنگی کی پیش رفت دیکھیں۔';

  @override
  String get workspaceReadOnlyNote =>
      'آپ یہ اسکرین دیکھ سکتے ہیں۔ ورک اسپیس بدلنے یا فائلیں ہٹانے کے لیے ٹیننٹ ایڈمن کردار درکار ہے۔';

  @override
  String get workspaceLoadErrorTitle => 'ورک اسپیس کی تفصیل لوڈ نہیں ہوئی';

  @override
  String get workspaceLoadErrorBody =>
      'مقامی ورک اسپیس پڑھا نہیں جا سکا۔ آپ کا محفوظ کام اس ڈیوائس پر محفوظ ہے۔';

  @override
  String get workspaceRelocationTitle => 'ورک اسپیس کی منتقلی';

  @override
  String get workspaceRelocationBody =>
      'فولڈر کاپی ہوتا ہے، جانچا جاتا ہے اور پوائنٹر سے بدلا جاتا ہے۔ پرانی کاپی ری اسٹارٹ کے بعد آپ کے ہٹانے تک رہتی ہے۔';

  @override
  String get workspaceCurrentPath => 'موجودہ راستہ';

  @override
  String get workspaceTargetLabel => 'نیا فولڈر';

  @override
  String get workspaceTargetHint => 'نئے یا خالی فولڈر کا مکمل راستہ';

  @override
  String get workspaceRelocateAction => 'ورک اسپیس منتقل کریں';

  @override
  String get workspaceTargetRequired => 'نیا فولڈر درج کریں۔';

  @override
  String get workspaceRelocationSuccess =>
      'ورک اسپیس منتقل ہو گئی۔ نیا فولڈر کھولنے کے لیے ایپ دوبارہ شروع کریں۔';

  @override
  String workspacePendingCopy(String path) {
    return 'پرانی کاپی: $path';
  }

  @override
  String get workspaceFinalizeOldCopy => 'پرانی کاپی ہٹائیں';

  @override
  String get workspaceRestartTitle => 'ایپ دوبارہ شروع کریں';

  @override
  String get workspaceRestartBody =>
      'ورک اسپیس کا راستہ بدل گیا ہے۔ نیا فولڈر استعمال کرنے کے لیے ایپ دوبارہ شروع کریں۔';

  @override
  String get workspaceRestartAction => 'ابھی دوبارہ شروع کریں';

  @override
  String workspaceActionFailed(String code) {
    return 'کارروائی ناکام: $code';
  }

  @override
  String get workspaceStorageTitle => 'اسٹوریج بجٹ';

  @override
  String get workspaceStorageBody =>
      'پرانے میڈیا پہلے ہٹائے جاتے ہیں۔ غیر ہم آہنگ یا قطار میں موجود منسلکات اور دیگر فولڈر کبھی نہیں ہٹائے جاتے۔';

  @override
  String workspaceStorageSummary(String used, String budget) {
    return '$used استعمال، $budget میں سے';
  }

  @override
  String workspaceStorageProtected(String protected, String reclaimable) {
    return 'محفوظ: $protected · ہٹانے کے قابل: $reclaimable';
  }

  @override
  String workspaceStorageShortfall(String amount) {
    return '$amount کم ہے۔ محفوظ یا حالیہ فائلیں نہیں ہٹائی گئیں۔';
  }

  @override
  String get workspacePrefetchOrder => 'پیشگی لوڈ کی ترتیب';

  @override
  String get workspaceEnforceStorageAction => 'سرد میڈیا ابھی ہٹائیں';

  @override
  String get workspacePriorityToday => 'آج';

  @override
  String get workspacePriorityFees => 'فیس';

  @override
  String get workspacePriorityPeople => 'افراد';

  @override
  String get workspacePriorityHistory => 'تاریخ';

  @override
  String get workspaceFirstSyncTitle => 'پہلی ہم آہنگی';

  @override
  String get workspaceFirstSyncBody =>
      'آج کی کلاسیں، فیس اور افراد پہلے آتے ہیں۔ تاریخ بعد میں آتی ہے۔';

  @override
  String get workspaceFirstSyncEmpty =>
      'اس ڈیوائس پر ابھی کوئی پہلی ہم آہنگی محفوظ نہیں ہے۔';

  @override
  String get workspaceFirstSyncComplete => 'پہلی ہم آہنگی مکمل';

  @override
  String get workspaceFirstSyncInProgress => 'پہلی ہم آہنگی جاری';

  @override
  String workspaceFirstSyncCursor(
    String cursor,
    String applied,
    String skipped,
  ) {
    return 'کرسر $cursor · لاگو $applied · چھوڑے $skipped';
  }

  @override
  String workspaceFirstSyncSize(String size) {
    return 'حجم کا اندازہ: $size';
  }

  @override
  String get multiBranchDelegationTitle => 'برانچ مینیجر اختیارات';

  @override
  String get multiBranchDelegationHelp =>
      'منتخب کریں کہ برانچ مینیجر کون سے سیٹنگ شعبے بدل سکتے ہیں۔ سپر ایڈمن کسی قطار کو مقفل کر سکتا ہے۔';

  @override
  String get multiBranchDelegationEmpty => 'کوئی سیٹنگ شعبہ درج نہیں ہے۔';

  @override
  String get multiBranchDelegationAdminOnly => 'صرف ایڈمن';

  @override
  String get multiBranchDelegationDelegable => 'قابل تفویض';

  @override
  String get multiBranchDelegationLocked => 'سپر ایڈمن نے مقفل کیا';

  @override
  String multiBranchDelegationLockedBy(String actor) {
    return 'مقفل کنندہ: $actor';
  }

  @override
  String multiBranchDelegationMode(String mode) {
    return 'برانچ مینیجرز: $mode';
  }

  @override
  String get multiBranchDelegationSaved => 'تفویض میٹرکس اپ ڈیٹ ہو گئی۔';

  @override
  String get multiBranchAreaBranding => 'برانڈنگ اور شناخت';

  @override
  String get multiBranchAreaStaff => 'عملہ اور کردار';

  @override
  String get multiBranchAreaFees => 'فیس اور مالیات';

  @override
  String get multiBranchAreaAdmissions => 'داخلے';

  @override
  String get multiBranchAreaAcademics => 'تعلیم اور ٹائم ٹیبل';

  @override
  String get multiBranchAreaAttendance => 'حاضری';

  @override
  String get multiBranchAreaCommunication => 'اطلاعات اور رابطہ';

  @override
  String get multiBranchAreaTransport => 'ٹرانسپورٹ';

  @override
  String get multiBranchAreaHostel => 'ہاسٹل';

  @override
  String get multiBranchAreaPolicies => 'پالیسیاں اور رضامندی';

  @override
  String get multiBranchLockRow => 'قطار مقفل کریں';

  @override
  String get multiBranchUnlockRow => 'قطار کھولیں';

  @override
  String get multiBranchLockReason => 'اس تبدیلی کی وجہ';

  @override
  String get multiBranchLockReasonRequired => 'وجہ درج کریں۔';

  @override
  String get multiBranchRowLocked => 'قطار مقفل ہو گئی۔';

  @override
  String get multiBranchRowUnlocked => 'قطار کھل گئی۔';

  @override
  String get multiBranchDelegationUnlocked => 'تبدیلی کے لیے کھلا';

  @override
  String get multiBranchCancel => 'منسوخ کریں';

  @override
  String get navOfflinePlatform => 'آف لائن پلیٹ فارم';

  @override
  String get offlinePlatformTitle => 'آف لائن پلیٹ فارم';

  @override
  String get offlinePlatformSubtitle =>
      'آف لائن درجہ بندی رجسٹری، اردو تلاش، رجسٹر اور شناختی کارڈ او سی آر، اور ڈیوائس تیاری کا خود ٹیسٹ۔';

  @override
  String get offlinePlatformReadOnly =>
      'صرف پڑھنے کی اجازت: آپ کا کردار یہ صفحہ دیکھ سکتا ہے مگر تبدیل نہیں کر سکتا۔';

  @override
  String get offlineRetry => 'دوبارہ کوشش کریں';

  @override
  String get offlineErrorGeneric => 'درخواست مکمل نہیں ہو سکی۔';

  @override
  String get offlineErrorOffline =>
      'یہ ڈیوائس آف لائن ہے اور کوئی محفوظ رپورٹ موجود نہیں۔ دوبارہ کنکشن جوڑ کر کوشش کریں۔';

  @override
  String get offlineDenied =>
      'اس صفحے کے لیے آف لائن پلیٹ فارم پڑھنے کی اجازت درکار ہے۔';

  @override
  String get offlineTierRegistryTitle => 'آف لائن درجہ بندی رجسٹری';

  @override
  String offlineTierCounts(int t1, int t2, int t3) {
    return 'T1 آف لائن: $t1 · T2 قطار میں: $t2 · T3 صرف آن لائن: $t3';
  }

  @override
  String get offlineTierSearchHint => 'فیچر تلاش کریں (اردو یا انگریزی)';

  @override
  String get offlineTierEmpty => 'اس تلاش سے کوئی فیچر نہیں ملا۔';

  @override
  String get offlineSearchTitle => 'آن ڈیوائس اردو تلاش';

  @override
  String get offlineSearchHint =>
      'چھوٹی املا کی غلطی چلے گی؛ تلاش آف لائن چلتی ہے۔';

  @override
  String get offlineOcrTitle => 'رجسٹر اور شناختی کارڈ او سی آر';

  @override
  String get offlineOcrHelp =>
      'دستاویز کو اسی ڈیوائس یا ایج نوڈ پر پڑھیں، ہر خانہ دیکھیں اور تصدیق کریں۔';

  @override
  String get offlineOcrKindLabel => 'دستاویز کی قسم';

  @override
  String get offlineOcrKindRegister => 'رجسٹر';

  @override
  String get offlineOcrKindCnic => 'شناختی کارڈ';

  @override
  String get offlineOcrScan => 'دستاویز پڑھیں';

  @override
  String get offlineOcrNoEngine => 'اس ڈیوائس پر او سی آر انجن منسلک نہیں ہے۔';

  @override
  String get offlineOcrNoFields =>
      'پڑھنے کے قابل کوئی خانہ نہیں ملا۔ تصویر دیکھ کر دوبارہ کوشش کریں۔';

  @override
  String offlineOcrConfidence(int confidence) {
    return 'اعتماد $confidence%';
  }

  @override
  String get offlineOcrConfirmField => 'میں نے یہ خانہ دیکھ لیا';

  @override
  String get offlineOcrCorrectValue => 'درست قیمت';

  @override
  String get offlineOcrNeedsReview =>
      'کم اعتماد: تصدیق سے پہلے یہ خانہ دیکھیں۔';

  @override
  String get offlineOcrConfirm => 'خانے تصدیق کریں';

  @override
  String get offlineOcrConfirmAll =>
      'محفوظ کرنے سے پہلے ہر خانے کی تصدیق کریں۔';

  @override
  String get offlineOcrSaved => 'او سی آر خانے تصدیق اور محفوظ ہو گئے۔';

  @override
  String get offlineOcrQueued =>
      'مقامی طور پر محفوظ اور ہم وقت سازی کے لیے قطار میں۔';

  @override
  String get offlineFieldName => 'نام';

  @override
  String get offlineFieldGuardian => 'والد یا سرپرست';

  @override
  String get offlineFieldAdmissionNo => 'داخلہ نمبر';

  @override
  String get offlineFieldClass => 'کلاس';

  @override
  String get offlineFieldCnic => 'شناختی کارڈ نمبر';

  @override
  String get offlineFieldDob => 'تاریخ پیدائش';

  @override
  String get offlineFieldAddress => 'پتہ';

  @override
  String get offlineSelfTestTitle => 'آف لائن صلاحیت کا خود ٹیسٹ';

  @override
  String get offlineSelfTestHelp =>
      'آٹھ جانچیں چلاتا ہے؛ بغیر دیکھی گئی جانچ کے کوئی سروس صحت مند نہیں کہلاتی۔';

  @override
  String get offlineSelfTestRun => 'خود ٹیسٹ چلائیں';

  @override
  String get offlineSelfTestSubmit => 'رپورٹ محفوظ کریں';

  @override
  String get offlineSelfTestNoProbes =>
      'اس ڈیوائس پر خود ٹیسٹ کی جانچیں منسلک نہیں ہیں۔';

  @override
  String get offlineSelfTestEmpty => 'ابھی کوئی خود ٹیسٹ نہیں چلا۔';

  @override
  String get offlineSelfTestHealthy => 'تمام جانچیں کامیاب ہیں۔';

  @override
  String get offlineSelfTestAttention => 'کچھ جانچوں کو توجہ درکار ہے۔';

  @override
  String get offlineSelfTestBlocked => 'کوئی جانچ رکی ہوئی ہے یا نہیں چلی۔';

  @override
  String get offlineSelfTestSaved => 'خود ٹیسٹ رپورٹ محفوظ ہو گئی۔';

  @override
  String get offlineSelfTestQueued =>
      'رپورٹ مقامی طور پر محفوظ اور قطار میں ہے۔';

  @override
  String get offlineSelfTestCannotSubmit =>
      'رپورٹ محفوظ کرنے سے پہلے آٹھوں جانچیں چلنی چاہئیں۔';

  @override
  String get offlineSelfTestLatest => 'آخری محفوظ رپورٹ';

  @override
  String get offlineSelfTestRemediation => 'تلافی';

  @override
  String offlineSelfTestTiers(int t1, int t2, int t3) {
    return 'درجہ بندی برقرار: T1 $t1 · T2 $t2 · T3 $t3';
  }

  @override
  String get offlineProbeLocalDatabase => 'مقامی ڈیٹا بیس';

  @override
  String get offlineProbeKeys => 'کلیدیں';

  @override
  String get offlineProbeCacheAge => 'کیش کی عمر';

  @override
  String get offlineProbePrinterBridge => 'پرنٹر برج';

  @override
  String get offlineProbeQueueCapacity => 'قطار کی گنجائش';

  @override
  String get offlineProbeModelPackSignature => 'ماڈل پیک دستخط';

  @override
  String get offlineProbeEdgeNode => 'ایج نوڈ';

  @override
  String get offlineProbeLeaseFreshness => 'لیز کی تازگی';

  @override
  String get offlineProbePass => 'کامیاب';

  @override
  String get offlineProbeWarn => 'انتباہ';

  @override
  String get offlineProbeBlock => 'رکاوٹ';

  @override
  String offlineQueued(int count) {
    return '$count تبدیلیاں قطار میں ہیں۔';
  }

  @override
  String get offlineFlush => 'قطار بھیجیں';

  @override
  String get offlineSaved => 'محفوظ ہو گیا۔';

  @override
  String get offlineActionFailed => 'کارروائی مکمل نہیں ہوئی۔';
}
