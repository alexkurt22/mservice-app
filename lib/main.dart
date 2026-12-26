import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'login_screen.dart';
import 'home_screen.dart';
import 'services/push_navigation_service.dart';
import 'theme/app_theme.dart';
import 'theme/brand_config.dart';

// Глобальный контроллер темы для ручного переключения
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.light);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  final prefs = await SharedPreferences.getInstance();
  final phone = prefs.getString('phone');

  // Считываем сохранённую тему (по умолчанию — светлая)
  final isDark = prefs.getBool('is_dark_theme') ?? false;
  themeNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;

  final Widget initialScreen =
      (phone != null && phone.isNotEmpty) ? const HomeScreen() : const LoginScreen();

  runApp(MyApp(initialScreen: initialScreen));
}

class MyApp extends StatefulWidget {
  final Widget initialScreen;

  const MyApp({super.key, required this.initialScreen});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    ClientPushNavigationService.instance.initRouting();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (_, currentMode, __) {
        return MaterialApp(
          navigatorKey: clientNavigatorKey,
          title: BrandConfig.name,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: currentMode,
          home: widget.initialScreen,
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}
