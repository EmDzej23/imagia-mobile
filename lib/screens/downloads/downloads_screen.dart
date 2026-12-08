import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/downloads_api.dart';
import '../../core/config.dart';
import '../../state/auth_controller.dart';
import '../../state/library_providers.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_card.dart';
import '../../widgets/step_header.dart' show EmptyMessage;
import '../../widgets/shimmer.dart';

class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  String? _busyId;

  /// 0..1 while the busy row's file is downloading (null = size not known yet).
  /// Full-resolution mosaics are 60–100 MB, so a bare spinner looked stuck.
  double? _progress;

  Future<File> _download(DownloadRecord d) async {
    final token = await ref.read(tokenStorageProvider).read();
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/${d.fileName}';
    // Fail fast on a dead connection (otherwise the spinner never ends); the
    // receive timeout is per chunk, so a slow but moving download is fine.
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 1),
      ),
    );
    await dio.download(
      '${AppConfig.apiBaseUrl}${d.downloadPath}',
      path,
      options: Options(
        headers: token != null ? {'Authorization': 'Bearer $token'} : null,
      ),
      onReceiveProgress: (got, total) {
        final known = total > 0 ? total : (d.fileSizeBytes ?? 0);
        if (known <= 0 || !mounted) return;
        final p = (got / known).clamp(0.0, 1.0);
        // Repaint only on whole-percent steps.
        if (_progress == null ||
            (p * 100).floor() != (_progress! * 100).floor()) {
          setState(() => _progress = p);
        }
      },
    );
    return File(path);
  }

  Future<void> _run(
    DownloadRecord d,
    Future<void> Function(File) action,
  ) async {
    setState(() {
      _busyId = d.id;
      _progress = null;
    });
    try {
      final file = await _download(d);
      await action(file);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busyId = null;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(downloadsListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Downloads')),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: () async => ref.invalidate(downloadsListProvider),
        child: downloads.when(
          loading: () => const DownloadsListSkeleton(),
          error: (e, _) => Center(
            child: Text(
              'Could not load downloads.\n$e',
              textAlign: TextAlign.center,
              style: AppTypography.caption,
            ),
          ),
          data: (list) => list.isEmpty
              ? LayoutBuilder(
                  // A ListView so pull-to-refresh still works when empty.
                  builder: (context, c) => ListView(
                    children: [
                      SizedBox(
                        height: c.maxHeight * 0.8,
                        child: const EmptyMessage(
                          icon: Icons.download_rounded,
                          title: 'No downloads yet',
                          subtitle: 'Your high-resolution downloads appear here, ready to save again or share.',
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  // Clears Android's gesture bar (edge-to-edge).
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.screen,
                    AppSpacing.screen,
                    AppSpacing.screen,
                    AppSpacing.screen + MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: list.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.x2),
                  itemBuilder: (context, i) {
                    final d = list[i];
                    final busy = _busyId == d.id;
                    final vector = _isVector(d.fileName);
                    Future<void> share() => _run(
                      d,
                      (f) => SharePlus.instance.share(
                        ShareParams(files: [XFile(f.path)]),
                      ),
                    );
                    return AppCard(
                      padding: const EdgeInsets.all(AppSpacing.x3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 52,
                                  height: 52,
                                  child: ShimmerNetworkImage(
                                    url:
                                        '${AppConfig.apiBaseUrl}/api/mosaic-image/${d.downloadToken}?maxSize=200',
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.x3),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      d.fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.label.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _meta(d),
                                      style: AppTypography.caption.copyWith(fontSize: 12.5),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.x3),
                          if (busy)
                            Row(
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    value: _progress,
                                    strokeWidth: 2,
                                    color: AppColors.accent,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _progress == null ? 'Preparing…' : 'Downloading ${(_progress! * 100).round()}%',
                                  style: AppTypography.caption,
                                ),
                              ],
                            )
                          // PDF / SVG: no image preview and Photos can't hold
                          // them — Share offers Save to Files, print, mail…
                          else if (vector)
                            Row(
                              children: [
                                _RowAction(icon: Icons.ios_share, label: 'Save to Files or share', onTap: share),
                              ],
                            )
                          else
                            Row(
                              children: [
                                _RowAction(
                                  icon: Icons.zoom_in_rounded,
                                  label: 'Preview',
                                  onTap: () => context.push('/preview', extra: d),
                                ),
                                const SizedBox(width: 6),
                                _RowAction(
                                  icon: Icons.download_rounded,
                                  label: 'Save',
                                  onTap: () => _run(d, (f) async {
                                    await Gal.putImage(f.path);
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('Saved to Photos'),
                                        ),
                                      );
                                    }
                                  }),
                                ),
                                const SizedBox(width: 6),
                                _RowAction(icon: Icons.ios_share, label: 'Share', onTap: share),
                              ],
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

bool _isVector(String fileName) {
  final n = fileName.toLowerCase();
  return n.endsWith('.pdf') || n.endsWith('.svg');
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Expires 30 Dec · 18.2 MB" (each part only when known).
String _meta(DownloadRecord d) {
  final exp = DateTime.tryParse(d.expiresAt)?.toLocal();
  final size = d.fileSizeBytes;
  return [
    if (exp != null) 'Expires ${exp.day} ${_months[exp.month - 1]}',
    if (size != null && size > 0) '${(size / 1e6).toStringAsFixed(1)} MB',
  ].join(' · ');
}

/// Small tonal action under a download ("Preview", "Save", "Share").
class _RowAction extends StatelessWidget {
  const _RowAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceRaised,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: AppColors.textPrimary),
              const SizedBox(width: 6),
              Text(label, style: AppTypography.caption.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
