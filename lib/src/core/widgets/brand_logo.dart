import 'package:flutter/material.dart';

import '../theme/colors.dart';
import '../theme/radii.dart';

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
/// company line). The wordmark's "MICRO" and the strap-line are white, so the logo
/// is designed for a DARK field — this widget frames it on a navy rounded card so
/// it reads on light screens (e.g. the auth forms). On already-dark screens (the
/// splash) the raw asset is used directly instead.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.height = 48});

  /// The height of the logo artwork itself (the card adds padding around it).
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(
        horizontal: height * 0.5,
        vertical: height * 0.7,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.navy, AppColors.darkNavy],
        ),
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Image.asset(
        'assets/brand/microcare-logo-horizontal.png',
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
                    style: TextStyle(color: AppColors.white),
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
      ),
    );
  }
}
