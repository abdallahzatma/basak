/// إعدادات بتتغير من مكان واحد.
library;

/// طول كود الموظفين. إذا غيرتوه لـ 6 غيروا كمان basak.employee_code_length()
/// بملف supabase/schema.sql.
const int kEmployeeCodeLength = 4;

/// طول رمز دخول السواق.
const int kStaffCodeLength = 6;

/// نصف قطر دائرة المحطة بالمتر.
const double kStationRadiusMeters = 80;

/// قراءات GPS الأسوأ من هيك ما بنحسب فيها محطة.
const double kMaxAccuracyMeters = 60;

/// اختيارات «كل قديش ينبعت موقعك» بالثواني.
const List<int> kSendIntervals = [15, 30, 60];

/// بعدها بتظهر «معلومة قديمة» للموظف.
const Duration kStaleAfter = Duration(minutes: 2);

/// بتنحط وقت البناء: --dart-define-from-file=config.json
const String kSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
const String kSupabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

bool get kDemoMode => kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty;
