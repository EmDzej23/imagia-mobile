import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/print_api.dart';
import '../../mosaic/recolor_bake.dart';
import '../../print/mockup_painter.dart';
import '../../print/print_catalog.dart';
import '../../print/print_order_draft.dart';
import '../../print/wall_image_provider.dart';
import '../../state/print_providers.dart';
import '../../state/studio_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/pressable.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/segmented_selector.dart';
import 'crop_screen.dart';
import 'real_size_loupe_screen.dart';
import 'shipping_address_screen.dart';
import '../../core/friendly_error.dart';

/// Turn the current mosaic into wall art: pick a product type + orientation,
/// frame the crop, and preview it as a realistic mockup. (Ordering/checkout is
/// wired once the Prodigi catalog is live.)
class WallArtScreen extends ConsumerStatefulWidget {
  const WallArtScreen({super.key});

  @override
  ConsumerState<WallArtScreen> createState() => _WallArtScreenState();
}

class _WallArtScreenState extends ConsumerState<WallArtScreen> {
  ui.Image? _mosaic;
  String? _error;
  PrintType _type = PrintType.framedPrint;
  PrintOrientation _orientation = PrintOrientation.portrait;
  PrintOptionChoice? _option = printOption(
    PrintType.framedPrint,
  )?.defaultChoice;

  /// Chosen Gelato poster size code (posters only), e.g. `50x70`.
  String? _posterSize;
  ui.Rect? _cropSrc; // in mosaic pixels

  Color get _frameColor => _type == PrintType.framedPrint
      ? (_option?.swatch ?? const Color(0xFF1C1C1E))
      : const Color(0xFF1C1C1E);

  // ── Poster vs Prodigi: the crop aspect, physical size, and label all come
  //    from the poster-size catalogue when poster is selected, else the spec. ──
  bool get _isPoster => _type == PrintType.poster;
  PosterSizeDef? get _posterDef => posterSizeByCode(_posterSize);

  double get _aspect => _isPoster && _posterDef != null
      ? posterCropAspect(_posterDef!, _orientation)
      : printSpec(_type, _orientation).aspect;

  double get _longEdgeCm => _isPoster && _posterDef != null
      ? _posterDef!.longEdgeCm
      : printSpec(_type, _orientation).longEdgeCm;

  String get _sizeLabel => _isPoster && _posterDef != null
      ? posterSizeLabelCm(_posterDef!, _orientation)
      : printSpec(_type, _orientation).sizeLabel;

  /// Keep [_posterSize] valid for the current orientation (posters only), picking
  /// the first compatible size when the current one doesn't fit (e.g. 70×70 is
  /// square-only, so switching to portrait moves to a portrait size).
  void _ensurePosterSize() {
    final valid = posterSizesFor(_orientation);
    if (valid.isEmpty) return;
    if (_posterSize == null || !valid.any((s) => s.size == _posterSize)) {
      _posterSize = valid.first.size;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _rasterize());
  }

  @override
  void dispose() {
    _mosaic?.dispose();
    super.dispose();
  }

  Future<void> _rasterize() async {
    final s = ref.read(studioControllerProvider);
    final plan = s.plan;
    if (plan == null) {
      setState(() => _error = 'Generate a mosaic preview first.');
      return;
    }
    try {
      const longer = 1800.0;
      final scale = longer / math.max(plan.baseWidth, plan.baseHeight);
      final w = (plan.baseWidth * scale).round();
      final h = (plan.baseHeight * scale).round();
      // The web's pipeline: tiles, in-cell tile recolour, tint, grade.
      final tiles = s.tileImages;
      final img = await bakeMosaicWindow(
        plan: plan,
        tileCrops: plan.tileCrops,
        imageFor: (p, _) => tiles[p.tileId],
        win: Rect.fromLTWH(0, 0, plan.baseWidth, plan.baseHeight),
        outW: w,
        outH: h,
        tileRecolor: s.settings.tileRecolor,
        outputSaturation: s.settings.outputSaturation,
        tintStrength: s.settings.tintStrength,
        overlay: s.base?.overlay,
      );
      if (img == null) throw StateError('Could not render the mosaic.');
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() {
        _mosaic = img;
        _orientation = orientationForAspect(w / h);
        _cropSrc = _centerCrop(img, printSpec(_type, _orientation).aspect);
      });
    } catch (e) {
      if (mounted)
        setState(
          () => _error = friendlyError(
            e,
            fallback: "Couldn't prepare the print preview.",
          ),
        );
    }
  }

  ui.Rect _centerCrop(ui.Image img, double aspect) {
    final iw = img.width.toDouble(), ih = img.height.toDouble();
    if (iw / ih > aspect) {
      final w = ih * aspect;
      return ui.Rect.fromLTWH((iw - w) / 2, 0, w, ih);
    }
    final h = iw / aspect;
    return ui.Rect.fromLTWH(0, (ih - h) / 2, iw, h);
  }

  void _setOrientation(PrintOrientation o) {
    setState(() {
      _orientation = o;
      if (_isPoster) _ensurePosterSize();
      if (_mosaic != null) {
        _cropSrc = _centerCrop(_mosaic!, _aspect);
      }
    });
  }

  void _setType(PrintType t) {
    setState(() {
      _type = t;
      _option = printOption(t)?.defaultChoice; // reset to the type's default
      if (t == PrintType.poster) {
        _ensurePosterSize();
      } else {
        _posterSize = null;
      }
      // Different products have different aspects — re-fit the crop.
      if (_mosaic != null) {
        _cropSrc = _centerCrop(_mosaic!, _aspect);
      }
    });
  }

  void _setPosterSize(String size) {
    setState(() {
      _posterSize = size;
      if (_mosaic != null) {
        _cropSrc = _centerCrop(_mosaic!, _aspect);
      }
    });
  }

  void _viewActualSize() {
    final img = _mosaic;
    final crop = _cropSrc;
    if (img == null || crop == null) return;
    final studio = ref.read(studioControllerProvider);
    final plan = studio.plan;
    if (plan == null) return;
    // Normalise the crop (in raster px) to 0..1 so the loupe can map it onto
    // the base-coordinate plan it renders directly.
    final cropN = Rect.fromLTWH(
      crop.left / img.width,
      crop.top / img.height,
      crop.width / img.width,
      crop.height / img.height,
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RealSizeLoupeScreen(
          plan: plan,
          tileImages: studio.tileImages,
          overlay: studio.base?.overlay,
          tintStrength: studio.settings.tintStrength,
          cropNormalized: cropN,
          printLongEdgeCm: _longEdgeCm,
          // Sharp tile photos at real print size (the thumbnails blur there).
          fetchTile: (id) async {
            final controller = ref.read(studioControllerProvider.notifier);
            for (final t in ref.read(studioControllerProvider).tiles) {
              if (t.id == id) return controller.tilePhotoBytes(t.blobUrl);
            }
            return null;
          },
        ),
      ),
    );
  }

  Future<void> _adjustCrop() async {
    final img = _mosaic;
    if (img == null) return;
    final iw = img.width.toDouble(), ih = img.height.toDouble();
    final initial = _cropSrc == null
        ? null
        : Rect.fromLTWH(
            _cropSrc!.left / iw,
            _cropSrc!.top / ih,
            _cropSrc!.width / iw,
            _cropSrc!.height / ih,
          );
    final result = await Navigator.of(context).push<Rect>(
      MaterialPageRoute(
        builder: (_) =>
            CropScreen(image: img, aspect: _aspect, initialCrop: initial),
      ),
    );
    if (result != null && mounted) {
      setState(
        () => _cropSrc = ui.Rect.fromLTWH(
          result.left * iw,
          result.top * ih,
          result.width * iw,
          result.height * ih,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Wall art')),
      body: SafeArea(
        child: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.x6),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: AppTypography.body.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              )
            : _mosaic == null
            ? Center(
                child: CircularProgressIndicator(color: AppColors.accent),
              )
            : _content(),
      ),
    );
  }

  Widget _content() {
    final mosaic = _mosaic!;
    final crop = _cropSrc!;
    // Live prices come from the web API (which now reads them from Creem). Fall
    // back to the static catalog price only while they load / if offline.
    final liveProducts = ref.watch(printProductsProvider).asData?.value;
    final byKey = {
      for (final p in liveProducts ?? const <PrintProductDto>[]) p.key: p,
    };
    // Poster prices come from the Gelato catalogue (live Creem prices per size).
    final liveGelato = ref.watch(gelatoProductsProvider).asData?.value;
    final gByKey = {
      for (final p in liveGelato ?? const <PrintProductDto>[]) p.key: p,
    };
    double priceEurFor(PrintType t, PrintOrientation o) {
      final live = byKey[printProductKey(t, o)];
      if (live != null && live.priceCents > 0) return live.priceCents / 100;
      return printPriceEur(t, o);
    }

    // Exact poster price for a size+orientation, or null while it loads.
    double? posterPrice(String size, PrintOrientation o) {
      final p = gByKey[posterProductKey(size, o)];
      return (p != null && p.priceCents > 0) ? p.priceCents / 100 : null;
    }

    // Cheapest poster price for an orientation — the "from" price on the card.
    double? posterFromPrice(PrintOrientation o) {
      final prices = <double>[
        for (final s in posterSizesFor(o)) ?posterPrice(s.size, o),
      ]..sort();
      return prices.isEmpty ? null : prices.first;
    }

    // Price for the current selection (poster uses the chosen size).
    final double? currentPrice = _isPoster
        ? (_posterSize == null ? null : posterPrice(_posterSize!, _orientation))
        : priceEurFor(_type, _orientation);

    return Column(
      children: [
        // Mockup preview.
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.x4),
            child: CustomPaint(
              size: Size.infinite,
              painter: MockupPainter(
                mosaic: mosaic,
                cropSrc: crop,
                type: _type,
                aspect: _aspect,
                frameColor: _frameColor,
                canvasWrap: _type == PrintType.canvas ? _option?.value : null,
                wall: ref.watch(wallImageProvider).asData?.value,
              ),
            ),
          ),
        ),
        // Controls.
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppRadius.card + 6),
            ),
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: SafeArea(
            top: false,
            // At most ~62% of the screen; scrolls on small phones (poster size row +
            // frame row) so the mockup always keeps room above.
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.62),
              child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.x4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 84,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: kAvailablePrintTypes.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: AppSpacing.x2),
                      itemBuilder: (_, i) {
                        final t = kAvailablePrintTypes[i];
                        final poster = t == PrintType.poster;
                        return _TypeCard(
                          type: t,
                          priceEur: poster
                              ? posterFromPrice(_orientation)
                              : priceEurFor(t, _orientation),
                          pricePrefix: poster ? 'from ' : '',
                          selected: t == _type,
                          onTap: () => _setType(t),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: AppSpacing.x3),
                  SegmentedSelector<PrintOrientation>(
                    selected: _orientation,
                    onSelected: _setOrientation,
                    options: [
                      for (final o in PrintOrientation.values)
                        SegmentOption(o, o.label),
                    ],
                  ),
                  // Poster (Gelato) size picker — posters have a size dimension
                  // the Prodigi types don't; each size drives aspect + price.
                  if (_isPoster) ...[
                    const SizedBox(height: AppSpacing.x4),
                    const SectionLabel('Size'),
                    const SizedBox(height: AppSpacing.x2),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final s in posterSizesFor(_orientation))
                            Padding(
                              padding: const EdgeInsets.only(
                                right: AppSpacing.x2,
                              ),
                              child: _SizeChip(
                                label: posterSizeLabelCm(s, _orientation),
                                priceEur: posterPrice(s.size, _orientation),
                                selected: s.size == _posterSize,
                                onTap: () => _setPosterSize(s.size),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  // Product option (frame colour / canvas wrap / metal finish).
                  if (printOption(_type) case final opt?) ...[
                    const SizedBox(height: AppSpacing.x4),
                    Row(
                      children: [
                        SectionLabel(opt.label),
                        const SizedBox(width: 6),
                        Text(
                          _option?.label ?? '',
                          style: AppTypography.caption.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.x2),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final c in opt.choices)
                            Padding(
                              padding: const EdgeInsets.only(
                                right: AppSpacing.x2,
                              ),
                              child: _OptionChip(
                                choice: c,
                                selected: c.value == _option?.value,
                                onTap: () => setState(() => _option = c),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.x4),
                  // What you are ordering, then the two "check it" tools.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_type.label} · $_sizeLabel',
                              style: AppTypography.label.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(_type.blurb, style: AppTypography.caption),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.x3),
                  Row(
                    children: [
                      _ToolPill(icon: Icons.zoom_in_rounded, label: 'Actual size', onTap: _viewActualSize),
                      const SizedBox(width: AppSpacing.x2),
                      _ToolPill(icon: Icons.crop_rounded, label: 'Framing', onTap: _adjustCrop),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.x4),
                  PrimaryButton(
                    label: currentPrice == null
                        ? 'Order'
                        : 'Order · €${currentPrice.toStringAsFixed(0)}',
                    icon: Icons.shopping_bag_outlined,
                    onPressed: () {
                      final draft = PrintOrderDraft(
                        type: _type,
                        orientation: _orientation,
                        mosaic: mosaic,
                        cropSrc: crop,
                        priceEur: currentPrice ?? 0,
                        option: _option,
                        posterSize: _posterSize,
                      );
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ShippingAddressScreen(draft: draft),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A product-option choice: a colour swatch (frame colours) or a labelled chip
/// (canvas wrap, metal finish).
class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.choice,
    required this.selected,
    required this.onTap,
  });
  final PrintOptionChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (choice.swatch != null) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        // A bigger target than the 30 px dot.
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: choice.swatch,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? AppColors.accent : AppColors.border,
                width: selected ? 2.5 : 1,
              ),
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x3,
          vertical: AppSpacing.x2,
        ),
        decoration: BoxDecoration(
          color: selected ? AppColors.surfaceRaised : AppColors.background,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Text(choice.label, style: AppTypography.caption.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w500)),
      ),
    );
  }
}

class _TypeCard extends StatelessWidget {
  const _TypeCard({
    required this.type,
    required this.priceEur,
    required this.selected,
    required this.onTap,
    this.pricePrefix = '',
  });
  final PrintType type;

  /// Null while a live price is still loading.
  final double? priceEur;
  final String pricePrefix;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onPressed: onTap,
      child: Container(
        width: 124,
        padding: const EdgeInsets.all(AppSpacing.x3),
        decoration: BoxDecoration(
          color: selected ? AppColors.surfaceRaised : AppColors.background,
          borderRadius: BorderRadius.circular(AppRadius.field),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              type.label,
              style: AppTypography.label.copyWith(fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              priceEur == null
                  ? '—'
                  : '$pricePrefix€${priceEur!.toStringAsFixed(0)}',
              style: AppTypography.number(
                AppTypography.caption,
              ).copyWith(color: selected ? AppColors.textPrimary : AppColors.textSecondary, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// A poster-size chip: the physical size label + its live price.
class _SizeChip extends StatelessWidget {
  const _SizeChip({
    required this.label,
    required this.priceEur,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final double? priceEur;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.x3,
          vertical: AppSpacing.x2,
        ),
        decoration: BoxDecoration(
          color: selected ? AppColors.surfaceRaised : AppColors.background,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: AppTypography.caption.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w500)),
            if (priceEur != null)
              Text(
                '€${priceEur!.toStringAsFixed(0)}',
                style: AppTypography.number(
                  AppTypography.caption,
                ).copyWith(color: AppColors.textSecondary),
              ),
          ],
        ),
      ),
    );
  }
}

/// Small tonal tool button ("Actual size", "Framing").
class _ToolPill extends StatelessWidget {
  const _ToolPill({required this.icon, required this.label, required this.onTap});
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
