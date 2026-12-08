import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/funnel_api.dart';
import '../../core/config.dart';
import '../../state/auth_controller.dart';
import '../../state/render_controller.dart';
import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_progress_bar.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/secondary_button.dart';
import '../../core/friendly_error.dart';

class ExportScreen extends ConsumerStatefulWidget {
  const ExportScreen({super.key});

  @override
  ConsumerState<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends ConsumerState<ExportScreen> {
  bool _saving = false;
  ProviderContainer? _container;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(onRenderScreenProvider.notifier).value = true;
      ref.read(renderControllerProvider.notifier).start();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  @override
  void dispose() {
    // Defer past the teardown frame to avoid mutating a provider mid-dispose;
    // the overlay re-shows once we've left this screen.
    final container = _container;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      container?.read(onRenderScreenProvider.notifier).value = false;
    });
    super.dispose();
  }

  String _resolveUrl(String url) =>
      url.startsWith('http') ? url : '${AppConfig.apiBaseUrl}$url';

  Future<File> _download(String url, String fileName) async {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/$fileName';
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 2),
      ),
    );
    final full = _resolveUrl(url);
    // New mosaics download for their OWNER only (the server's restricted access),
    // so send the sign-in — as the preview and downloads screens do. Only to our
    // own server, never to another host the URL might point at.
    final token = full.startsWith(AppConfig.apiBaseUrl)
        ? await ref.read(tokenStorageProvider).read()
        : null;
    await dio.download(
      full,
      path,
      options: Options(
        headers: token != null ? {'Authorization': 'Bearer $token'} : null,
      ),
    );
    return File(path);
  }

  Future<void> _save(String url, String fileName) async {
    setState(() => _saving = true);
    try {
      final file = await _download(url, fileName);
      if (!await Gal.hasAccess()) await Gal.requestAccess();
      await Gal.putImage(file.path);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Saved to Photos')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyError(e, fallback: "Couldn't save. Please try again."),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share(String url, String fileName) async {
    setState(() => _saving = true);
    try {
      final file = await _download(url, fileName);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyError(e, fallback: "Couldn't share. Please try again."),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final render = ref.watch(renderControllerProvider);
    ref.listen(renderControllerProvider, (prev, next) {
      if (prev?.phase != RenderPhase.completed &&
          next.phase == RenderPhase.completed) {
        trackFunnel(
          ref,
          'export_done',
          mode: ref.read(studioControllerProvider).settings.mosaicMode,
        );
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Export')),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screen,
            AppSpacing.x4,
            AppSpacing.screen,
            AppSpacing.x4,
          ),
          child: _body(render),
        ),
      ),
    );
  }

  Widget _body(RenderUiState render) {
    switch (render.phase) {
      case RenderPhase.completed:
        final result = render.result!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Status(
                icon: Icons.check_rounded,
                tone: AppColors.success,
                title: 'Your mosaic is ready',
                subtitle: 'Full resolution, ready to print or share.',
              ),
            ),
            PrimaryButton(
              label: 'Save to Photos',
              icon: Icons.download,
              loading: _saving,
              onPressed: _saving
                  ? null
                  : () => _save(result.downloadUrl, result.fileName),
            ),
            const SizedBox(height: AppSpacing.x2),
            SecondaryButton(
              label: 'Share',
              icon: Icons.ios_share,
              onPressed: _saving
                  ? null
                  : () => _share(result.downloadUrl, result.fileName),
            ),
            const SizedBox(height: AppSpacing.x2),
            TextButton(
              onPressed: () => context.go('/'),
              child: Text(
                'Back to gallery',
                style: AppTypography.label.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        );
      case RenderPhase.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Status(
                icon: Icons.priority_high_rounded,
                tone: AppColors.error,
                title: 'Something went wrong',
                subtitle: render.error ?? 'Render failed',
              ),
            ),
            PrimaryButton(
              label: 'Try again',
              onPressed: () =>
                  ref.read(renderControllerProvider.notifier).start(),
            ),
          ],
        );
      default:
        // Sync render: the server holds the request open for the whole render,
        // so there's no progress to poll — show an indeterminate indicator.
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  render.message.isEmpty ? 'Rendering…' : render.message,
                  textAlign: TextAlign.center,
                  style: AppTypography.title,
                ),
                const SizedBox(height: AppSpacing.x2),
                Text(
                  'High-resolution mosaics can take a minute.',
                  textAlign: TextAlign.center,
                  style: AppTypography.caption.copyWith(fontSize: 14),
                ),
                const SizedBox(height: AppSpacing.x6),
                const SizedBox(
                  width: double.infinity,
                  child: AppIndeterminateBar(),
                ),
              ],
            ),
          ),
        );
    }
  }
}

/// Centred outcome: a soft tinted badge, a large title and one line.
class _Status extends StatelessWidget {
  const _Status({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final Color tone;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tone.withValues(alpha: 0.14),
            ),
            child: Icon(icon, size: 36, color: tone),
          ),
          const SizedBox(height: AppSpacing.x6),
          Text(
            title,
            style: AppTypography.largeTitle,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.x2),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(
              color: AppColors.textSecondary,
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }
}
