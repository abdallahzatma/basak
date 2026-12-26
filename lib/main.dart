import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'backend/backend.dart';
import 'backend/demo_backend.dart';
import 'backend/supabase_backend.dart';
import 'config.dart';
import 'models.dart';
import 'push.dart';
import 'screens/admin_screens.dart';
import 'screens/driver_screens.dart';
import 'screens/join_screen.dart';
import 'screens/permissions_screen.dart';
import 'screens/rider_screen.dart';
import 'screens/splash_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Tajawal'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  unawaited(initPush());
  final prefs = await SharedPreferences.getInstance();
  final Backend backend = kDemoMode ? DemoBackend(prefs) : SupabaseBackend(kSupabaseUrl, kSupabaseAnonKey);
  runApp(BasakApp(state: AppState(backend, prefs, askPermissions: true)));
}

class BasakApp extends StatelessWidget {
  const BasakApp({super.key, required this.state, this.splash = true});

  final AppState state;
  final bool splash;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'باصك',
        debugShowCheckedModeBanner: false,
        theme: appTheme(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: splash ? SplashGate(child: Home(state: state)) : Home(state: state),
      );
}

/// بيعرض الشاشة حسب مين داخل على هالموبايل.
class Home extends StatelessWidget {
  const Home({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final staff = state.staff;
          final rider = state.rider;
          if (staff != null || rider != null) {
            final role = staff?.role;
            if (state.needsPermissions(role)) {
              return PermissionsScreen(role: role, onDone: () => unawaited(state.permissionsDone(role)));
            }
          }
          if (staff != null) {
            return staff.role == Role.admin
                ? AdminShell(key: ValueKey(staff.token), state: state)
                : DriverShell(key: ValueKey(staff.token), state: state);
          }
          if (rider != null) return RiderScreen(key: ValueKey(rider.token), state: state, link: rider);
          return JoinScreen(state: state);
        },
      );
}
