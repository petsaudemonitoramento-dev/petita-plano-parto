import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

class AppColors {
  static const background = Color(0xFFF8F5FF);
  static const card = Color(0xFFFFFFFF);
  static const softPink = Color(0xFFF2E8FF);
  static const primaryPink = Color(0xFF9B4DE0);
  static const petDarkBlue = Color(0xFF30204F);
  static const petBlue = Color(0xFFF064A2);
  static const petOrange = Color(0xFFF04B1C);
  static const softGray = Color(0xFFE9E1F3);
  static const textPrimary = Color(0xFF33294B);
}

class AppTheme {
  static ThemeData get light {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primaryPink,
        primary: AppColors.primaryPink,
        secondary: AppColors.petBlue,
        surface: AppColors.card,
      ),
      scaffoldBackgroundColor: AppColors.background,
      // A visible press response for Material controls, including touch and web.
      splashColor: AppColors.primaryPink.withAlpha(35),
      highlightColor: AppColors.primaryPink.withAlpha(28),
      hoverColor: AppColors.primaryPink.withAlpha(14),
      focusColor: AppColors.primaryPink.withAlpha(40),
      fontFamily: 'Roboto',
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      }),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.petDarkBlue,
        elevation: 0,
        centerTitle: true,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primaryPink,
          foregroundColor: Colors.white,
          overlayColor: AppColors.petDarkBlue.withAlpha(55),
          minimumSize: const Size.fromHeight(58),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.petDarkBlue,
          overlayColor: AppColors.primaryPink.withAlpha(40),
          side: const BorderSide(color: AppColors.primaryPink),
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(overlayColor: MaterialStateProperty.resolveWith<Color?>(
          (states) => states.contains(MaterialState.pressed)
              ? AppColors.petDarkBlue.withAlpha(46)
              : null,
        )),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(overlayColor: MaterialStateProperty.resolveWith<Color?>(
          (states) => states.contains(MaterialState.pressed)
              ? AppColors.primaryPink.withAlpha(40)
              : null,
        )),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(overlayColor: MaterialStateProperty.resolveWith<Color?>(
          (states) => states.contains(MaterialState.pressed)
              ? AppColors.primaryPink.withAlpha(40)
              : null,
        )),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.softGray),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.softGray),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.primaryPink, width: 1.5),
        ),
      ),
    );
  }
}
