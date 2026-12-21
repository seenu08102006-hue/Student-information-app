import 'package:flutter/material.dart';

/// StudentSphere colours (DESIGN.md has the table and the rules).
///
/// Navy and purple carry the brand; everything else is neutral so the
/// opportunities stand out. The older names (bg, surface, accent, ...) are
/// kept because every screen already uses them.
class AppColors {
  // Brand
  static const navy = Color(0xFF071B49);
  static const deepBlue = Color(0xFF123B8C);
  static const electricBlue = Color(0xFF2563EB);
  static const purple = Color(0xFF6525D9);
  static const lightPurple = Color(0xFFF0EBFF);

  // Surfaces
  static const bg = Color(0xFFF7F8FC);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceAlt = Color(0xFFF2F4F8);
  static const border = Color(0xFFE6E8F0);
  static const borderStrong = Color(0xFFD5D9E4);

  // Text
  static const textPrimary = Color(0xFF172033);
  static const textSecondary = Color(0xFF667085);
  static const textMuted = Color(0xFF667085);

  // Roles
  static const primary = navy;
  static const accent = purple;
  static const success = Color(0xFF12B76A);
  static const successText = Color(0xFF067647);
  static const warning = Color(0xFFF79009);
  static const warningText = Color(0xFFB54708);
  static const warningBg = Color(0xFFFFF6E5);
  static const danger = Color(0xFFF04438);
  static const dangerText = Color(0xFFB42318);

  /// The logo's orbit: the only gradient, used at most once per screen.
  static const brandGradient = LinearGradient(
    colors: [electricBlue, purple],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// One colour per category (text and icons), readable on white.
  static const categoryColors = <String, Color>{
    'hackathon': electricBlue,
    'contest': Color(0xFFC2410C),
    'quiz': purple,
    'internship': Color(0xFF067647),
    'scholarship': Color(0xFF0E7490),
    'research': deepBlue,
    'workshop': Color(0xFFBE185D),
    'conference': Color(0xFFA15C07),
    'news': Color(0xFF475467),
  };

  /// The pale tint behind a category's icon.
  static const categoryTints = <String, Color>{
    'hackathon': Color(0xFFEAF1FF),
    'contest': Color(0xFFFFF1E7),
    'quiz': lightPurple,
    'internship': Color(0xFFE3F8EC),
    'scholarship': Color(0xFFE0F6FA),
    'research': Color(0xFFE8EDF8),
    'workshop': Color(0xFFFDEAF3),
    'conference': Color(0xFFFEF4DC),
    'news': Color(0xFFEEF1F5),
  };

  static Color forCategory(String key) => categoryColors[key] ?? textSecondary;
  static Color tintForCategory(String key) => categoryTints[key] ?? surfaceAlt;
}

/// Spacing steps. Screens use [screen] at the sides.
class AppSpace {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const screen = 20.0;
}

class AppRadii {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const pill = 999.0;

  static const card = BorderRadius.all(Radius.circular(lg));
  static const feature = BorderRadius.all(Radius.circular(xl));
  static const tile = BorderRadius.all(Radius.circular(md));
}

/// Soft, low shadows: borders do most of the separating.
class AppShadows {
  static const card = [
    BoxShadow(color: Color(0x0D101828), blurRadius: 14, offset: Offset(0, 4)),
    BoxShadow(color: Color(0x08101828), blurRadius: 2, offset: Offset(0, 1)),
  ];

  static const raised = [
    BoxShadow(color: Color(0x1A101828), blurRadius: 24, offset: Offset(0, 10)),
    BoxShadow(color: Color(0x0A101828), blurRadius: 4, offset: Offset(0, 2)),
  ];

  static const nav = [
    BoxShadow(color: Color(0x0F101828), blurRadius: 18, offset: Offset(0, -4)),
  ];
}

class AppMotion {
  static const fast = Duration(milliseconds: 150);
  static const normal = Duration(milliseconds: 250);
  static const slow = Duration(milliseconds: 400);
  static const curve = Curves.easeOutCubic;
}

/// Icons for the kinds of opportunity.
const categoryIcons = <String, IconData>{
  'hackathon': Icons.rocket_launch_rounded,
  'contest': Icons.emoji_events_rounded,
  'quiz': Icons.fact_check_rounded,
  'internship': Icons.work_rounded,
  'scholarship': Icons.school_rounded,
  'research': Icons.menu_book_rounded,
  'workshop': Icons.construction_rounded,
  'conference': Icons.groups_rounded,
  'news': Icons.newspaper_rounded,
};

IconData iconForCategory(String key) =>
    categoryIcons[key] ?? Icons.bolt_rounded;

/// Icons for the study domains the collector classifies by
/// (backend/app/processing/taxonomy.py). An unknown domain gets a generic one.
const domainIcons = <String, IconData>{
  'ai': Icons.psychology_rounded,
  'data_science': Icons.insights_rounded,
  'cse': Icons.terminal_rounded,
  'web': Icons.language_rounded,
  'mobile': Icons.smartphone_rounded,
  'cybersecurity': Icons.shield_rounded,
  'cloud': Icons.cloud_rounded,
  'blockchain': Icons.link_rounded,
  'ece': Icons.memory_rounded,
  'eee': Icons.bolt_rounded,
  'mechanical': Icons.settings_rounded,
  'civil': Icons.apartment_rounded,
  'robotics': Icons.precision_manufacturing_rounded,
  'aerospace': Icons.rocket_rounded,
  'biotech': Icons.biotech_rounded,
  'medical': Icons.medical_services_rounded,
  'commerce': Icons.account_balance_rounded,
  'management': Icons.business_center_rounded,
  'design': Icons.palette_rounded,
  'law': Icons.gavel_rounded,
  'general': Icons.public_rounded,
};

IconData iconForDomain(String key) =>
    domainIcons[key] ?? Icons.interests_rounded;
