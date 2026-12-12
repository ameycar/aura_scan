import 'package:flutter/material.dart';

abstract final class AppColors {
  // Marca Modern Technology
  static const Color primaryBlue = Color(0xFF2563EB);
  static const Color primaryDark = Color(0xFF1D4ED8);
  static const Color navy = Color(0xFF0F172A);
  static const Color slate = Color(0xFF334155);
  static const Color slateMuted = Color(0xFF64748B);
  static const Color cyan = Color(0xFF06B6D4);

  // Semánticos (inmutables en todos los temas)
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706);
  static const Color danger = Color(0xFFDC2626);

  // Superficies Modern Light
  static const Color lightBackground = Color(0xFFF8FAFC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightBorder = Color(0xFFE2E8F0);

  // Superficies Modern Dark
  static const Color darkBackground = Color(0xFF0B1220);
  static const Color darkSurface = Color(0xFF111C2E);
  static const Color darkBorder = Color(0xFF1E293B);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);

  // Superficies Executive Gold (Tema AURA PLUS)
  static const Color goldBackground = Color(0xFF080C14);
  static const Color goldSurface = Color(0xFF101726);
  static const Color goldBorder = Color(0xFF2E2718);
  static const Color goldAccent = Color(0xFFD4AF37);
  static const Color goldAccentPressed = Color(0xFFB59224);
  static const Color goldTextPrimary = Color(0xFFF5F3EE);
  static const Color goldTextSecondary = Color(0xFFA3A8B8);
}
