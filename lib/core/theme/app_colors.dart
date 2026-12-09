import 'package:flutter/material.dart';

/// Central color system for Samarth Billing.
///
/// Change the palette here once; screens and components consume these tokens.
abstract final class AppColors {
  static const Color primary = Color(0xFF009688);
  static const Color primaryDark = Color(0xFF009688);
  static const Color primaryLight = Color(0xFF009688);
  static const Color secondary = Color(0xFF0D9488);
  static const Color secondaryDark = Color(0xFF0C6950);
  static const Color secondaryDeep = Color(0xFF073F32);
  static const Color secondaryTeal = Color(0xFF123D47);
  static const Color accentBlue = Color(0xFF2E9BFF);
  static const Color accentBlueLight = Color(0xFF369BFF);
  static const Color accentPurple = Color(0xFFB47AFF);
  static const Color accentTeal = Color(0xFF17677B);
  static const Color accentNavy = Color(0xFF123B55);
  static const Color success = Color(0xFF20C878);
  static const Color successLight = Color(0xFFC8EED4);
  static const Color successPale = Color(0xFFE1F7E8);
  static const Color danger = Color(0xFFE53935);
  static const Color warning = Color(0xFFFFC857);
  static const Color warningLight = Color(0xFFFFD778);
  static const Color textDark = Color(0xFF183D32);
  static const Color textDarkAlt = Color(0xFF163B2A);
  static const Color textMuted = Color(0xFF668276);
  static const Color textMutedAlt = Color(0xFF527365);
  static const Color surfaceDark = Color(0xFF14231D);
  static const Color surfaceDarkAlt = Color(0xFF17251F);
  static const Color surfaceDeep = Color(0xFF071521);
  static const Color surfaceDeepest = Color(0xFF020B14);
  static const Color surfaceGreen = Color(0xFF245B40);
  static const Color surfaceBlue = Color(0xFF263746);
  static const Color surfaceLight = Color(0xFFF7FAF8);
  static const Color surfaceLightAlt = Color(0xFFF0FDF4);
  static const Color borderLight = Color(0xFFE0E9E3);
  static const Color borderSoft = Color(0xFFE7ECE8);
  static const Color borderGreen = Color(0xFFD7E0DA);
  static const Color surfaceGreenPale = Color(0xFFE3F4E9);
  static const Color paymentCash = Color(0xFF20C878);
  static const Color paymentUpi = Color(0xFF369BFF);
  static const Color paymentCard = Color(0xFFB47AFF);
  static const Color neutralDark = Color(0xFF111827);
  static const Color accentSky = Color(0xFFB8D2E5);
  static const Color primaryMedium = Color(0xFF168A48);

  // Neutral colors
  static const Color white = Colors.white;
  static const Color black = Colors.black;
  static const Color grey = Colors.grey;
  static const Color transparent = Colors.transparent;

  // Text roles
  static const Color textOnDark = Colors.white;
  static const Color textOnDarkSecondary = Color(0xB3FFFFFF);
  static const Color textOnDarkMuted = Color(0x80FFFFFF);
  static const Color textOnLight = Color(0xFF183D32);
  static const Color textOnLightSecondary = Color(0xFF668276);

  // Borders and overlays
  static const Color glassBorder = Color(0xCCFFFFFF);
  static const Color glassBorderDark = Color(0x29FFFFFF);
  static const Color glassOverlay = Color(0x1FFFFFFF);
  static const Color scrim = Color(0xFF071521);
}
