import 'package:flutter/material.dart';

class AppTheme {
  static const String fontFamily = 'Pretendard';

  static final ThemeData darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: fontFamily,
    scaffoldBackgroundColor: Colors.black,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.black,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: Colors.white,
      ),
    ),
    colorScheme: const ColorScheme.dark(
      surface: Colors.black,
      primary: Colors.white,
    ),
    textTheme: const TextTheme(
      headlineSmall: TextStyle(
        letterSpacing: -0.4,
        height: 1.25,
        color: Colors.white,
      ),
      titleLarge: TextStyle(
        letterSpacing: -0.3,
        height: 1.3,
        color: Colors.white,
      ),
      titleMedium: TextStyle(
        letterSpacing: -0.2,
        height: 1.35,
        color: Colors.white,
      ),
      bodyLarge: TextStyle(
        letterSpacing: -0.2,
        height: 1.45,
        color: Colors.white,
      ),
      bodyMedium: TextStyle(
        letterSpacing: -0.15,
        height: 1.4,
        color: Colors.white70,
      ),
      labelLarge: TextStyle(letterSpacing: -0.1),
      labelMedium: TextStyle(letterSpacing: -0.1),
    ),
  );
}
