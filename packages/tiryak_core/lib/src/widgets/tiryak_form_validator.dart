import 'package:flutter/material.dart';
import '../theme/tiryak_theme.dart';

/// Describes a single required field or attachment/selection section inside a form.
class TiryakFieldCheck {
  final String id;
  final String label;
  final bool isMissing;
  final String? customMessage;
  final FocusNode? focusNode;
  final GlobalKey? key;

  const TiryakFieldCheck({
    required this.id,
    required this.label,
    required this.isMissing,
    this.customMessage,
    this.focusNode,
    this.key,
  });
}

/// Shared form validation helper that:
/// 1) Highlights missing fields with inline errors
/// 2) Smoothly scrolls to the first missing field
/// 3) Moves text cursor focus directly into the first missing field
/// 4) Displays a prominent banner above dialogs & bottom sheets via rootOverlay
class TiryakFormValidator {
  static OverlayEntry? _activeOverlay;

  static void showBanner(
    BuildContext context,
    String message, {
    bool isError = true,
    Duration duration = const Duration(seconds: 4),
  }) {
    _activeOverlay?.remove();
    _activeOverlay = null;

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? TiryakColors.danger : TiryakColors.success,
        ),
      );
      return;
    }

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => Positioned(
        top: MediaQuery.viewPaddingOf(ctx).top + 12,
        left: 16,
        right: 16,
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isError ? TiryakColors.danger : TiryakColors.success,
              borderRadius: BorderRadius.circular(14),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x45000000),
                  blurRadius: 14,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(
                children: [
                  Icon(
                    isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                    onPressed: () {
                      if (_activeOverlay == entry) {
                        entry.remove();
                        _activeOverlay = null;
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    _activeOverlay = entry;
    overlay.insert(entry);
    Future.delayed(duration, () {
      if (_activeOverlay == entry) {
        entry.remove();
        _activeOverlay = null;
      }
    });
  }

  static bool validateAndFocus(
    BuildContext context, {
    required List<TiryakFieldCheck> checks,
    void Function(Set<String> missingIds)? onMissingIds,
  }) {
    final missing = checks.where((c) => c.isMissing).toList();
    if (missing.isEmpty) {
      onMissingIds?.call(<String>{});
      return true;
    }

    onMissingIds?.call(missing.map((m) => m.id).toSet());

    final first = missing.first;
    final labels = missing.map((m) => m.label).join('، ');
    final msg = missing.length == 1
        ? (first.customMessage ?? 'تبقى حقل ناقص: (${first.label}) — تم توجيه المؤشر إليه')
        : 'تبقى ${missing.length} حقول ناقصة: ($labels) — تم توجيه المؤشر لأول حقل ناقص';

    showBanner(context, msg, isError: true);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final keyCtx = first.key?.currentContext;
      if (keyCtx != null && keyCtx.mounted) {
        await Scrollable.ensureVisible(
          keyCtx,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: 0.25,
        );
      }
      final fn = first.focusNode;
      if (fn != null && fn.canRequestFocus) {
        fn.requestFocus();
      }
    });

    return false;
  }

  static InputDecoration withError(
    InputDecoration base, {
    required bool hasError,
    String errorText = 'حقل مطلوب — يرجى تعبئته',
  }) {
    if (!hasError) return base;
    return base.copyWith(errorText: errorText);
  }
}

/// Highlights non-text required blocks (e.g., attachments, doctor/pharmacy pickers) when missing.
class TiryakRequiredSection extends StatelessWidget {
  final bool hasError;
  final String errorText;
  final Widget child;

  const TiryakRequiredSection({
    super.key,
    required this.hasError,
    required this.errorText,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!hasError) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: TiryakColors.danger, width: 1.6),
            color: TiryakColors.danger.withValues(alpha: 0.05),
          ),
          child: child,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Icon(Icons.error_outline_rounded, size: 14, color: TiryakColors.danger),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                errorText,
                style: const TextStyle(color: TiryakColors.danger, fontSize: 11.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
