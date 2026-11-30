import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/screens/splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DigiIdApp());
}

class DigiIdApp extends StatelessWidget {
  const DigiIdApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(375, 812), // standard mobile design scale matching reference UI
      minTextAdapt: true,
      splitScreenMode: true,
      builder: (context, child) {
        return MaterialApp(
          title: 'DIGIID',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            primaryColor: DigiColors.primaryDark,
            scaffoldBackgroundColor: DigiColors.primaryDark,
            colorScheme: ColorScheme.fromSeed(
              seedColor: DigiColors.primaryDark,
              primary: DigiColors.primaryDark,
              secondary: DigiColors.accentCyan,
            ),
          ),
          home: const SplashScreen(),
        );
      },
    );
  }
}
