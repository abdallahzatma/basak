/// إعدادات بتتغير من مكان واحد.
library;

/// طول كود الموظفين. إذا غيرتوه غيروا كمان basak.employee_code_length()
/// بملف supabase/schema.sql.
const int kEmployeeCodeLength = 6;

/// طول رمز دخول السواق.
const int kStaffCodeLength = 6;

/// نصف قطر دائرة المحطة بالمتر.
const double kStationRadiusMeters = 80;

/// قراءات GPS الأسوأ من هيك ما بنحسب فيها محطة.
const double kMaxAccuracyMeters = 60;

/// مقدمة فلسطين بأشكالها، بتتحول لـ 0 بأول رقم الموبايل.
const List<String> kCountryPrefixes = ['+970', '+972', '00970', '00972', '970', '972'];

/// رحلة ما تحرك فيها الباص أو ما إلها خبر أكتر من هيك بتنتهي لحالها.
const Duration kTripIdle = Duration(minutes: 45);

/// رحلة انسكر التطبيق عليها أكتر من هيك ما بنكملها.
const Duration kResumeLimit = Duration(hours: 2);

/// أطول رحلة.
const Duration kTripMax = Duration(hours: 4);

/// بعد ما يوصل آخر محطة (مقر العمل) بقديش بتنتهي الرحلة.
const Duration kEndAtWork = Duration(minutes: 5);

/// إذا بلّش السواق رحلة جديدة خلال هالمدة، ما بتنبعت رسائل الانطلاق مرة تانية.
const Duration kSmsRepeatGuard = Duration(minutes: 30);

/// اختيارات «كل قديش ينبعت موقعك» بالثواني.
const List<int> kSendIntervals = [15, 30, 60];

/// لما الإرسال يفشل، السواق بيعيد المحاولة بعد هالمدة (أو أقل منها).
const int kRetrySeconds = 10;

/// كل قديش بيسأل موبايل الموظف: والباص بالطريق، ولما ما في رحلة.
const Duration kPollLive = Duration(seconds: 15);
const Duration kPollIdle = Duration(seconds: 60);

/// تقدير الوصول بدون رحلات سابقة: سرعة بالمتر بالثانية، والطريق أطول من الخط المستقيم.
const double kAssumedSpeed = 7;
const double kRoadFactor = 1.3;

/// إذا المعلومة أقدم من هيك ما بنعرض تقدير وصول.
const Duration kNoEstimateAfter = Duration(minutes: 20);

/// بعدها بتظهر «معلومة قديمة» للموظف.
const Duration kStaleAfter = Duration(minutes: 2);

/// بتنحط وقت البناء: --dart-define-from-file=config.json
const String kSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String kSupabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

bool get kDemoMode => kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty;

/// الإشعارات المجانية: أربع قيم من مشروع Firebase تبعك (مش سرية). إذا فاضية
/// الإشعارات بتضل مطفية وباقي التطبيق شغال عادي.
const String kFirebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
const String kFirebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
const String kFirebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const String kFirebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

bool get kPushConfigured =>
    !kDemoMode &&
    kFirebaseApiKey.isNotEmpty &&
    kFirebaseAppId.isNotEmpty &&
    kFirebaseSenderId.isNotEmpty &&
    kFirebaseProjectId.isNotEmpty;
