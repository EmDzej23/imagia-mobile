import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/features_providers.dart';
import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/step_header.dart';
import '../collab/collab_list_screen.dart' show startGroupMosaic;
import 'base_crop_screen.dart';

class SourcePickerScreen extends ConsumerWidget {
  const SourcePickerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = ref.watch(studioControllerProvider);
    final base = studio.base;
    final collageOn = ref.watch(collageEnabledProvider).value ?? false;

    final busy = studio.isUploadingBase;
    void pick() => pickCropAndSetBase(context, ref);

    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screen,
            AppSpacing.x2,
            AppSpacing.screen,
            AppSpacing.x4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const StepHeader(
                step: 1,
                total: 2,
                title: 'Choose your main photo',
                subtitle:
                    'The picture your mosaic shows from a distance. '
                    'Portraits and clear subjects work best.',
              ),
              const SizedBox(height: AppSpacing.x6),
              // The photo stage: tap it to choose (or replace) the photo.
              Expanded(
                child: StagePanel(
                  onTap: busy ? null : pick,
                  child: base == null
                      ? _EmptyHint(busy: busy)
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(
                                AppRadius.card,
                              ),
                              child: RawImage(
                                image: base.thumbnail,
                                fit: BoxFit.contain,
                              ),
                            ),
                            Positioned(
                              top: AppSpacing.x2,
                              right: AppSpacing.x2,
                              child: _ReplacePill(onTap: busy ? null : pick),
                            ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: AppSpacing.x4),
              PrimaryButton(
                label: 'Continue',
                onPressed: base == null
                    ? null
                    : () => context.push('/create/tiles'),
              ),
              const SizedBox(height: AppSpacing.x2),
              // Photos from a whole group: a link friends add theirs to (no account).
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: () => startGroupMosaic(context, ref),
                    icon: const Icon(Icons.groups_outlined, size: 18),
                    label: const Text('Collect photos from friends'),
                  ),
                  if (collageOn)
                    // A collage needs no main photo — the photos ARE the picture.
                    TextButton.icon(
                      onPressed: () {
                        final c = ref.read(studioControllerProvider.notifier);
                        c.updateSettings(
                          ref
                              .read(studioControllerProvider)
                              .settings
                              .copyWith(mosaicMode: 'collage'),
                        );
                        context.push('/create/tiles');
                      },
                      icon: const Icon(Icons.content_cut, size: 18),
                      label: const Text('Make a photo collage instead'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReplacePill extends StatelessWidget {
  const _ReplacePill({required this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.photo_library_outlined,
                size: 16,
                color: Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                'Choose another',
                style: AppTypography.caption.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.busy});
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return Center(
        child: CircularProgressIndicator(color: AppColors.accent),
      );
    }
    return const EmptyMessage(
      icon: Icons.add_photo_alternate_outlined,
      title: 'Choose from library',
      subtitle: 'Tap to pick a photo — you can crop it next.',
    );
  }
}
