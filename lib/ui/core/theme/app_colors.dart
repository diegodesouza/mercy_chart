import 'package:material_ui/material_ui.dart';

/// Color tokens for Mercy Chart.
///
/// Palette emphasizes calm parenting: warm neutral surfaces, grounded sage
/// for progress and encouragement, warm amber for prizes, and muted terracotta
/// for X marks (clear and high contrast without feeling harsh or punitive).
abstract final class AppColors {
  // Light theme surfaces
  static const Color warmCream = Color(0xFFFDF9F3);
  static const Color softSand = Color(0xFFF4EDE2);
  static const Color cardLight = Color(0xFFFFFFFF);
  static const Color borderLight = Color(0xFFE5DACB);

  // Dark theme surfaces
  static const Color deepSlate = Color(0xFF141C1B);
  static const Color surfaceDark = Color(0xFF1C2725);
  static const Color cardDark = Color(0xFF23302E);
  static const Color borderDark = Color(0xFF344744);

  // Brand & semantic accents
  static const Color sage = Color(0xFF2D7D6F);
  static const Color sageSoft = Color(0xFFE2F1EE);
  static const Color sageDark = Color(0xFF72C2B3);

  static const Color amber = Color(0xFFE09132);
  static const Color amberSoft = Color(0xFFFFF2DF);
  static const Color amberDark = Color(0xFFF2B665);

  static const Color terracotta = Color(0xFFC95A49);
  static const Color terracottaSoft = Color(0xFFFAE8E5);
  static const Color terracottaDark = Color(0xFFEA8A7B);

  // Text colors
  static const Color ink = Color(0xFF1E2B2A);
  static const Color inkMuted = Color(0xFF5A6B69);
  static const Color inkLight = Color(0xFFF0F4F3);
  static const Color inkLightMuted = Color(0xFFA9BAB7);

  // Curated avatar and prize theme choices
  static const List<int> paletteChoices = [
    0xFF2D7D6F, // Sage
    0xFF3D7EA6, // Calm Blue
    0xFFE09132, // Warm Amber
    0xFF7A68A6, // Soft Lavender
    0xFFC96F8A, // Dusty Rose
    0xFF5C8D5E, // Leaf Green
  ];
}
