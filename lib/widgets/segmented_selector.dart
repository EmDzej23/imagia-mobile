import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class SegmentOption<T> {
  const SegmentOption(this.value, this.label);
  final T value;
  final String label;
}

/// Choice control. Up to four short options: a segmented track with equal-width
/// segments, the chosen one raised (the web's Pro tool control). More options: a
/// horizontally scrolling row of borderless chips.
class SegmentedSelector<T> extends StatelessWidget {
  const SegmentedSelector({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.disabled = const {},
  });

  final List<SegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;

  /// Options shown but not selectable (dimmed).
  final Set<T> disabled;

  bool get _track =>
      options.length <= 4 && options.every((o) => o.label.length <= 14);

  @override
  Widget build(BuildContext context) {
    return _track ? _buildTrack() : _buildChips();
  }

  Widget _buildTrack() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          for (final opt in options)
            Expanded(
              child: _tap(
                opt,
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: opt.value == selected
                        ? AppColors.primary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                    boxShadow: opt.value == selected
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: AppColors.isLight ? 0.10 : 0.25,
                              ),
                              blurRadius: 3,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    opt.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.label.copyWith(
                      fontSize: 13.5,
                      fontWeight: opt.value == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: opt.value == selected
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChips() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final opt in options)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _tap(
                opt,
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: opt.value == selected
                        ? AppColors.primary
                        : AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: opt.value == selected
                          ? AppColors.primaryBright
                          : AppColors.border,
                    ),
                  ),
                  child: Text(
                    opt.label,
                    style: AppTypography.label.copyWith(
                      fontSize: 13.5,
                      fontWeight: opt.value == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: opt.value == selected
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tap(SegmentOption<T> opt, Widget child) {
    final off = disabled.contains(opt.value);
    return Semantics(
      button: true,
      selected: opt.value == selected,
      enabled: !off,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: off ? null : () => onSelected(opt.value),
        child: Opacity(opacity: off ? 0.35 : 1, child: child),
      ),
    );
  }
}

/// Small caps label above a group of controls ("MODE", "LIMIT PHOTO REPEATS").
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: AppTypography.overline);
}
