import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_progress_bar.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/sample_pack_sheet.dart';
import '../../widgets/secondary_button.dart';
import '../../widgets/step_header.dart';

class TileLibraryScreen extends ConsumerWidget {
  const TileLibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Surface upload/ingest failures so they're not silently swallowed.
    ref.listen(studioControllerProvider.select((s) => s.error), (_, err) {
      if (err != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(err),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 8),
          ),
        );
      }
    });

    final studio = ref.watch(studioControllerProvider);
    final controller = ref.read(studioControllerProvider.notifier);
    final tiles = studio.tiles;

    // Count chip color: muted when low, accent when ample.
    final countColor = tiles.length >= 30
        ? AppColors.accent
        : tiles.isEmpty
        ? AppColors.textMuted
        : AppColors.textPrimary;
    final collage = studio.settings.mosaicMode == 'collage';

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
              StepHeader(
                step: 2,
                total: collage ? 1 : 2,
                title: 'Add your photos',
                subtitle: collage
                    ? 'Every photo you add appears once in the collage.'
                    : 'The small photos your mosaic is built from. '
                          'More, and more varied, photos give a better result.',
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${tiles.length}',
                    style: AppTypography.number(
                      AppTypography.label,
                    ).copyWith(color: countColor, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.x6),
              if (studio.isUploadingTiles) ...[
                Text(
                  studio.uploadDone == 0
                      ? 'Preparing photos…'
                      : 'Adding ${studio.uploadDone}/${studio.uploadTotal}…',
                  style: AppTypography.caption,
                ),
                const SizedBox(height: AppSpacing.x2),
                // Indeterminate "loader" until the first tile lands, then
                // switch to a real progress bar.
                studio.uploadDone == 0
                    ? const AppIndeterminateBar()
                    : AppProgressBar(
                        percent: studio.uploadDone / studio.uploadTotal * 100,
                      ),
                const SizedBox(height: AppSpacing.x3),
              ],
              Expanded(
                child: tiles.isEmpty && !studio.isUploadingTiles
                    ? StagePanel(
                        onTap: controller.pickTileImages,
                        child: _Empty(),
                      )
                    : GridView.builder(
                        padding: EdgeInsets.zero,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 4,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                            ),
                        itemCount: tiles.length,
                        itemBuilder: (context, i) {
                          final tile = tiles[i];
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: RawImage(
                                  image: tile.thumbnail,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: GestureDetector(
                                  onTap: () async {
                                    if (await confirmDestructive(
                                      context,
                                      title: 'Remove this photo?',
                                      message:
                                          'It will no longer be used in your '
                                          'mosaic. You can add it again later.',
                                    )) {
                                      controller.removeTile(tile.id);
                                    }
                                  },
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.6,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    padding: const EdgeInsets.all(3),
                                    child: const Icon(
                                      Icons.close,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
              const SizedBox(height: AppSpacing.x4),
              Row(
                children: [
                  Expanded(
                    child: SecondaryButton(
                      label: 'Add photos',
                      icon: Icons.add_photo_alternate_outlined,
                      onPressed: studio.isUploadingTiles
                          ? null
                          : controller.pickTileImages,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.x2),
                  Expanded(
                    child: SecondaryButton(
                      label: 'Free samples',
                      icon: Icons.auto_awesome_outlined,
                      onPressed: studio.isUploadingTiles
                          ? null
                          : () async {
                              final folder = await showSamplePackPicker(
                                context,
                              );
                              if (folder != null) {
                                controller.loadSampleTiles(folder);
                              }
                            },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.x2),
              PrimaryButton(
                label: 'Continue',
                onPressed: tiles.isEmpty
                    ? null
                    // Swap the whole create flow (photo → tiles) for the
                    // studio, so back from the studio goes to the projects
                    // list, same as opening an existing project there.
                    : () => GoRouter.of(context)
                        ..go('/')
                        ..push('/create/studio'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const EmptyMessage(
      icon: Icons.grid_view_rounded,
      title: 'No photos yet',
      subtitle:
          'Add an album, a trip or your camera roll — 30 or more works best.',
    );
  }
}
