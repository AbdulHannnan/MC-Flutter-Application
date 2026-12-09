import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// The compact square Microcare **mark** (the house-and-wrench badge on the brand
/// navy). Used in app headers/app-bars where a small, recognisable brand chip is
/// wanted rather than the full wordmark. The source asset already carries the navy
/// field, so it reads on any background.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.height = 32});

  /// The rendered size — the mark is square, so this is both width and height.
  final double height;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height * 0.22);
    return ClipRRect(
      borderRadius: radius,
      child: Image.asset(
        'assets/brand/microcare-mark.png',
        height: height,
        width: height,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => Container(
          height: height,
          width: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.darkNavy,
            borderRadius: radius,
          ),
          child: Text(
            'MC',
            style: TextStyle(
              color: AppColors.white,
              fontSize: height * .42,
              fontWeight: FontWeight.w800,
              letterSpacing: -.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// The full horizontal Microcare **logo** (house mark + "MICROCARE" wordmark +
/// company line) — the same artwork shown on the welcome/native splash, rendered
/// bare with no background or framing so it drops onto a screen as just the logo.
/// This is the LIGHT-background variant: the "MICRO" wordmark and the strap-line
/// (white on the splash) are recoloured to the brand blue so the full logo reads on
/// a light screen (e.g. the auth forms). The dark/splash screens use the
/// white-text asset (`microcare-logo-horizontal.png`) directly instead.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.height = 48});

  /// The height of the logo artwork.
  final double height;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/brand/microcare-logo-horizontal-light.png',
      height: height,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) => SizedBox(
        height: height,
        child: Center(
          child: Text.rich(
            TextSpan(
              children: const [
                TextSpan(
                  text: 'MICRO',
                  style: TextStyle(color: AppColors.navy),
                ),
                TextSpan(
                  text: 'CARE',
                  style: TextStyle(color: AppColors.green),
                ),
              ],
              style: TextStyle(
                fontSize: height * .6,
                fontWeight: FontWeight.w800,
                letterSpacing: .5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
