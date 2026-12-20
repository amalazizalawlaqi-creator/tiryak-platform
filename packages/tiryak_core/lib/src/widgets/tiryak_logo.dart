import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../theme/tiryak_theme.dart';

class TiryakLogo extends StatelessWidget {
  final double height;
  final bool iconOnly;

  const TiryakLogo({super.key, this.height = 56, this.iconOnly = false});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (iconOnly) {
      return Image.asset(
        'assets/branding/tiryak_icon.png',
        package: 'tiryak_core',
        height: height,
        width: height,
        fit: BoxFit.contain,
      );
    }
    return Image.asset(
      isDark
          ? 'assets/branding/tiryak_logo_dark.png'
          : 'assets/branding/tiryak_logo_light.png',
      package: 'tiryak_core',
      height: height,
      fit: BoxFit.contain,
    );
  }
}

class TiryakQrPreviewDialog extends StatelessWidget {
  final String title;
  final String subtitle;
  final String qrData;
  final String? badgeText;

  const TiryakQrPreviewDialog({
    super.key,
    required this.title,
    required this.subtitle,
    required this.qrData,
    this.badgeText,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const TiryakLogo(height: 30, iconOnly: true),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              if (badgeText != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: TiryakColors.emerald.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badgeText!,
                    style: const TextStyle(
                      color: TiryakColors.emerald,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: TiryakColors.lightBorder),
                ),
                child: QrImageView(
                  data: qrData,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TiryakMedicineImage extends StatelessWidget {
  final bool requiresColdChain;
  final double size;
  final double borderRadius;

  const TiryakMedicineImage({
    super.key,
    this.requiresColdChain = false,
    this.size = 76,
    this.borderRadius = 14,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Image.asset(
        requiresColdChain ? 'assets/catalog/med_cold_vial.png' : 'assets/catalog/med_tablets.png',
        package: 'tiryak_core',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(
          width: size,
          height: size,
          color: (requiresColdChain ? TiryakColors.cyan : TiryakColors.emerald).withValues(alpha: 0.12),
          child: Icon(
            requiresColdChain ? Icons.ac_unit_rounded : Icons.medication_rounded,
            color: requiresColdChain ? TiryakColors.cyan : TiryakColors.emerald,
            size: size * 0.45,
          ),
        ),
      ),
    );
  }
}

class TiryakStatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const TiryakStatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
