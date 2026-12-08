import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// Top of a create-flow step: a small progress rail ("Step 1 of 2"), a large title and
/// one line of guidance. Optional [trailing] sits on the title row (e.g. a counter).
class StepHeader extends StatelessWidget {
  const StepHeader({
    super.key,
    required this.step,
    required this.total,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final int step;
  final int total;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A one-step flow (collage) shows no rail.
        if (total > 1)
          Row(
            children: [
              for (var i = 1; i <= total; i++) ...[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 22,
                  height: 3,
                  decoration: BoxDecoration(
                    color: i <= step
                        ? AppColors.accent
                        : AppColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              const SizedBox(width: 6),
              Text('STEP $step OF $total', style: AppTypography.overline),
            ],
          ),
        if (total > 1) const SizedBox(height: AppSpacing.x3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: Text(title, style: AppTypography.largeTitle)),
            if (trailing != null) ...[
              const SizedBox(width: AppSpacing.x3),
              trailing!,
            ],
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: AppSpacing.x2),
          Text(
            subtitle!,
            style: AppTypography.body.copyWith(
              color: AppColors.textSecondary,
              fontSize: 15,
              height: 1.45,
            ),
          ),
        ],
      ],
    );
  }
}

/// A big tappable panel for the main content of a step (photo drop zone, empty state).
class StagePanel extends StatelessWidget {
  const StagePanel({
    super.key,
    required this.child,
    this.onTap,
    this.padding = AppSpacing.x3,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card + 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.all(padding),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card + 4),
            border: Border.all(color: AppColors.border),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Icon in a soft rounded square + title + one line, centred (empty states).
class EmptyMessage extends StatelessWidget {
  const EmptyMessage({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    // Scales down instead of overflowing when the panel is short (small phones, the
    // keyboard up, large system text).
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(icon, size: 28, color: AppColors.textPrimary),
              ),
              const SizedBox(height: AppSpacing.x4),
              Text(
                title,
                style: AppTypography.headline,
                textAlign: TextAlign.center,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  style: AppTypography.caption.copyWith(fontSize: 14),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
