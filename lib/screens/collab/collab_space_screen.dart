import 'dart:async';
import 'dart:math' as math;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/collab_api.dart';
import '../../collab/live_mosaic_controller.dart';
import '../../collab/live_mosaic_view.dart';
import '../../mosaic/mosaic_engine.dart' show decodeThumbnail;
import '../../mosaic/types.dart' show TileCrop;
import '../create/base_crop_screen.dart' show BaseCropScreen;
import '../create/tile_crop_screen.dart';
import '../../state/collab_controller.dart';
import '../../state/render_controller.dart';
import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_progress_bar.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/secondary_button.dart';
import 'collab_invite_widgets.dart';
import 'collab_qr_screen.dart';
import 'live_event_screen.dart';

/// One group mosaic. The same link shows two views, chosen by the server:
/// - **organiser** (the owner): share card, live progress, the next step ("Build the
///   mosaic"), every photo, and — for a live space — setup and controls;
/// - **contributor** (any other signed-in app user who opened the link): add photos,
///   see and remove their own, invite others.
/// Guests without the app use the web page — the link works for them as always.
class CollabSpaceScreen extends ConsumerStatefulWidget {
  const CollabSpaceScreen({super.key, required this.shareId});
  final String shareId;

  @override
  ConsumerState<CollabSpaceScreen> createState() => _CollabSpaceScreenState();
}

class _CollabSpaceScreenState extends ConsumerState<CollabSpaceScreen>
    with WidgetsBindingObserver {
  LiveMosaicController? _live;

  String get _id => widget.shareId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _live?.dispose();
    super.dispose();
  }

  // Back from the share sheet / WhatsApp / another app: catch up (no timers).
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() {
    ref.invalidate(collabStateProvider(_id));
    ref.invalidate(spaceInvitesProvider(_id));
    unawaited(_live?.refresh());
  }

  LiveMosaicController _liveFor() {
    return _live ??= LiveMosaicController(ref.read(collabApiProvider), _id)
      ..start();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(collabStateProvider(_id));
    final upload = ref.watch(collabUploaderProvider(_id));
    final st = async.value;
    final name = st?.name ?? 'Group mosaic';

    return Scaffold(
      appBar: AppBar(
        // Opened from a link: nothing underneath to go back to.
        leading: context.canPop()
            ? null
            : IconButton(
                icon: const Icon(Icons.home_outlined),
                tooltip: 'Home',
                onPressed: () => context.go('/'),
              ),
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          if (st?.isOrganiser == true)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'web') {
                  launchUrl(
                    Uri.parse(collabShareUrl(_id)),
                    mode: LaunchMode.externalApplication,
                  );
                } else if (v == 'delete') {
                  _deleteSpace(name);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'web', child: Text('Open the guest page')),
                PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete this group mosaic'),
                ),
              ],
            ),
        ],
      ),
      body: async.when(
        loading: () => Center(
          child: CircularProgressIndicator(color: AppColors.accent),
        ),
        error: (e, _) => _Problem(
          text: e is CollabLoadError && e.status == 404
              ? 'This group mosaic no longer exists.'
              : 'Could not load it. Check your connection and try again.',
          onRetry: e is CollabLoadError && e.status == 404 ? null : _refresh,
        ),
        data: (st) {
          final live = st.isLive ? _liveFor() : null;
          return RefreshIndicator(
            color: AppColors.accent,
            onRefresh: () async {
              _refresh();
              await ref
                  .read(collabStateProvider(_id).future)
                  .catchError((_) => st);
            },
            child: st.isOrganiser
                ? _OrganiserBody(
                    shareId: _id,
                    st: st,
                    upload: upload,
                    live: live,
                  )
                : _ContributorBody(
                    shareId: _id,
                    st: st,
                    upload: upload,
                    live: live,
                  ),
          );
        },
      ),
    );
  }

  Future<void> _deleteSpace(String name) async {
    final ok = await confirmDestructive(
      context,
      title: 'Delete “$name”?',
      message:
          'Everyone’s photos and the project are deleted for good, and the link stops working.',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    final done = await ref.read(collabApiProvider).deleteSpace(_id);
    if (!mounted) return;
    if (!done) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete it. Try again.')),
      );
      return;
    }
    ref.invalidate(collabSpacesProvider);
    context.pop();
  }
}

// ── Organiser ────────────────────────────────────────────────────────────────

class _OrganiserBody extends ConsumerWidget {
  const _OrganiserBody({
    required this.shareId,
    required this.st,
    required this.upload,
    required this.live,
  });

  final String shareId;
  final CollabState st;
  final CollabUploadState upload;
  final LiveMosaicController? live;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = st.tileItems;
    final pad = AppSpacing.screen;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, AppSpacing.x4, pad, 0),
          sliver: SliverList.list(
            children: [
              if (live != null) ...[
                _LiveOrganiser(shareId: shareId, st: st, live: live!),
                const SizedBox(height: AppSpacing.x4),
              ],
              _ShareCard(
                shareId: shareId,
                name: st.name ?? 'our mosaic',
                live: st.isLive,
                emphasise: st.isLive || st.tiles == 0,
              ),
              SpaceInvitesList(shareId: shareId),
              const SizedBox(height: AppSpacing.x4),
              if (!st.isLive) ...[
                _Progress(tiles: st.tiles, people: st.contributors),
                const SizedBox(height: AppSpacing.x4),
                _MainPictureCard(shareId: shareId, st: st),
                const SizedBox(height: AppSpacing.x4),
                if (st.tiles == 0)
                  Text(
                    'Nobody has added photos yet — send the link to the group. You’ll '
                    'get a notification when photos arrive.',
                    style: AppTypography.caption,
                  )
                else
                  PrimaryButton(
                    label: 'Build the mosaic',
                    icon: Icons.auto_awesome_mosaic_outlined,
                    onPressed: () => _openStudio(context, ref, st, live: false),
                  ),
                const SizedBox(height: AppSpacing.x3),
              ],
              _UploadBlock(
                shareId: shareId,
                upload: upload,
                label: 'Add photos yourself',
              ),
              const SizedBox(height: AppSpacing.x6),
              if (tiles.isNotEmpty) ...[
                Text('Photos (${st.tiles})', style: AppTypography.headline.copyWith(fontSize: 16)),
                const SizedBox(height: AppSpacing.x1),
                Text(
                  'Tap a photo to see who sent it or remove it.',
                  style: AppTypography.caption,
                ),
                const SizedBox(height: AppSpacing.x3),
              ],
            ],
          ),
        ),
        _PhotoGrid(shareId: shareId, items: tiles, canRemoveAll: true),
        SliverToBoxAdapter(
          child: SizedBox(
            height: AppSpacing.x8 + MediaQuery.paddingOf(context).bottom,
          ),
        ),
      ],
    );
  }
}

/// Opens the space's project in the studio (live: keeping the live arrangement).
Future<void> _openStudio(
  BuildContext context,
  WidgetRef ref,
  CollabState st, {
  required bool live,
}) async {
  final projectId = st.projectId;
  if (projectId == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not open the studio for this one. Pull down to refresh and try again.',
        ),
      ),
    );
    return;
  }
  final studio = ref.read(studioControllerProvider.notifier);
  ref.read(renderControllerProvider.notifier).reset();
  studio.loadProject(projectId);
  if (live) {
    final api = ref.read(collabApiProvider);
    unawaited(
      studio.useLiveLayout(
        api
            .liveLayout(projectId)
            .then((r) => r.isOk ? LiveLayout.fromJson(r.data) : null),
      ),
    );
  }
  final shareId = GoRouterState.of(context).pathParameters['shareId'];
  await context.push('/create/studio');
  // Back from the studio: a main picture chosen there is now the space's too.
  if (shareId != null) ref.invalidate(collabStateProvider(shareId));
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({
    required this.shareId,
    required this.name,
    required this.live,
    this.emphasise = true,
  });
  final String shareId, name;
  final bool live;

  /// "Send the link" is the screen's one orange button while photos are still being
  /// collected; once there are photos "Build the mosaic" takes that role.
  final bool emphasise;

  @override
  Widget build(BuildContext context) {
    final url = collabShareUrl(shareId);
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Invite people', style: AppTypography.headline.copyWith(fontSize: 16)),
          const SizedBox(height: AppSpacing.x1),
          Text(
            'They open the link and add photos from their phone — no account, no app.',
            style: AppTypography.caption,
          ),
          const SizedBox(height: AppSpacing.x3),
          (emphasise ? PrimaryButton.new : _secondary)(
            label: 'Send the link',
            icon: Icons.ios_share,
            onPressed: () {
              final box = context.findRenderObject() as RenderBox?;
              SharePlus.instance.share(
                ShareParams(
                  text: collabInviteMessage(name, shareId),
                  sharePositionOrigin: box == null
                      ? null
                      : box.localToGlobal(Offset.zero) & box.size,
                ),
              );
            },
          ),
          const SizedBox(height: AppSpacing.x2),
          Row(
            children: [
              Expanded(
                child: SecondaryButton(
                  label: 'QR code',
                  icon: Icons.qr_code_2,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          CollabQrScreen(shareId: shareId, name: name),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.x2),
              Expanded(
                child: SecondaryButton(
                  label: 'Copy link',
                  icon: Icons.link,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Link copied')),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.x2),
          SecondaryButton(
            label: 'Invite people on Imagia',
            icon: Icons.person_add_alt,
            onPressed: () => showInviteByEmailSheet(context, shareId),
          ),
        ],
      ),
    );
  }
}

/// The photo the mosaic recreates (collection spaces). The organiser chooses or
/// replaces it here; guests may suggest one from the web page, shown as choices. The
/// selected one is the project's main picture, so the studio opens with it. (It can
/// still be changed in the studio.)
class _MainPictureCard extends ConsumerWidget {
  const _MainPictureCard({required this.shareId, required this.st});
  final String shareId;
  final CollabState st;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bases = [
      for (final i in st.items)
        if (!i.isTile) i,
    ];
    final chosen = st.base;
    final upload = ref.watch(collabUploaderProvider(shareId));
    final uploader = ref.read(collabUploaderProvider(shareId).notifier);
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Main picture', style: AppTypography.headline.copyWith(fontSize: 16)),
          const SizedBox(height: AppSpacing.x1),
          Text(
            chosen == null
                ? 'The photo everyone’s photos will form — a portrait or a clear subject '
                      'works best.'
                : bases.length > 1
                ? 'Tap one to use it — guests suggested some.'
                : 'Everyone’s photos will form this picture.',
            style: AppTypography.caption,
          ),
          if (bases.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.x3),
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: bases.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: AppSpacing.x2),
                itemBuilder: (context, i) {
                  final b = bases[i];
                  final on = chosen?.id == b.id;
                  return GestureDetector(
                    onTap: on
                        ? null
                        : () async {
                            final ok = await ref
                                .read(collabApiProvider)
                                .selectBase(shareId, b.id);
                            if (!context.mounted) return;
                            if (!ok) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Could not change it. Try again.',
                                  ),
                                ),
                              );
                            }
                            ref.invalidate(collabStateProvider(shareId));
                          },
                    child: Stack(
                      children: [
                        Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: on ? AppColors.accent : AppColors.border,
                              width: on ? 2.5 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: _Thumb(item: b, onTap: null),
                        ),
                        if (on)
                          Positioned(
                            right: 4,
                            top: 4,
                            child: CircleAvatar(
                              radius: 10,
                              backgroundColor: AppColors.accent,
                              child: Icon(
                                Icons.check,
                                size: 14,
                                color: AppColors.background,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.x3),
          if (chosen != null) ...[
            SecondaryButton(
              label: 'Crop (square)',
              icon: Icons.crop,
              onPressed: upload.running
                  ? null
                  : () => cropSpaceBase(context, ref, shareId, chosen),
            ),
            const SizedBox(height: AppSpacing.x2),
          ],
          SecondaryButton(
            label: chosen == null
                ? 'Choose the main picture'
                : 'Use another photo',
            icon: Icons.photo_outlined,
            onPressed: upload.running
                ? null
                : () => uploader.pickAndUploadBase(select: true),
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.tiles, required this.people});
  final int tiles, people;

  @override
  Widget build(BuildContext context) {
    final goal = collabPhotoGoal(tiles);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$tiles photo${tiles == 1 ? '' : 's'}'
                '${people > 0 ? ' from $people ${people == 1 ? 'person' : 'people'}' : ''}',
                style: AppTypography.label,
              ),
            ),
            Text('aim: $goal', style: AppTypography.caption),
          ],
        ),
        const SizedBox(height: AppSpacing.x2),
        AppProgressBar(percent: (tiles / goal * 100).clamp(0.0, 100.0)),
        const SizedBox(height: AppSpacing.x1),
        Text(
          tiles < 200
              ? 'About 200 photos make a good mosaic; 300+ a great one.'
              : '✓ Enough for a great mosaic — more photos are still welcome.',
          style: AppTypography.caption,
        ),
      ],
    );
  }
}

// ── Live (organiser) ─────────────────────────────────────────────────────────

class _LiveOrganiser extends ConsumerStatefulWidget {
  const _LiveOrganiser({
    required this.shareId,
    required this.st,
    required this.live,
  });
  final String shareId;
  final CollabState st;
  final LiveMosaicController live;

  @override
  ConsumerState<_LiveOrganiser> createState() => _LiveOrganiserState();
}

class _LiveOrganiserState extends ConsumerState<_LiveOrganiser> {
  bool _busy = false;
  String? _status;
  double? _strength, _saturation, _recolor;
  Timer? _overlayDebounce;
  bool _changingSize = false;

  LiveMosaicController get _c => widget.live;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onLive);
  }

  @override
  void dispose() {
    _c.removeListener(_onLive);
    _overlayDebounce?.cancel();
    super.dispose();
  }

  void _onLive() {
    if (mounted) setState(() {});
  }

  Future<void> _start(int target, String mode) async {
    setState(() {
      _busy = true;
      _status = 'Setting up…';
    });
    final api = ref.read(collabApiProvider);
    var lastMeasured = -1, stuck = 0;
    try {
      while (mounted) {
        final res = await api.liveSetup(
          widget.shareId,
          target: target,
          mode: mode,
        );
        if (!mounted) return;
        if (res.status == 202) {
          final m = (res.data?['measured'] as num?)?.toInt() ?? 0;
          final t = (res.data?['total'] as num?)?.toInt() ?? 0;
          setState(() => _status = 'Measuring photos… $m of $t');
          if (m <= lastMeasured) {
            if (++stuck >= 3)
              throw 'It is taking too long — try again in a moment.';
          } else {
            stuck = 0;
          }
          lastMeasured = m;
          continue;
        }
        if (res.status == 402) {
          await _needToken();
          return;
        }
        if (!res.isOk) {
          throw res.error == 'no_base'
              ? 'Choose the main picture first.'
              : (res.error ?? 'Could not start it.');
        }
        break;
      }
      setState(() => _changingSize = false);
      await _c.refresh();
      ref.invalidate(collabStateProvider(widget.shareId));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _needToken() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceRaised,
        title: Text('1 token to start', style: AppTypography.title),
        content: Text(
          'A live mosaic costs 1 token, once — changing its size or shape later is free.',
          style: AppTypography.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Get tokens'),
          ),
        ],
      ),
    );
    if (go == true && mounted) context.push('/account');
  }

  void _overlay({double? strength, double? saturation, double? recolor}) {
    setState(() {
      if (strength != null) _strength = strength;
      if (saturation != null) _saturation = saturation;
      if (recolor != null) _recolor = recolor;
    });
    _overlayDebounce?.cancel();
    _overlayDebounce = Timer(const Duration(milliseconds: 350), () {
      ref
          .read(collabApiProvider)
          .liveOverlay(
            widget.shareId,
            strength: _strength,
            saturation: _saturation,
            recolor: _recolor,
          );
    });
  }

  Future<void> _rearrange() async {
    setState(() => _busy = true);
    final res = await ref.read(collabApiProvider).liveRearrange(widget.shareId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!res.isOk) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.error ?? 'Could not rearrange.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.st;
    final cfg = _c.config;
    final base = st.base;
    final upload = ref.watch(collabUploaderProvider(widget.shareId));

    // 1. The main picture.
    if (base == null) {
      return AppCard(
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('1 · Choose the main picture', style: AppTypography.headline.copyWith(fontSize: 16)),
            const SizedBox(height: AppSpacing.x1),
            Text(
              'The guests’ photos will form this picture, filling in live as they arrive.',
              style: AppTypography.caption,
            ),
            const SizedBox(height: AppSpacing.x3),
            PrimaryButton(
              label: 'Choose a photo',
              icon: Icons.photo_outlined,
              loading: upload.running,
              onPressed: upload.running
                  ? null
                  : () async {
                      await ref
                          .read(collabUploaderProvider(widget.shareId).notifier)
                          .pickAndUploadBase();
                      await _c.refresh();
                    },
            ),
          ],
        ),
      );
    }

    // 2. Size + shape (also "Change size").
    if (cfg == null || _changingSize) {
      return _LiveSetupCard(
        busy: _busy,
        status: _status,
        paid: st.livePaid,
        initialTarget: cfg?.target,
        initialMode: cfg?.mode,
        onCancel: cfg == null
            ? null
            : () => setState(() => _changingSize = false),
        onStart: _start,
      );
    }

    // 3. Running.
    final full = _c.placed >= cfg.spots;
    final aspect = (cfg.cols * cfg.cellAspect) / cfg.rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: AspectRatio(
            aspectRatio: math.max(0.6, aspect),
            child: LiveMosaicView(controller: _c),
          ),
        ),
        const SizedBox(height: AppSpacing.x2),
        Row(
          children: [
            Expanded(
              child: Text(
                '${_c.placed} of ${cfg.spots} spots · ${_c.contributors} '
                '${_c.contributors == 1 ? 'person' : 'people'}',
                style: AppTypography.label,
              ),
            ),
            if (full)
              Text(
                'Full 🎉',
                style: AppTypography.caption.copyWith(color: AppColors.success),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.x2),
        AppProgressBar(
          percent: cfg.spots == 0
              ? 0
              : (_c.placed / cfg.spots * 100).clamp(0.0, 100.0),
        ),
        if (full) ...[
          const SizedBox(height: AppSpacing.x2),
          Text(
            'Every spot is taken. Make it bigger to let more photos in.',
            style: AppTypography.caption,
          ),
        ],
        const SizedBox(height: AppSpacing.x3),
        PrimaryButton(
          label: 'Event screen',
          icon: Icons.tv,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) =>
                  LiveEventScreen(shareId: widget.shareId, name: st.name ?? ''),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.x2),
        Row(
          children: [
            Expanded(
              child: SecondaryButton(
                label: 'Big screen',
                icon: Icons.open_in_new,
                onPressed: () => launchUrl(
                  Uri.parse(collabLiveScreenUrl(widget.shareId)),
                  mode: LaunchMode.externalApplication,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.x2),
            Expanded(
              child: SecondaryButton(
                label: full ? 'Make it bigger' : 'Change size',
                icon: Icons.aspect_ratio,
                onPressed: _busy
                    ? null
                    : () => setState(() => _changingSize = true),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.x1),
          child: Text(
            '“Big screen” opens the event screen in your browser — for a laptop, TV or '
            'projector, share or cast it from there.',
            style: AppTypography.caption,
          ),
        ),
        const SizedBox(height: AppSpacing.x3),
        _Slider(
          label: 'Photo blend',
          value: _strength ?? _c.overlayStrength,
          min: 0,
          max: 0.5,
          shown:
              '${(((_strength ?? _c.overlayStrength) / 0.5) * 100).round()}%',
          onChanged: (v) => _overlay(strength: v),
        ),
        _Slider(
          // Each photo toned toward its spot of the main picture (the studio's Tile
          // colour — saved on the project, so the export matches).
          label: 'Tile colour',
          value: _recolor ?? _c.recolor,
          min: 0,
          max: 1,
          shown: '${((_recolor ?? _c.recolor) * 100).round()}%',
          onChanged: (v) => _overlay(recolor: v),
        ),
        _Slider(
          label: 'Saturation',
          value: _saturation ?? _c.saturation,
          min: 1,
          max: 1.5,
          shown:
              '${((((_saturation ?? _c.saturation) - 1) / 0.5) * 100).round()}%',
          onChanged: (v) => _overlay(saturation: v),
        ),
        TextButton.icon(
          onPressed: _busy ? null : _rearrange,
          icon: const Icon(Icons.shuffle, size: 18),
          label: const Text('Rearrange for the best match'),
        ),
        const SizedBox(height: AppSpacing.x2),
        PrimaryButton(
          label: 'Finish & export',
          icon: Icons.auto_awesome_mosaic_outlined,
          onPressed: _c.placed == 0
              ? null
              : () => _openStudio(context, ref, st, live: true),
        ),
        const SizedBox(height: AppSpacing.x1),
        Text(
          'Opens the studio with exactly this arrangement, ready to download.',
          style: AppTypography.caption,
        ),
      ],
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.shown,
    required this.onChanged,
  });
  final String label, shown;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 92, child: Text(label, style: AppTypography.caption)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            shown,
            textAlign: TextAlign.right,
            style: AppTypography.caption,
          ),
        ),
      ],
    );
  }
}

class _LiveSetupCard extends StatefulWidget {
  const _LiveSetupCard({
    required this.busy,
    required this.status,
    required this.paid,
    required this.onStart,
    this.onCancel,
    this.initialTarget,
    this.initialMode,
  });

  final bool busy, paid;
  final String? status;
  final int? initialTarget;
  final String? initialMode;
  final VoidCallback? onCancel;
  final Future<void> Function(int target, String mode) onStart;

  @override
  State<_LiveSetupCard> createState() => _LiveSetupCardState();
}

class _LiveSetupCardState extends State<_LiveSetupCard> {
  static const _sizes = [500, 1000, 2000, 4000];
  late int _target = widget.initialTarget ?? 1000;
  late String _mode = widget.initialMode ?? 'square';

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, bool on, VoidCallback tap) => ChoiceChip(
      label: Text(label),
      selected: on,
      onSelected: widget.busy ? null : (_) => tap(),
      selectedColor: AppColors.primaryBright,
      backgroundColor: AppColors.background,
      side: BorderSide(color: AppColors.border),
      labelStyle: AppTypography.caption.copyWith(color: AppColors.textPrimary),
    );
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.onCancel == null ? '2 · How big?' : 'Change size',
            style: AppTypography.label,
          ),
          const SizedBox(height: AppSpacing.x1),
          Text(
            'How many photos it holds. Guests can add photos until it is full.',
            style: AppTypography.caption,
          ),
          const SizedBox(height: AppSpacing.x2),
          Wrap(
            spacing: AppSpacing.x2,
            runSpacing: AppSpacing.x2,
            children: [
              for (final n in _sizes)
                chip(
                  n >= 1000 ? '${n ~/ 1000},000' : '$n',
                  _target == n,
                  () => setState(() => _target = n),
                ),
              if (!_sizes.contains(_target)) chip('$_target', true, () {}),
            ],
          ),
          const SizedBox(height: AppSpacing.x3),
          Text('Photo shape', style: AppTypography.caption),
          const SizedBox(height: AppSpacing.x2),
          Wrap(
            spacing: AppSpacing.x2,
            children: [
              chip(
                'Square',
                _mode == 'square',
                () => setState(() => _mode = 'square'),
              ),
              chip(
                'Portrait',
                _mode == 'portrait',
                () => setState(() => _mode = 'portrait'),
              ),
              chip(
                'Landscape',
                _mode == 'landscape',
                () => setState(() => _mode = 'landscape'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.x4),
          if (widget.status != null) ...[
            Text(widget.status!, style: AppTypography.caption),
            const SizedBox(height: AppSpacing.x2),
          ],
          PrimaryButton(
            label: widget.onCancel != null
                ? 'Apply'
                : (widget.paid
                      ? 'Start the live mosaic'
                      : 'Start the live mosaic · 1 token'),
            loading: widget.busy,
            onPressed: widget.busy
                ? null
                : () => widget.onStart(_target, _mode),
          ),
          if (widget.onCancel != null)
            TextButton(
              onPressed: widget.busy ? null : widget.onCancel,
              child: const Text('Cancel'),
            ),
        ],
      ),
    );
  }
}

// ── Contributor ──────────────────────────────────────────────────────────────

class _ContributorBody extends ConsumerWidget {
  const _ContributorBody({
    required this.shareId,
    required this.st,
    required this.upload,
    required this.live,
  });

  final String shareId;
  final CollabState st;
  final CollabUploadState upload;
  final LiveMosaicController? live;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = st.tileItems.where((i) => i.mine).toList();
    final name = st.name ?? 'the mosaic';
    final pad = AppSpacing.screen;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, AppSpacing.x4, pad, 0),
          sliver: SliverList.list(
            children: [
              Text(name, style: AppTypography.display),
              const SizedBox(height: AppSpacing.x2),
              Text(
                'Someone is making a photo mosaic for “$name”. Add your photos — every '
                'photo becomes a tile.',
                style: AppTypography.body.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.x4),
              if (live != null) ...[
                _ContributorLive(
                  live: live!,
                  mine: {for (final m in mine) m.id},
                ),
                const SizedBox(height: AppSpacing.x4),
              ],
              _UploadBlock(
                shareId: shareId,
                upload: upload,
                label: 'Add your photos',
                primary: true,
                full:
                    live != null &&
                    live!.config != null &&
                    live!.placed >= live!.config!.spots,
              ),
              const SizedBox(height: AppSpacing.x3),
              if (!st.isLive)
                Text(
                  '${st.tiles} photo${st.tiles == 1 ? '' : 's'} from ${st.contributors} '
                  '${st.contributors == 1 ? 'person' : 'people'} so far',
                  style: AppTypography.caption,
                ),
              const SizedBox(height: AppSpacing.x4),
              SecondaryButton(
                label: 'Invite someone else',
                icon: Icons.person_add_alt,
                onPressed: () => SharePlus.instance.share(
                  ShareParams(text: collabInviteMessage(name, shareId)),
                ),
              ),
              const SizedBox(height: AppSpacing.x6),
              if (mine.isNotEmpty) ...[
                Text(
                  'Your photos (${mine.length})',
                  style: AppTypography.label,
                ),
                const SizedBox(height: AppSpacing.x3),
              ],
            ],
          ),
        ),
        _PhotoGrid(shareId: shareId, items: mine, canRemoveAll: false),
        SliverToBoxAdapter(
          child: SizedBox(
            height: AppSpacing.x8 + MediaQuery.paddingOf(context).bottom,
          ),
        ),
      ],
    );
  }
}

class _ContributorLive extends StatelessWidget {
  const _ContributorLive({required this.live, required this.mine});
  final LiveMosaicController live;
  final Set<String> mine;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: live,
      builder: (context, _) {
        final cfg = live.config;
        if (cfg == null) {
          return Text(
            'The live mosaic starts soon — your photos will appear in it.',
            style: AppTypography.caption,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.card),
              child: AspectRatio(
                aspectRatio: math.max(
                  0.6,
                  (cfg.cols * cfg.cellAspect) / cfg.rows,
                ),
                child: LiveMosaicView(controller: live, mine: mine),
              ),
            ),
            const SizedBox(height: AppSpacing.x2),
            Text(
              '${live.placed} of ${cfg.spots} spots filled'
              '${mine.isNotEmpty ? ' · your photos glow' : ''}',
              style: AppTypography.caption,
            ),
          ],
        );
      },
    );
  }
}

// ── Shared pieces ────────────────────────────────────────────────────────────

class _UploadBlock extends ConsumerWidget {
  const _UploadBlock({
    required this.shareId,
    required this.upload,
    required this.label,
    this.primary = false,
    this.full = false,
  });

  final String shareId;
  final CollabUploadState upload;
  final String label;
  final bool primary, full;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(collabUploaderProvider(shareId).notifier);
    if (full || upload.full) {
      return AppCard(
        padding: const EdgeInsets.all(AppSpacing.x4),
        child: Text(
          'This mosaic is full 🎉',
          style: AppTypography.label,
          textAlign: TextAlign.center,
        ),
      );
    }
    if (upload.running) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Adding ${upload.done + upload.failed + 1 > upload.total ? upload.total : upload.done + upload.failed + 1} of ${upload.total}…',
            style: AppTypography.label,
          ),
          const SizedBox(height: AppSpacing.x2),
          AppProgressBar(percent: upload.progress * 100),
          const SizedBox(height: AppSpacing.x1),
          Text(
            'Keep the app open until it finishes.',
            style: AppTypography.caption,
          ),
        ],
      );
    }
    final button = primary
        ? PrimaryButton(
            label: label,
            icon: Icons.add_a_photo_outlined,
            onPressed: notifier.pickAndUpload,
          )
        : SecondaryButton(
            label: label,
            icon: Icons.add_photo_alternate_outlined,
            onPressed: notifier.pickAndUpload,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (upload.lastBatch > 0) ...[
          Text(
            'You added ${upload.lastBatch} photo${upload.lastBatch == 1 ? '' : 's'} 🎉',
            style: AppTypography.label.copyWith(color: AppColors.success),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.x2),
        ],
        if (upload.error != null) ...[
          Text(
            upload.error!,
            style: AppTypography.caption.copyWith(color: AppColors.error),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.x2),
        ],
        button,
      ],
    );
  }
}

class _PhotoGrid extends ConsumerWidget {
  const _PhotoGrid({
    required this.shareId,
    required this.items,
    required this.canRemoveAll,
  });
  final String shareId;
  final List<CollabItem> items;
  final bool canRemoveAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screen),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
        ),
        itemCount: items.length,
        itemBuilder: (context, i) => _Thumb(
          item: items[i],
          onTap: () => _openPhoto(context, ref, items[i]),
        ),
      ),
    );
  }

  Future<void> _openPhoto(
    BuildContext context,
    WidgetRef ref,
    CollabItem item,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      useSafeArea: true,
      // Taller than the default half-screen cap, so a portrait photo + its actions fit.
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _PhotoSheet(
        item: item,
        canCrop: canRemoveAll && item.tileKey != null,
      ),
    );
    if (!context.mounted) return;
    if (action == 'crop') {
      await cropSpaceTile(context, ref, shareId, item);
      return;
    }
    if (action != 'remove') return;
    final ok = await confirmDestructive(
      context,
      title: 'Remove this photo?',
      message: 'It is deleted from the group mosaic.',
    );
    if (!ok) return;
    final done = await ref
        .read(collabApiProvider)
        .deleteContribution(shareId, item.id);
    if (!context.mounted) return;
    if (!done) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not remove it.')));
    }
    ref.invalidate(collabStateProvider(shareId));
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({required this.item, required this.onTap});
  final CollabItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(collabThumbProvider(item.id)).value;
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: ColoredBox(
          color: AppColors.surfaceRaised,
          child: bytes == null
              ? const SizedBox.expand()
              : Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  cacheWidth: 256,
                ),
        ),
      ),
    );
  }
}

class _PhotoSheet extends ConsumerWidget {
  const _PhotoSheet({required this.item, this.canCrop = false});
  final CollabItem item;

  /// The organiser can crop it (square, for the studio's Square mode).
  final bool canCrop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(collabThumbProvider(item.id)).value;
    final who = item.mine
        ? 'You'
        : (item.contributorName?.trim().isNotEmpty == true
              ? item.contributorName!
              : 'Someone');
    // Scrolls rather than overflowing on short screens / large text.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.screen),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (bytes != null)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.55,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.card),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          const SizedBox(height: AppSpacing.x3),
          Text(
            'Added by $who',
            style: AppTypography.label,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.x3),
          if (canCrop)
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'crop'),
              icon: Icon(Icons.crop, color: AppColors.accent),
              label: Text(
                'Crop (square)',
                style: AppTypography.label.copyWith(color: AppColors.accent),
              ),
            ),
          TextButton.icon(
            onPressed: () => Navigator.pop(context, 'remove'),
            icon: Icon(Icons.delete_outline, color: AppColors.error),
            label: Text(
              'Remove',
              style: AppTypography.label.copyWith(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.text, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.x8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 48, color: AppColors.textMuted),
            const SizedBox(height: AppSpacing.x3),
            Text(text, style: AppTypography.body, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: AppSpacing.x3),
              TextButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ],
        ),
      ),
    );
  }
}

/// Square crop of one photo, saved where the studio's Square mode reads it (the same
/// crop slot the web's collab page and the studio use), so the mosaic frames it so.
Future<void> cropSpaceTile(
  BuildContext context,
  WidgetRef ref,
  String shareId,
  CollabItem item,
) async {
  final key = item.tileKey;
  if (key == null) return;
  final api = ref.read(collabApiProvider);
  final messenger = ScaffoldMessenger.of(context);
  final bytes = await api.imageBytes(item.id, size: 512);
  if (bytes == null) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not load the photo.')),
    );
    return;
  }
  final image = await decodeThumbnail(bytes, 1024);
  // The current crop, from the space's project.
  TileCrop? initial;
  final projectId = ref.read(collabStateProvider(shareId)).value?.projectId;
  if (projectId != null) {
    final p = await ref.read(projectsApiProvider).get(projectId);
    initial = p.data?.tileCrops[key];
  }
  if (!context.mounted) {
    image.dispose();
    return;
  }
  final result = await Navigator.of(context).push<TileCropResult>(
    MaterialPageRoute(
      builder: (_) => TileCropScreen(
        image: image,
        title: 'Crop photo',
        initial: initial,
        cropPortraitTop: true,
        cellAspect: 1,
        loadFullImage: () => api.imageBytes(item.id, size: 1024),
      ),
    ),
  );
  image.dispose();
  if (result == null) return;
  if (result.removed) {
    await api.deleteContribution(shareId, item.id);
  } else {
    final ok = await api.setCrop(
      shareId,
      key,
      result.cleared ? null : result.crop?.toJson(),
    );
    if (!ok) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save the crop.')),
      );
    }
  }
  ref.invalidate(collabStateProvider(shareId));
}

/// Square crop of the main picture: the cropped picture is added as a new main picture
/// and selected (the original stays among the choices).
Future<void> cropSpaceBase(
  BuildContext context,
  WidgetRef ref,
  String shareId,
  CollabItem base,
) async {
  final api = ref.read(collabApiProvider);
  final messenger = ScaffoldMessenger.of(context);
  final bytes = await api.imageBytes(base.id, size: 1024);
  if (bytes == null) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not load the picture.')),
    );
    return;
  }
  final image = await decodeThumbnail(bytes, 2400);
  if (!context.mounted) {
    image.dispose();
    return;
  }
  final cropped = await Navigator.of(context).push<Uint8List>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) =>
          BaseCropScreen(image: image, originalBytes: bytes, squareOnly: true),
    ),
  );
  image.dispose();
  if (cropped == null) return;
  final ok = await ref
      .read(collabUploaderProvider(shareId).notifier)
      .uploadBaseBytes(cropped, 'main-picture-square');
  if (!ok) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not save the crop.')),
    );
  }
}

/// [SecondaryButton] with [PrimaryButton]'s constructor shape, so a call site can pick
/// either by emphasis.
Widget _secondary({
  Key? key,
  required String label,
  VoidCallback? onPressed,
  bool loading = false,
  IconData? icon,
  bool fullWidth = true,
}) =>
    SecondaryButton(key: key, label: label, onPressed: onPressed, icon: icon, fullWidth: fullWidth);
