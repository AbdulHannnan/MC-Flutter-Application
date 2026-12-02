import 'package:flutter/material.dart';

import '../theme/colors.dart';

/// Microcare wordmark with a readable fallback while the supplied asset is absent.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.height = 36});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height + 8,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.darkNavy,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Image.asset(
        'assets/brand/microcare-logo.png',
        height: height,
        fit: BoxFit.contain,
        alignment: Alignment.centerLeft,
        errorBuilder: (context, error, stackTrace) => SizedBox(
          height: height,
          width: height * 3.15,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Microcare',
              style: TextStyle(
                color: AppColors.white,
                fontSize: height * .62,
                fontWeight: FontWeight.w700,
                letterSpacing: -.4,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
