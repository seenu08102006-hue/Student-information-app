import 'package:flutter/material.dart';

import '../../core/brand.dart';
import '../tokens.dart';
import '../typography.dart';

/// The StudentSphere emblem from the official logo (assets/logo.png).
///
/// [framed] puts it on a white tile with a hairline border, for places where
/// it sits on a tinted or busy background.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 48, this.framed = true});

  final double size;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final emblem = Image.asset(
      'assets/logo.png',
      width: framed ? null : size,
      height: framed ? null : size,
      filterQuality: FilterQuality.medium,
      semanticLabel: '$appName logo',
    );
    if (!framed) return emblem;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: AppColors.border),
        boxShadow: AppShadows.card,
      ),
      child: emblem,
    );
  }
}

/// "Student" in navy, "Sphere" in purple, as on the logo.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.fontSize = 20});

  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final base = AppText.headline.copyWith(
      fontSize: fontSize,
      height: 1.1,
      letterSpacing: -0.03 * fontSize,
    );
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: 'Student', style: base.copyWith(color: AppColors.navy)),
        TextSpan(text: 'Sphere', style: base.copyWith(color: AppColors.purple)),
      ]),
      semanticsLabel: appName,
      maxLines: 1,
    );
  }
}

/// Emblem and wordmark side by side: the compact brand for headers.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.logoSize = 30, this.fontSize = 17});

  final double logoSize;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppLogo(size: logoSize, framed: false),
        const SizedBox(width: 8),
        BrandWordmark(fontSize: fontSize),
      ],
    );
  }
}
