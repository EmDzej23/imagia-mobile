import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';

/// Bakes the part [win] of the mosaic (base-image px) into an [outW]×[outH] image —
/// tiles, recolour and grade exactly as the studio draws them.
typedef MosaicWindowBaker = Future<ui.Image?> Function(Rect win, int outW, int outH);

enum _Mode { whole, print, pixels }

/// The paywall's "look before you buy" view of a photo mosaic (same as the web popup's
/// inspector): the whole picture on a wall, a real-size patch of a print (size picked
/// with a slider from [printCm] up to [maxCm] / the file's 200 dpi size), and every
/// pixel of the paid file ("Full detail") — draggable, with sharper copies of the photos baked in
/// as they arrive ([sharperTiles] ticks).
class MosaicInspector extends StatefulWidget {
  const MosaicInspector({
    super.key,
    required this.planSize,
    required this.fileSize,
    required this.whole,
    required this.bake,
    required this.sharperTiles,
    required this.cmPerLogicalPx,
    this.printCm = 80,
    this.maxCm,
    this.words = false,
  });

  /// Word art: the captions speak of words, not photos (same as the web's wholeInfoWords).
  final bool words;

  /// The plan's base size (the coordinate space [bake] takes).
  final Size planSize;

  /// The paid file's exact size; "100%" = one pixel of it per logical pixel.
  final Size? fileSize;

  /// The whole mosaic, small (the wall view and the overview map).
  final ui.Image? whole;
  final MosaicWindowBaker bake;
  final Listenable sharperTiles;
  final double cmPerLogicalPx;
  /// Where the print view starts (long side, cm).
  final double printCm;

  /// Cap for the print-size slider (the paywall's promise, e.g. HD "up to 80 cm");
  /// never above the 200 dpi size. Null = the 200 dpi size (same as the web).
  final double? maxCm;

  @override
  State<MosaicInspector> createState() => _MosaicInspectorState();
}

class _MosaicInspectorState extends State<MosaicInspector> {
  _Mode _mode = _Mode.whole;
  /// The print size the real-size view shows (the slider). A new tier is a new
  /// inspector (keyed by tier), so it starts again at [MosaicInspector.printCm].
  late double _cm = widget.printCm;
  late Offset _centre = Offset(widget.planSize.width / 2, widget.planSize.height * 0.42);
  Size _view = Size.zero; // logical
  /// Device px per logical px (set every build) — "100%" is one file pixel per DEVICE
  /// pixel, so nothing is enlarged.
  double _dpr = 1;
  ui.Image? _buf;
  Rect? _bufWin; // base px
  _Mode? _bufMode;
  bool _baking = false, _again = false, _dragged = false;
  Timer? _settle;

  /// How much more than the view the baked buffer covers (per axis).
  static const double _buffer = 1.8;
  static const int _maxBufferPx = 8 * 1000 * 1000;

  @override
  void initState() {
    super.initState();
    widget.sharperTiles.addListener(_onSharper);
  }

  @override
  void dispose() {
    widget.sharperTiles.removeListener(_onSharper);
    _settle?.cancel();
    _buf?.dispose();
    super.dispose();
  }

  double get _fileLong {
    final f = widget.fileSize;
    return f == null ? 20000 : math.max(f.width, f.height);
  }

  double get _planLong => math.max(widget.planSize.width, widget.planSize.height);

  /// Base px per logical px in the zoomed modes. "100%" = one pixel of the paid file
  /// per real screen pixel: a logical pixel is [_dpr]² screen pixels (3×3 on most
  /// phones), and one file pixel per LOGICAL pixel stretched every file pixel 3× — even
  /// a sharp Ultra file looked soft.
  double get _bpl => _mode == _Mode.pixels
      // "100%": one file pixel per logical px, as photo viewers mean it — a bigger file
      // zooms deeper (Ultra far past HD). The enlargement is capped at 2×: on a 3× phone
      // a logical px holds 1.5 file px (_dpr / 2), so a file pixel is 2 device px, never
      // 3. And never shallower than the print view: at least [_pixelsPastPrint]× deeper
      // (a smaller bpl is a deeper zoom; matters for Social / HD on dense screens).
      ? math.min(_planLong / _fileLong * (_dpr / math.min(_dpr, 2.0)), _printBpl / _pixelsPastPrint)
      : _printBpl;

  double get _printBpl => _planLong / _cm * widget.cmPerLogicalPx;

  /// The slider's top: the biggest print the file stays sharp at (200 dpi), rounded
  /// down to 10 cm, capped by [MosaicInspector.maxCm]; never below the start.
  double get _maxCm {
    final at200 = ((_fileLong / 200) * 2.54 / 10).floor() * 10.0;
    return math.max(widget.printCm, math.min(widget.maxCm ?? double.infinity, at200));
  }

  void _setCm(double v) {
    final cm = (v / 10).round() * 10.0;
    final c = cm.clamp(widget.printCm, _maxCm).toDouble();
    if (c == _cm) return;
    setState(() {
      _cm = c;
      _clampCentre();
    });
    // The old buffer is shown scaled meanwhile; a sharp one follows once the slider rests.
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 120), _bakeBuffer);
  }

  /// "100%" is never shallower than the print view: at least this much deeper (same as the web).
  static const double _pixelsPastPrint = 1.1;

  Rect get _viewWin => Rect.fromCenter(center: _centre, width: _view.width * _bpl, height: _view.height * _bpl);

  void _clampCentre() {
    final w = widget.planSize.width, h = widget.planSize.height;
    final hw = _view.width * _bpl / 2, hh = _view.height * _bpl / 2;
    _centre = Offset(
      hw * 2 >= w ? w / 2 : _centre.dx.clamp(hw, w - hw),
      hh * 2 >= h ? h / 2 : _centre.dy.clamp(hh, h - hh),
    );
  }

  void _onSharper() {
    if (_mode == _Mode.whole) return;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 150), _bakeBuffer);
  }

  Future<void> _bakeBuffer() async {
    if (_mode == _Mode.whole || _view.isEmpty || !mounted) return;
    if (_baking) {
      _again = true;
      return;
    }
    _baking = true;
    final mode = _mode;
    try {
      final w = widget.planSize.width, h = widget.planSize.height;
      final bw = math.min(w, _view.width * _bpl * _buffer), bh = math.min(h, _view.height * _bpl * _buffer);
      final cx = _centre.dx.clamp(bw / 2, w - bw / 2), cy = _centre.dy.clamp(bh / 2, h - bh / 2);
      final win = Rect.fromCenter(center: Offset(cx, cy), width: bw, height: bh);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      var ow = bw / _bpl * dpr, oh = bh / _bpl * dpr;
      // Never sharper than the FILE: at most one baked pixel per pixel of the paid file
      // (then enlarged on screen). Otherwise "100%" on a 3× screen shows three times the
      // detail a Social / HD file has, and the download looks blurrier than the preview.
      final filePx = bw * _fileLong / _planLong;
      if (ow > filePx) {
        final s = filePx / ow;
        ow *= s;
        oh *= s;
      }
      if (ow * oh > _maxBufferPx) {
        final s = math.sqrt(_maxBufferPx / (ow * oh));
        ow *= s;
        oh *= s;
      }
      final img = await widget.bake(win, math.max(1, ow.round()), math.max(1, oh.round()));
      if (!mounted || img == null) return;
      if (mode != _mode) {
        img.dispose();
        return;
      }
      final old = _buf;
      setState(() {
        _buf = img;
        _bufWin = win;
        _bufMode = mode;
      });
      old?.dispose();
    } catch (_) {
      /* keep what is shown */
    } finally {
      _baking = false;
      if (_again && mounted) {
        _again = false;
        unawaited(_bakeBuffer());
      }
    }
  }

  void _setMode(_Mode m) {
    if (m == _mode) return;
    setState(() => _mode = m);
    if (m != _Mode.whole) {
      _clampCentre();
      unawaited(_bakeBuffer());
    }
  }

  void _pan(Offset delta) {
    setState(() {
      _centre -= delta * _bpl;
      _clampCentre();
      _dragged = true;
    });
    final b = _bufWin;
    // Dragged past what the buffer covers: bake around the new centre now.
    if (b == null || !b.inflate(1).contains(_viewWin.topLeft) || !b.inflate(1).contains(_viewWin.bottomRight)) {
      unawaited(_bakeBuffer());
    }
  }

  void _panEnd() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 150), _bakeBuffer);
  }

  static String _fmt(double v) => v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (dpr != _dpr) {
      _dpr = dpr;
      if (_mode == _Mode.pixels) {
        _clampCentre();
        scheduleMicrotask(_bakeBuffer);
      }
    }
    final f = widget.fileSize;
    final dims = f == null ? 'full-resolution' : '${_fmt(f.width)} × ${_fmt(f.height)} px';
    final dpi = (_fileLong / (_cm / 2.54)).round();
    // Below ~150 dpi a print this big looks soft — the view shows it honestly, and says
    // which sizes print sharp (Social is 3,000 px: ~95 dpi at 80 cm).
    final lowForPrint = dpi < 150;
    final info = switch (_mode) {
      _Mode.whole => widget.words
          ? 'Your file: $dims. Every word stays sharp — zoom in anywhere.'
          : 'Your file: $dims. Every tile is one of your photos.',
      _Mode.print => lowForPrint
          ? 'Real size on a ${_cm.round()} cm print (roughly; it depends on your screen) — only $dpi dpi at this size.'
          : 'Real size on a ${_cm.round()} cm print (roughly; it depends on your screen) — $dpi dpi, so it stays sharp even up close.',
      _Mode.pixels => 'Full detail: every pixel of your $dims file — the bigger the file, the more you can see.',
    };
    final height = math.min(440.0, math.max(240.0, MediaQuery.sizeOf(context).height * 0.42));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Segments(
          labels: ['Whole picture', '${_cm.round()} cm print', 'Full detail'],
          selected: _mode.index,
          onSelect: (i) => _setMode(_Mode.values[i]),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: height,
          child: LayoutBuilder(
            builder: (ctx, c) {
              final size = Size(c.maxWidth, c.maxHeight);
              if (size != _view) {
                _view = size;
                if (_mode != _Mode.whole) {
                  _clampCentre();
                  scheduleMicrotask(_bakeBuffer);
                }
              }
              return ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: _mode == _Mode.whole ? _wholeView() : _zoomView(),
              );
            },
          ),
        ),
        if (_mode == _Mode.print && _maxCm > widget.printCm) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Text('Print size', style: AppTypography.caption.copyWith(color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: AppColors.accent,
                    inactiveTrackColor: AppColors.surfaceRaised,
                    thumbColor: AppColors.accent,
                    overlayColor: AppColors.accent.withValues(alpha: 0.15),
                    trackHeight: 3,
                  ),
                  child: Slider(
                    min: widget.printCm,
                    max: _maxCm,
                    divisions: math.max(1, ((_maxCm - widget.printCm) / 10).round()),
                    value: _cm.clamp(widget.printCm, _maxCm).toDouble(),
                    onChanged: _setCm,
                  ),
                ),
              ),
              SizedBox(
                width: 56,
                child: Text('${_cm.round()} cm',
                    textAlign: TextAlign.right,
                    style: AppTypography.caption.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        Text(info, style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
        if (_mode == _Mode.print && lowForPrint) ...[
          const SizedBox(height: 4),
          Text(
            'This size is made for phones and social media. For a sharp ${_cm.round()} cm print, choose HD or Ultra HD.',
            style: AppTypography.caption.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }

  Widget _wholeView() {
    final img = widget.whole;
    final ar = img == null ? widget.planSize.width / widget.planSize.height : img.width / img.height;
    return Container(
      // Pro tool: the whole picture on the dark canvas, not the old beige wall.
      decoration: BoxDecoration(color: AppColors.canvas),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 44),
            child: Center(
              child: AspectRatio(
                aspectRatio: ar,
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(
                    color: Color(0xFF2B2118),
                    boxShadow: [BoxShadow(color: Color(0x59000000), blurRadius: 14, offset: Offset(0, 8))],
                  ),
                  child: LayoutBuilder(
                    builder: (ctx, c) => GestureDetector(
                      // Tap the picture → real print size, centred where tapped.
                      onTapUp: (d) {
                        _centre = Offset(
                          d.localPosition.dx / c.maxWidth * widget.planSize.width,
                          d.localPosition.dy / c.maxHeight * widget.planSize.height,
                        );
                        _setMode(_Mode.print);
                      },
                      child: img == null
                          ? Container(color: AppColors.surfaceRaised)
                          : RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const Positioned(
            left: 8,
            right: 8,
            bottom: 10,
            child: Center(
              child: _Pill(icon: Icons.zoom_in, text: 'Tap the picture to see it at real print size'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _zoomView() {
    final buf = _bufMode == _mode ? _buf : null;
    final b = _bufWin;
    final v = _viewWin;
    final bpl = _bpl;
    final pannable = v.width < widget.planSize.width - 1 || v.height < widget.planSize.height - 1;
    return RawGestureDetector(
      // Claims the drag at once, so the sheet's scroll and swipe-down don't take it.
      gestures: {
        ImmediateMultiDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<ImmediateMultiDragGestureRecognizer>(
          () => ImmediateMultiDragGestureRecognizer(),
          (r) => r.onStart = (_) => _PanDrag(onUpdate: _pan, onEnd: _panEnd),
        ),
      },
      child: Container(
        color: AppColors.canvas,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (buf != null && b != null)
              Positioned(
                left: (b.left - v.left) / bpl,
                top: (b.top - v.top) / bpl,
                width: b.width / bpl,
                height: b.height / bpl,
                child: RawImage(image: buf, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
              )
            else
              Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent),
                ),
              ),
            if (pannable && !_dragged)
              const Center(
                child: IgnorePointer(
                  child: _Pill(icon: Icons.pan_tool_outlined, text: 'Drag to look around'),
                ),
              ),
            if (pannable && widget.whole != null)
              Positioned(
                left: 8,
                bottom: 8,
                child: IgnorePointer(
                  child: _MiniMap(
                    image: widget.whole!,
                    view: Rect.fromLTRB(
                      v.left / widget.planSize.width,
                      v.top / widget.planSize.height,
                      v.right / widget.planSize.width,
                      v.bottom / widget.planSize.height,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PanDrag extends Drag {
  _PanDrag({required this.onUpdate, required this.onEnd});
  final void Function(Offset delta) onUpdate;
  final VoidCallback onEnd;

  @override
  void update(DragUpdateDetails details) => onUpdate(details.delta);

  @override
  void end(DragEndDetails details) => onEnd();

  @override
  void cancel() => onEnd();
}

class _Segments extends StatelessWidget {
  const _Segments({required this.labels, required this.selected, required this.onSelect});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      // A faint tint of the text colour: white on dark, black on light.
      color: (AppColors.isLight ? Colors.black : Colors.white).withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: (AppColors.isLight ? Colors.black : Colors.white).withValues(alpha: 0.08),
      ),
    ),
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: GestureDetector(
              onTap: () => onSelect(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: i == selected ? AppColors.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  labels[i],
                  textAlign: TextAlign.center,
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: i == selected ? AppColors.textPrimary : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: const Color(0xA6000000), borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            style: AppTypography.caption.copyWith(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// The whole picture, small, with the part on screen outlined.
class _MiniMap extends StatelessWidget {
  const _MiniMap({required this.image, required this.view});
  final ui.Image image;
  final Rect view; // normalised

  @override
  Widget build(BuildContext context) {
    final ar = image.width / image.height;
    final w = ar >= 1 ? 72.0 : 72.0 * ar, h = ar >= 1 ? 72.0 / ar : 72.0;
    return Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: RawImage(image: image, fit: BoxFit.fill),
          ),
          Positioned(
            left: view.left * w,
            top: view.top * h,
            width: math.max(4, view.width * w),
            height: math.max(4, view.height * h),
            child: Container(
              decoration: BoxDecoration(border: Border.all(color: AppColors.accent, width: 2)),
            ),
          ),
        ],
      ),
    );
  }
}
