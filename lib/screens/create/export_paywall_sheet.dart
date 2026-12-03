import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../../api/funnel_api.dart';
import '../../collage/collage_renderer.dart' show collageExportLong, collageOutputSize;
import '../../state/collage_controller.dart' show collageControllerProvider, collageParamsFrom, layPile;
import '../../mosaic/download_tiers.dart';
import '../../mosaic/hires_tiles.dart';
import '../../mosaic/preview_painter.dart' show sharperTile;
import '../../mosaic/recolor_bake.dart';
import '../../services/iap_service.dart';
import '../../state/auth_controller.dart';
import '../../state/features_providers.dart';
import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/primary_button.dart';
import '../../wordart/wordart_renderer.dart';
import 'mosaic_inspector.dart';
import 'wordart_preview.dart' show wordartParamsFromState;

/// Physical size of one logical pixel (Flutter's density-independent unit: 1/163 in on
/// iOS, 1/160 in on Android).
double get _cmPerLogicalPx => 2.54 / (Platform.isIOS ? 163 : 160);

/// The export paywall (no tokens): the user's own design framed on a wall + a 100% crop
/// (photo mosaic) or a phone wallpaper (word art), what the export contains, a one-tap
/// in-app purchase that continues straight to the export. Same idea as the web purchase
/// popup. (The free small version was removed on 2026-11-23, on the web too.)
///
/// Three sizes (lib/mosaic/download_tiers.dart): Social / HD / Ultra HD, each showing the
/// exact pixel size of THIS picture's file, and the inspector shows the chosen one.
///
/// Returns the tier bought here — or one already held and used — (the caller then
/// starts the export at that size); null when closed.
///
/// [initialTier] overrides the preselected size (used for the App Store screenshots).
Future<DownloadTier?> showExportPaywall(
  BuildContext context,
  WidgetRef ref, {
  DownloadTier? initialTier,
}) async {
  return showModalBottomSheet<DownloadTier>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Leave a strip of the screen above the sheet: the content is taller than the
    // screen now (the inspector), so without it there is nothing to tap to close.
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.9,
    ),
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _ExportPaywall(initialTier: initialTier),
  );
}

class _ExportPaywall extends ConsumerStatefulWidget {
  const _ExportPaywall({this.initialTier});
  final DownloadTier? initialTier;

  @override
  ConsumerState<_ExportPaywall> createState() => _ExportPaywallState();
}

class _ExportPaywallState extends ConsumerState<_ExportPaywall> {
  late final String _mode;
  late final bool _wordArt, _photo;
  late final TierFamily _family;
  ui.Image? _preview;

  /// The store's products per tier (localized prices); empty until loaded.
  final Map<DownloadTier, ProductDetails> _products = {};

  /// The size picked (preselected: one they already hold, else HD).
  DownloadTier _tier = DownloadTier.hd;
  bool _iapReady = false, _buying = false, _paid = false;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  // Sharp copies of the photos for the inspector's zoomed views (photo mosaics only).
  HiResTiles? _hr;

  /// Every tier's exact file size for this picture, once known.
  Map<DownloadTier, Size>? _sizes;
  Size? get _exportSize => _sizes?[_tier];

  /// Word art: the layout the export bakes (vector words — the inspector redraws any
  /// window of it sharp), once packed. Its layout size is known up front.
  WordArtGeometry? _waGeo;
  Size? _waLayout;

  /// Word art has no photos to sharpen later; the inspector still wants a listenable.
  final ValueNotifier<int> _noSharper = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    final s = ref.read(studioControllerProvider);
    _mode = s.settings.mosaicMode;
    _wordArt = _mode == 'wordart';
    _photo = !_wordArt && s.plan != null && _mode != 'collage';
    _family = tierFamily(_mode);
    final user = ref.read(authControllerProvider).user;
    if ((user?.hdBalance ?? 0) > 0) {
      _tier = DownloadTier.hd;
    } else if ((user?.socialBalance ?? 0) > 0) {
      _tier = DownloadTier.social;
    }
    if (widget.initialTier != null) _tier = widget.initialTier!;
    final thumb = s.base?.thumbnail;
    if (_wordArt && thumb != null) {
      final k = wordartLayoutLong / math.max(thumb.width, thumb.height);
      _waLayout = Size(
        (thumb.width * k).roundToDouble(),
        (thumb.height * k).roundToDouble(),
      );
    }
    trackFunnel(ref, 'purchase_modal_shown', mode: _mode);
    if (_photo) {
      final ctl = ref.read(studioControllerProvider.notifier);
      _hr = HiResTiles(
        fetch: (id) async {
          for (final t in ref.read(studioControllerProvider).tiles) {
            if (t.id == id) return ctl.tilePhotoBytes(t.blobUrl);
          }
          return null;
        },
      );
    }
    unawaited(_loadPictures());
    unawaited(_loadSizes());
    unawaited(_initIap());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _hr?.dispose();
    _noSharper.dispose();
    if (!_paid) trackFunnel(ref, 'purchase_modal_closed', mode: _mode);
    super.dispose();
  }

  // ── pictures ────────────────────────────────────────────────────────────────

  Future<void> _loadPictures() async {
    try {
      if (_photo) {
        final p = await _bakePhoto(800);
        if (mounted) setState(() => _preview = p);
      } else if (_wordArt) {
        final p = await _renderWordArt(800);
        if (mounted) setState(() => _preview = p);
      }
    } catch (_) {
      /* the sheet still works without the pictures */
    }
  }

  /// The photo mosaic exactly as the studio shows it (tiles + recolour + grade).
  Future<ui.Image?> _bakePhoto(double longSide, {Rect? win}) async {
    final s = ref.read(studioControllerProvider);
    final plan = s.plan;
    if (plan == null) return null;
    final w = win ?? Rect.fromLTWH(0, 0, plan.baseWidth, plan.baseHeight);
    final k = longSide / math.max(w.width, w.height);
    final tiles = s.tileImages;
    return bakeMosaicWindow(
      plan: plan,
      tileCrops: plan.tileCrops,
      imageFor: (p, _) => tiles[p.tileId],
      win: w,
      outW: math.max(1, (w.width * k).round()),
      outH: math.max(1, (w.height * k).round()),
      tileRecolor: s.settings.tileRecolor,
      outputSaturation: s.settings.outputSaturation,
      tintStrength: s.settings.tintStrength,
      overlay: s.base?.overlay,
    );
  }

  /// The inspector's baker: any window of the mosaic at any size, from the sharpest
  /// photo copies held (it asks for sharper ones as it goes).
  Future<ui.Image?> _bakeWindow(Rect win, int outW, int outH) async {
    final s = ref.read(studioControllerProvider);
    final plan = s.plan, hr = _hr;
    if (plan == null || hr == null) return null;
    final thumbs = s.tileImages;
    return bakeMosaicWindow(
      plan: plan,
      tileCrops: plan.tileCrops,
      imageFor: (p, need) {
        final thumb = thumbs[p.tileId];
        return thumb == null ? null : sharperTile(hr, p.tileId, thumb, need);
      },
      win: win,
      outW: outW,
      outH: outH,
      tileRecolor: s.settings.tileRecolor,
      outputSaturation: s.settings.outputSaturation,
      tintStrength: s.settings.tintStrength,
      overlay: s.base?.overlay,
    );
  }

  /// A window of the word art (layout px), drawn sharp from the vector layout.
  Future<ui.Image?> _bakeWordArtWindow(Rect win, int outW, int outH) async {
    final geo = _waGeo, size = _waLayout;
    if (geo == null || size == null) return null;
    return renderWordArtCrop(
      geo,
      size.width.round(),
      size.height.round(),
      win,
      outW,
      outH,
    );
  }

  /// The word art exactly as the preview lays it out (same inputs as the export bake).
  Future<ui.Image?> _renderWordArt(double longSide) async {
    final studio = ref.read(studioControllerProvider);
    final base = studio.base;
    if (base == null) return null;
    // Same sampling + layout size as the studio preview and the export bake.
    final src = await wordArtSourceFromImage(base.thumbnail);
    if (src == null) return null;
    final lw = src.w, lh = src.h;
    final geo = await buildWordArtFromSource(
      src,
      wordartParamsFromState(studio),
    );
    if (mounted) {
      setState(() => _waGeo = geo);
      // A zoomed view opened before the words were packed: draw it now.
      _noSharper.value++;
    }
    final k = longSide / math.max(lw, lh);
    return renderWordArtCrop(
      geo,
      lw,
      lh,
      ui.Rect.fromLTWH(0, 0, lw.toDouble(), lh.toDouble()),
      math.max(1, (lw * k).round()),
      math.max(1, (lh * k).round()),
    );
  }

  /// Mirrors the export (render_controller): photo modes = the server's in-app max
  /// resolution on the long side, word art / stone = 10,000 px, collage = the server's
  /// collage size in the chosen frame — each capped to the tier's size.
  Future<void> _loadSizes() async {
    try {
      final s = ref.read(studioControllerProvider);
      Map<DownloadTier, Size>? sizes;
      if (_mode == 'collage') {
        // The frame the server will really make: the same pile the export lays
        // (render_controller._startCollage), trimmed like the server (collageOutputSize).
        final collage = ref.read(collageControllerProvider.notifier);
        if (!collage.settled) return;
        final params = collageParamsFrom(s, collage.seedNonce);
        final placements = await layPile(collage.pieces(), params);
        final kept = [for (final p in placements) if (collage.sourceFor(p.tileId, p.kind) != null) p];
        final full = await ref.read(collageExportLongProvider.future) ?? collageExportLong.round();
        sizes = {
          for (final t in DownloadTier.values)
            t: () {
              final o = collageOutputSize(kept, params, tierLongSide(t, _family, full));
              return Size(o.w.toDouble(), o.h.toDouble());
            }(),
        };
      } else if (_family != TierFamily.photo && s.base != null) {
        // render-generative at 10,000 px; word art in the baked layout's shape (what the
        // server scales), stone in the photo's. render_controller sends the same size.
        final aspect = _wordArt && _waLayout != null
            ? _waLayout!.width / _waLayout!.height
            : s.base!.thumbnail.width / s.base!.thumbnail.height;
        sizes = {for (final t in DownloadTier.values) t: sizeForLong(tierLongSide(t, _family, 10000), aspect)};
      } else if (_photo && s.plan != null) {
        final aspect = s.plan!.baseWidth / s.plan!.baseHeight;
        final full = await ref.read(maxResolutionProvider.future);
        if (full == null || full <= 0) return;
        sizes = {for (final t in DownloadTier.values) t: sizeForLong(tierLongSide(t, _family, full), aspect)};
      }
      if (sizes == null || !mounted) return;
      final done = sizes;
      setState(() => _sizes = done);
    } catch (_) {
      /* keep the generic wording */
    }
  }

  static String _px(double v) => v.round().toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );

  // ── purchase ────────────────────────────────────────────────────────────────

  Future<void> _initIap() async {
    final iap = ref.read(iapServiceProvider);
    _sub = iap.purchaseStream.listen(_onPurchases, onError: (_) {});
    try {
      final ok = await iap.available();
      final products = ok ? await iap.loadProducts() : const <ProductDetails>[];
      if (!mounted) return;
      setState(() {
        for (final p in products) {
          final t = tierOfProduct(p.id);
          if (t != null) _products[t] = p;
        }
        // Debug only: stand-in prices while the store has none yet — so the sheet can
        // be photographed for App Store review before the products are approved (the
        // account screen does the same). A release build never shows them.
        if (kDebugMode) {
          for (final t in DownloadTier.values) {
            _products.putIfAbsent(
              t,
              () => ProductDetails(
                id: t.productId,
                title: '${t.label} download',
                description: '${t.label} download',
                price: t.fallbackPrice,
                rawPrice: double.parse(t.fallbackPrice.substring(1)),
                currencyCode: 'EUR',
              ),
            );
          }
        }
        _iapReady = ok;
      });
    } catch (_) {
      /* falls back to the token packs screen */
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    final iap = ref.read(iapServiceProvider);
    for (final p in purchases) {
      final tier = tierOfProduct(p.productID);
      if (tier == null) continue;
      switch (p.status) {
        case PurchaseStatus.pending:
          if (mounted) setState(() => _buying = true);
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          try {
            await iap.verifyAndComplete(p);
            await ref.read(authControllerProvider.notifier).refreshUser();
            _paid = true;
            // Export the size that was paid for (normally the one selected).
            if (mounted) Navigator.of(context).pop(tier);
          } catch (e) {
            _snack('Purchase verification failed — please try again.');
            if (mounted) setState(() => _buying = false);
          }
        case PurchaseStatus.error:
          await iap.complete(p);
          _snack(p.error?.message ?? 'Purchase failed.');
          if (mounted) setState(() => _buying = false);
        case PurchaseStatus.canceled:
          if (mounted) setState(() => _buying = false);
      }
    }
  }

  /// Downloads of [t] already bought (Social / HD from an earlier purchase).
  int _held(DownloadTier t) {
    final u = ref.read(authControllerProvider).user;
    return switch (t) {
      DownloadTier.hd => u?.hdBalance ?? 0,
      DownloadTier.social => u?.socialBalance ?? 0,
      DownloadTier.ultra => u?.tokenBalance ?? 0,
    };
  }

  Future<void> _buy() async {
    final tier = _tier;
    // Already holds one of this size: use it — no purchase.
    if (_held(tier) > 0) {
      _paid = true;
      Navigator.of(context).pop(tier);
      return;
    }
    trackFunnel(ref, 'checkout_click', mode: _mode, meta: {'tier': tier.wire});
    final product = _products[tier];
    if (product == null || !_iapReady) {
      // Store not reachable / product missing.
      if (tier == DownloadTier.ultra) {
        // The packs screen can still sell Ultra HD.
        Navigator.of(context).pop();
        if (mounted) context.push('/account');
      } else {
        _snack(
          'The store is not available right now — please try again later.',
        );
      }
      return;
    }
    setState(() => _buying = true);
    try {
      await ref.read(iapServiceProvider).buy(product);
    } catch (_) {
      _snack('Could not start the purchase.');
      if (mounted) setState(() => _buying = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ── UI ──────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final title = _wordArt
        ? 'Your word art'
        : _photo
        ? 'Your mosaic, in full detail'
        : 'Download your picture';
    final subtitle = _wordArt
        ? 'For a poster, a canvas, a gift or your phone.'
        : _photo
        ? 'Every tile is one of your photos.'
        : 'Choose the size you need — you see the exact file size before you pay.';
    final size = _exportSize;
    final dims = size == null
        ? null
        : '${_px(size.width)} × ${_px(size.height)} px';
    final ultra = _tier == DownloadTier.ultra;
    // (text, included) — word art's vector files come with Ultra HD only.
    final perks = <(String, bool)>[
      (dims != null ? '$dims JPG' : 'High-resolution JPG', true),
      if (_wordArt) ...[
        ('Print-ready PDF${ultra ? '' : ' · Ultra HD only'}', ultra),
        (
          'Vector SVG — scales to any size${ultra ? '' : ' · Ultra HD only'}',
          ultra,
        ),
      ] else if (_photo)
        ('Every tile is a real photo — zoom in anywhere', true),
      ('Saved to Photos and to your downloads', true),
    ];
    final rich = _wordArt || _photo;

    // The content scrolls (and the inspector takes drags), so swipe-down can't close the
    // sheet — a close button that stays put does.
    return Stack(
      children: [
        _content(title: title, subtitle: subtitle, perks: perks, rich: rich),
        Positioned(
          top: 4,
          right: 4,
          child: IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }

  /// The three sizes, each with this picture's exact file size; tapping one re-sizes
  /// the inspector above.
  Widget _tierCards() {
    String use(DownloadTier t, Size? sz) {
      if (t == DownloadTier.social) return 'Phone, screens & social media';
      if (t == DownloadTier.ultra && _wordArt) {
        return '+ PDF & vector SVG: any print size';
      }
      if (sz == null) return '';
      final cm = printCmRange(math.max(sz.width, sz.height));
      return t == DownloadTier.ultra
          ? 'Big prints, up to $cm cm'
          : 'Prints up to $cm cm';
    }

    // Equal-height cards: stretch needs a bounded height, and this sits in a scroll view.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final t in DownloadTier.values) ...[
            if (t != DownloadTier.social) const SizedBox(width: AppSpacing.x2),
            Expanded(
              child: _TierCard(
                label: t.label,
                price: _products[t]?.price ?? t.fallbackPrice,
                size: _sizes?[t] == null
                    ? '…'
                    : '${_px(_sizes![t]!.width)} × ${_px(_sizes![t]!.height)} px',
                use: use(t, _sizes?[t]),
                held: _held(t),
                badge: t == DownloadTier.hd ? 'Most popular' : null,
                selected: t == _tier,
                onTap: _buying ? null : () => setState(() => _tier = t),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _content({
    required String title,
    required String subtitle,
    required List<(String, bool)> perks,
    required bool rich,
  }) {
    final held = _held(_tier) > 0;
    final price = _products[_tier]?.price ?? _tier.fallbackPrice;
    final fileLong = _exportSize == null
        ? null
        : math.max(_exportSize!.width, _exportSize!.height);
    // The real-size view: a print this file is sharp at (~200 dpi), at most 80 cm.
    final printCm = fileLong == null
        ? 80.0
        : math.min(80.0, (fileLong / 200 * 2.54).roundToDouble());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.x4,
        AppSpacing.x3,
        AppSpacing.x4,
        AppSpacing.x6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.x4),
          // What is being sold: a digital file (the wall / print size only illustrate it).
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppColors.accent.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.cloud_download_outlined,
                    size: 14,
                    color: AppColors.accent,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Digital file',
                    style: AppTypography.caption.copyWith(
                      color: AppColors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.x2),
          Text(title, style: AppTypography.title, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.x1),
          Text(
            subtitle,
            style: AppTypography.caption,
            textAlign: TextAlign.center,
          ),
          if (_photo && _hr != null) ...[
            const SizedBox(height: AppSpacing.x3),
            MosaicInspector(
              // A new file size → a fresh inspector (its views are laid out for one size).
              key: ValueKey(_tier),
              planSize: Size(
                ref.read(studioControllerProvider).plan!.baseWidth,
                ref.read(studioControllerProvider).plan!.baseHeight,
              ),
              fileSize: _exportSize,
              whole: _preview,
              bake: _bakeWindow,
              sharperTiles: _hr!.version,
              cmPerLogicalPx: _cmPerLogicalPx,
              printCm: printCm,
            ),
          ] else if (_wordArt && _waLayout != null) ...[
            // Same "look before you buy" view as the web popup: whole picture, real-size
            // print patch, 100% pixels of the chosen file.
            const SizedBox(height: AppSpacing.x3),
            MosaicInspector(
              key: ValueKey(_tier),
              planSize: _waLayout!,
              fileSize: _exportSize,
              whole: _preview,
              bake: _bakeWordArtWindow,
              sharperTiles: _noSharper,
              cmPerLogicalPx: _cmPerLogicalPx,
              printCm: printCm,
              words: true,
            ),
          ] else if (rich) ...[
            const SizedBox(height: AppSpacing.x4),
            SizedBox(
              height: 190,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 3,
                    child: _Mockup(
                      label: 'On your wall',
                      child: _WallFrame(image: _preview),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.x3),
                  Expanded(
                    flex: 2,
                    child: _Mockup(
                      label: 'As a wallpaper',
                      child: _Phone(image: _preview),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.x4),
          _tierCards(),
          if (!rich && _exportSize != null) ...[
            const SizedBox(height: AppSpacing.x2),
            Text(
              'Your file: ${_px(_exportSize!.width)} × ${_px(_exportSize!.height)} px'
              '${_family == TierFamily.ancient && _tier != DownloadTier.ultra ? ' · JPG' : ''}',
              style: AppTypography.caption,
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: AppSpacing.x3),
          PrimaryButton(
            label: held
                ? 'Download — use your ${_tier.label} download'
                : 'Pay $price & download',
            loading: _buying,
            icon: Icons.download,
            onPressed: _buying ? null : _buy,
          ),
          const SizedBox(height: AppSpacing.x2),
          Text(
            'Digital download.',
            style: AppTypography.caption.copyWith(color: AppColors.textMuted),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.x2),
          for (final (text, included) in perks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    included ? Icons.check_rounded : Icons.close_rounded,
                    size: 18,
                    color: included ? AppColors.accent : AppColors.textMuted,
                  ),
                  const SizedBox(width: AppSpacing.x2),
                  Expanded(
                    child: Text(
                      text,
                      style: included
                          ? AppTypography.body
                          : AppTypography.body.copyWith(
                              color: AppColors.textMuted,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.x2),
          TextButton(
            onPressed: _buying
                ? null
                : () {
                    Navigator.of(context).pop();
                    context.push('/account');
                  },
            child: Text(
              'Making several? Ultra HD download packs',
              style: AppTypography.caption.copyWith(color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// One size in the paywall: name, price, this picture's exact pixel size, what it's for.
class _TierCard extends StatelessWidget {
  const _TierCard({
    required this.label,
    required this.price,
    required this.size,
    required this.use,
    required this.held,
    required this.selected,
    required this.onTap,
    this.badge,
  });
  final String label, price, size, use;
  final int held;
  final String? badge;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final card = Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.12)
          : AppColors.surfaceRaised,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: AppTypography.label,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 2),
              // One line, shrunk to fit: a local price ("1.190,00 RSD") or a big
              // size ("14,672 × 22,000 px") is wider than a third of a phone.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  price,
                  style: AppTypography.title.copyWith(fontSize: 18),
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  size,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                use,
                style: AppTypography.caption.copyWith(fontSize: 11),
                textAlign: TextAlign.center,
              ),
              if (held > 0) ...[
                const SizedBox(height: 4),
                Text(
                  'You have $held',
                  style: AppTypography.caption.copyWith(
                    color: const Color(0xFF6EE7B7),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (badge == null) return card;
    return Stack(
      clipBehavior: Clip.none,
      // Fill the row's height like the other cards (a Stack loosens it otherwise).
      fit: StackFit.expand,
      children: [
        card,
        Positioned(
          top: -9,
          left: 0,
          right: 0,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                badge!,
                style: AppTypography.caption.copyWith(
                  color: const Color(0xFF020617),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Mockup extends StatelessWidget {
  const _Mockup({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(child: child),
      const SizedBox(height: 6),
      Text(label, style: AppTypography.caption),
    ],
  );
}

class _Img extends StatelessWidget {
  const _Img({required this.image, this.fit = BoxFit.contain});
  final ui.Image? image;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => image == null
      ? Container(color: AppColors.surfaceRaised)
      : RawImage(image: image, fit: fit, filterQuality: FilterQuality.medium);
}

/// Their picture in a dark frame with a white mat, on a warm wall.
class _WallFrame extends StatelessWidget {
  const _WallFrame({required this.image});
  final ui.Image? image;

  @override
  Widget build(BuildContext context) {
    final img = image;
    final ar = img == null ? 0.8 : img.width / img.height;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFEFE6DA), Color(0xFFD9CDBD)],
        ),
      ),
      padding: const EdgeInsets.all(14),
      child: Center(
        child: AspectRatio(
          aspectRatio: ar,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: const BoxDecoration(
              color: Color(0xFF2B2118),
              boxShadow: [
                BoxShadow(
                  color: Color(0x59000000),
                  blurRadius: 14,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(5),
              child: _Img(image: img),
            ),
          ),
        ),
      ),
    );
  }
}

/// Their picture as a phone wallpaper.
class _Phone extends StatelessWidget {
  const _Phone({required this.image});
  final ui.Image? image;

  @override
  Widget build(BuildContext context) => Center(
    child: AspectRatio(
      aspectRatio: 9 / 18,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF3A3F4B), width: 3),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _Img(image: image, fit: BoxFit.cover),
            Align(
              alignment: const Alignment(0, -0.96),
              child: Container(
                width: 28,
                height: 6,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
