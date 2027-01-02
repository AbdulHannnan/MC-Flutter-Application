// The single source for Microcare brand and UI colors.
import 'package:flutter/material.dart';

abstract final class AppColors {
  // Brand tokens.
  static const green = Color(0xFF71C358);
  static const greenDark = Color(0xFF5BA843);
  static const greenLight = Color(0xFFEDF7E6);
  static const navy = Color(0xFF29326E);
  static const darkNavy = Color(0xFF101C32);
  static const ink = Color(0xFF0F172A);

  // Shared surfaces and utility colors.
  static const white = Color(0xFFFFFFFF);
  static const black = Color(0xFF000000);
  static const background = white;
  static const surface = white;
  static const surfaceAlt = Color(0xFFF9FAFB);
  static const border = Color(0xFFE5E7EB);
  static const borderStrong = Color(0xFFD1D5DB);
  static const muted = Color(0xFF6B7280);
  static const textSubtle = Color(0xFF9CA3AF);
  static const transparent = Color(0x00000000);
  static const overlay = Color(0x80101C32);
  static const shadow = Color(0x1A000000);

  // Semantic aliases keep existing widgets on the same source of truth.
  static const primary = green;
  static const primaryHover = greenDark;
  static const primarySoft = greenLight;
  static const primaryText = white;
  static const text = ink;
  static const textMuted = muted;
  static const textInverse = white;
  static const success = greenDark;
  static const successSoft = greenLight;
  static const warning = Color(0xFFF59E0B);
  static const warningSoft = Color(0xFFFFFBEB);
  static const danger = Color(0xFFDC2626);
  static const dangerSoft = Color(0xFFFEF2F2);
  static const dangerPressed = Color(0xE5DC2626);
  static const info = Color(0xFF2563EB);
  static const infoSoft = Color(0xFFEFF6FF);

  // Alpha overlays used for media controls and decorative splash elements.
  static const black50 = Color(0x80000000);
  static const black60 = Color(0x99000000);
  static const black70 = Color(0xB3000000);
  static const black80 = Color(0xCC000000);
  static const shadowLight = Color(0x14000000);
  static const white60 = Color(0x99FFFFFF);
  static const white70 = Color(0xB3FFFFFF);
}
