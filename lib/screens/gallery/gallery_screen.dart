import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/collab_controller.dart' show myCollabInvitesProvider;
import '../collab/collab_invite_widgets.dart' show MyInvitesSection;

import '../../api/projects_api.dart';
import '../../state/library_providers.dart';
import '../../state/project_tips.dart';
import '../../state/render_controller.dart';
import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/pressable.dart';
import '../../widgets/shimmer.dart';
import '../../widgets/step_header.dart' show EmptyMessage;

class GalleryScreen extends ConsumerWidget {
  const GalleryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectsListProvider);

    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: AppSpacing.screen,
        // Brand on the home screen: the mark + wordmark, left-aligned.
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset('assets/logo.png', width: 28, height: 28, fit: BoxFit.cover),
            ),
            const SizedBox(width: 10),
            Text('Imagia', style: AppTypography.headline.copyWith(fontSize: 18)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Group mosaics',
            icon: const Icon(Icons.groups_outlined),
            onPressed: () => context.push('/collab'),
          ),
          IconButton(
            tooltip: 'Downloads',
            icon: const Icon(Icons.download_outlined),
            onPressed: () => context.push('/downloads'),
          ),
          IconButton(
            tooltip: 'Account',
            icon: const Icon(Icons.person_outline),
            onPressed: () => context.push('/account'),
          ),
        ],
      ),
      floatingActionButton: PressableScale(
        onPressed: () {
          ref.read(studioControllerProvider.notifier).reset();
          ref.read(renderControllerProvider.notifier).reset();
          context.push('/create/source');
        },
        child: Container(
          height: 54,
          padding: const EdgeInsets.fromLTRB(18, 0, 22, 0),
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(27),
            boxShadow: AppGradients.elevation(opacity: 0.45, blur: 16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, color: AppColors.onAccent, size: 22),
              const SizedBox(width: AppSpacing.x2),
              Text(
                'New mosaic',
                style: AppTypography.button.copyWith(color: AppColors.onAccent),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          // Group mosaics someone invited this user to by email.
          const MyInvitesSection(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.screen,
              AppSpacing.x3,
              AppSpacing.screen,
              0,
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.accent,
              onRefresh: () async {
                ref.invalidate(projectsListProvider);
                ref.invalidate(myCollabInvitesProvider);
              },
              child: projects.when(
                loading: () => const GalleryGridSkeleton(),
                error: (e, _) => const _Message(
                  icon: Icons.cloud_off,
                  text:
                      'Could not load your mosaics.\nCheck your connection and pull down to try again.',
                ),
                data: (list) => list.isEmpty
                    ? _EmptyGallery()
                    : _ProjectGrid(projects: list),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The project grid. Watches the base-thumbnail batch *once* (here, not per
/// card) and hands the result down, so individual cards don't each subscribe to
/// a provider — keeping the gallery resilient to TickerMode resume crashes.
class _ProjectGrid extends ConsumerWidget {
  const _ProjectGrid({required this.projects});
  final List<ProjectSummary> projects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final thumbs = ref.watch(
      projectThumbnailsProvider(projectThumbKey(projects)),
    );
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screen,
            AppSpacing.x2,
            AppSpacing.screen,
            AppSpacing.x4,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your mosaics', style: AppTypography.largeTitle),
                const SizedBox(height: 4),
                Text(
                  '${projects.length} ${projects.length == 1 ? 'project' : 'projects'}',
                  style: AppTypography.caption.copyWith(fontSize: 14),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          // The last row clears the "New mosaic" button and the gesture bar
          // (Android draws edge-to-edge).
          padding: EdgeInsets.fromLTRB(
            AppSpacing.screen,
            0,
            AppSpacing.screen,
            AppSpacing.screen + 88 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: AppSpacing.x6,
              crossAxisSpacing: AppSpacing.x3,
              childAspectRatio: 0.66,
            ),
            itemCount: projects.length,
            itemBuilder: (context, i) =>
                _ProjectCard(project: projects[i], thumbs: thumbs),
          ),
        ),
      ],
    );
  }
}

class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.project, required this.thumbs});
  final ProjectSummary project;
  final AsyncValue<ProjectThumbs> thumbs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Hidden once the user dismisses these tips; back when the team writes new ones.
    final showTips =
        project.hasTips &&
        (ref.watch(visibleTipProjectsProvider).value?.contains(project.id) ??
            false);
    void open() {
      final studio = ref.read(studioControllerProvider);
      ref.read(renderControllerProvider.notifier).reset();
      // If this project is already open in the studio, jump straight back in
      // without re-restoring (re-fetching + re-analyzing all its tiles).
      final alreadyOpen =
          studio.currentProjectId == project.id && studio.base != null;
      if (!alreadyOpen) {
        ref.read(studioControllerProvider.notifier).loadProject(project.id);
      }
      context.push('/create/studio');
    }

    // A photo-app tile: the cover edge to edge, the name and details beneath it.
    return PressableScale(
      onPressed: open,
      onLongPress: () => _confirmDelete(context, ref),
      scale: 0.98,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(color: AppColors.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _CardImage(project: project, thumbs: thumbs),
                  // Delete was long-press only — easy to never find.
                  Positioned(
                    top: 4,
                    right: 4,
                    child: PopupMenuButton<String>(
                      tooltip: 'More',
                      color: AppColors.surfaceRaised,
                      icon: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.5),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.more_horiz_rounded,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                      onSelected: (v) {
                        if (v == 'delete') _confirmDelete(context, ref);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            project.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.label.copyWith(fontWeight: FontWeight.w600, fontSize: 15),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Text(
                '${project.tileCount} ${project.tileCount == 1 ? 'photo' : 'photos'}',
                style: AppTypography.caption,
              ),
              if (showTips) ...[
                Text(' · ', style: AppTypography.caption),
                Icon(
                  Icons.lightbulb_outline,
                  size: 13,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 2),
                Text(
                  'Tips',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final ok = await confirmDestructive(
      context,
      title: 'Delete project?',
      message: '"${project.name}" will be removed.',
      confirmLabel: 'Delete',
    );
    if (!ok) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final res = await ref.read(projectsApiProvider).delete(project.id);
      if (!res.isOk) throw StateError('delete failed');
      ref.invalidate(projectsListProvider);
      messenger?.showSnackBar(const SnackBar(content: Text('Project deleted')));
    } catch (_) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text(
            "Couldn't delete the project. Check your connection and try again.",
          ),
        ),
      );
    }
  }
}

/// Project card preview: the base photo (from the batched thumbnail fetch
/// passed in by [_ProjectGrid]) when available, else a placeholder icon.
class _CardImage extends StatelessWidget {
  const _CardImage({required this.project, required this.thumbs});
  final ProjectSummary project;
  final AsyncValue<ProjectThumbs> thumbs;

  @override
  Widget build(BuildContext context) {
    Widget placeholder() => Center(
      child: Icon(
        project.hasBase ? Icons.grid_on : Icons.image_outlined,
        size: 32,
        color: AppColors.textMuted,
      ),
    );

    final url = project.baseImageUrl;
    Widget child;
    if (url == null) {
      child = placeholder();
    } else {
      final got = thumbs.asData?.value;
      final bytes = got?.bytes[url];
      if (bytes != null) {
        child = LayoutBuilder(
          builder: (context, c) => Image.memory(
            bytes,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            // Decoded at the card's size (display only).
            cacheWidth: c.maxWidth.isFinite
                ? (c.maxWidth * MediaQuery.devicePixelRatioOf(context)).round()
                : null,
          ),
        );
      } else if (thumbs.isLoading || (got != null && !got.done)) {
        child = const GradientShimmerBox();
      } else {
        child = placeholder();
      }
    }

    return SizedBox.expand(child: child);
  }
}

class _EmptyGallery extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    // A ListView so pull-to-refresh still works on an empty gallery.
    return LayoutBuilder(
      builder: (context, c) => ListView(
        children: [
          SizedBox(
            height: c.maxHeight * 0.8,
            child: const EmptyMessage(
              icon: Icons.auto_awesome_mosaic_outlined,
              title: 'Make your first mosaic',
              subtitle: 'Tap “New mosaic” to turn a photo into art.',
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: 140),
        Icon(icon, size: 56, color: AppColors.textMuted),
        const SizedBox(height: AppSpacing.x3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x6),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}
