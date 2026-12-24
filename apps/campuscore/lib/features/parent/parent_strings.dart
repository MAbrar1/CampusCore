import 'dart:ui';

/// Small English/Urdu text map for the parent feature. Both languages show
/// the same data and the same permissions.
class ParentStrings {
  const ParentStrings(this.language);

  final String language;

  bool get isUrdu => language == 'ur';
  TextDirection get textDirection => isUrdu ? TextDirection.rtl : TextDirection.ltr;

  String get appTitle => isUrdu ? 'والدین ایپ' : 'Parent app';
  String get welcome => isUrdu ? 'خوش آمدید' : 'Welcome back';
  String get home => isUrdu ? 'ہوم' : 'Home';
  String get fees => isUrdu ? 'فیس' : 'Fees';
  String get attendance => isUrdu ? 'حاضری' : 'Attendance';
  String get messages => isUrdu ? 'پیغامات' : 'Messages';
  String get feeDue => isUrdu ? 'واجب الادا فیس' : 'Fee due';
  String get attendanceThisMonth => isUrdu ? 'اس ماہ حاضری' : 'Attendance this month';
  String get latestNotice => isUrdu ? 'تازہ ترین اطلاع' : 'Latest notice';
  String get payNow => isUrdu ? 'ابھی ادا کریں' : 'Pay now';
  String get noFees => isUrdu ? 'کوئی فیس باقی نہیں' : 'No fees due.';
  String get noNotice => isUrdu ? 'ابھی کوئی اطلاع نہیں' : 'No notices yet.';
  String get noChildren => isUrdu
      ? 'اس سرپرست پروفائل سے کوئی بچہ منسلک نہیں'
      : 'No children are linked to this guardian profile.';
  String get addProfile => isUrdu ? 'پروفائل شامل کریں' : 'Add profile';
  String get switchProfile => isUrdu ? 'پروفائل بدلیں' : 'Switch profile';
  String get schoolCode => isUrdu ? 'اسکول کوڈ' : 'School code';
  String get activationCode => isUrdu ? 'ایکٹیویشن کوڈ' : 'Activation code';
  String get pin => isUrdu ? 'پن' : 'PIN';
  String get activate => isUrdu ? 'فعال کریں' : 'Activate';
  String get cancel => isUrdu ? 'منسوخ کریں' : 'Cancel';
  String get lowDataMode => isUrdu ? 'کم ڈیٹا موڈ' : 'Low-data mode';
  String get languageToggle => isUrdu ? 'English' : 'اردو';
  String get offline => isUrdu ? 'آف لائن' : 'Offline';
  String get cachedOnce => isUrdu ? 'محفوظ ڈیٹا دکھایا جا رہا ہے' : 'Showing saved data';
  String get offlineNoCache => isUrdu
      ? 'کنکشن نہیں اور اس بچے کا محفوظ ڈیٹا نہیں'
      : 'No connection and no saved data for this child.';
  String get paymentId => isUrdu ? 'پیمنٹ آئی ڈی' : 'Payment ID';
  String get copy => isUrdu ? 'کاپی کریں' : 'Copy';
  String get close => isUrdu ? 'بند کریں' : 'Close';
  String get payIntentTitle => isUrdu ? 'ادائیگی کا ارادہ' : 'Pay intent';
  String get payIntentHelp => isUrdu
      ? 'یہ آئی ڈی کسی بھی ادائیگی ایپ میں دکھائیں'
      : 'Show this Payment ID in any payment app. The school confirms the payment.';
  String get present => isUrdu ? 'حاضر' : 'Present';
  String get absent => isUrdu ? 'غیر حاضر' : 'Absent';
  String get late => isUrdu ? 'دیر سے' : 'Late';
  String get refreshed => isUrdu ? 'ابھی اپ ڈیٹ ہوا' : 'Updated just now';
  String get quranProgress => isUrdu ? 'قرآن اور حفظ' : 'Quran and Hifz';
  String get quranHidden => isUrdu
      ? 'اس بچے کا قرآنی خلاصہ شیئر نہیں کیا گیا۔'
      : 'No Quran summary is shared for this child.';
  String get quranUnavailable => isUrdu
      ? 'قرآنی خلاصہ لوڈ نہیں ہو سکا۔'
      : 'The Quran summary could not load.';
  String get teacherRemark => isUrdu ? 'استاد کا تبصرہ' : 'Teacher remark';
  String get sabq => isUrdu ? 'سبق' : 'Sabaq';
  String get sabqi => isUrdu ? 'سبقی' : 'Sabqi';
  String get manzil => isUrdu ? 'منزل' : 'Manzil';
  String get revisionDebt => isUrdu ? 'دہرائی کا باقی' : 'Revision debt';
  String get streak => isUrdu ? 'تسلسل' : 'Streak';

  String cachedAge(Duration age) => isUrdu
      ? '$cachedOnce (${ageLabel(age)})'
      : '$cachedOnce (${ageLabel(age)})';

  String ageLabel(Duration age) {
    if (age.inMinutes < 1) return isUrdu ? 'ابھی' : 'just now';
    if (age.inHours < 1) {
      return isUrdu ? '${age.inMinutes} منٹ پہلے' : '${age.inMinutes} min ago';
    }
    if (age.inDays < 1) {
      return isUrdu ? '${age.inHours} گھنٹے پہلے' : '${age.inHours} h ago';
    }
    return isUrdu ? '${age.inDays} دن پہلے' : '${age.inDays} d ago';
  }

  String lowDataNote(int estimatedBytes) {
    final kb = (estimatedBytes / 1024).ceil();
    return isUrdu
        ? '$lowDataMode · صرف متن · تقریباً $kb KB'
        : '$lowDataMode · text only · about $kb KB';
  }

  String feeDueFor(String childName, String dueOn) =>
      isUrdu ? 'آخری تاریخ $dueOn · $childName' : 'Due $dueOn · $childName';
}
