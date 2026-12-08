import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

/// Renders one region of the picture at [outW]x[outH] device pixels.
/// [crop] is in the preview image's own pixel space.
typedef LoupeCropRenderer =
    Future<ui.Image> Function(ui.Rect crop, int outW, int outH);

/// Displays a rendered [ui.Image] with pinch-to-zoom and drag-to-pan.
///
/// The tile-less counterpart of the photo-mosaic preview: same gestures, so every mode
/// in the studio behaves the same way. There is no tap-to-open magnifier — the picture
/// itself zooms.
///
/// Zoom stays SHARP rather than magnifying the preview bitmap. The preview raster is
/// ~1400 px on its long side, so at any real zoom it would be upscaled several times
/// over; instead the visible region is re-rendered from the resolution-independent
/// geometry through [cropRenderer]. The bitmap is still drawn while a gesture is in
/// flight, because re-rendering every frame would stutter — so a pinch reads as
/// slightly soft and then snaps sharp when the fingers lift.
class LoupePreviewImage extends StatefulWidget {
  const LoupePreviewImage({
    super.key,
    required this.image,
    this.cropRenderer,
    this.sharpenWhileMoving = false,
  });

  final ui.Image image;

  /// Optional so the widget still works for a caller that only has a bitmap; without
  /// it the zoom simply magnifies [image].
  final LoupeCropRenderer? cropRenderer;

  /// Re-render the sharp view during a pinch/pan too (one render at a time), not only
  /// once the fingers lift. For renderers fast enough to keep up (word art's stencil
  /// atlas); otherwise the zoom shows the magnified preview until the gesture ends.
  final bool sharpenWhileMoving;

  @override
  State<LoupePreviewImage> createState() => _LoupePreviewImageState();
}

class _LoupePreviewImageState extends State<LoupePreviewImage> {
  /// 1 = the whole picture, fitted. Above that the visible window shrinks.
  double _zoom = 1;
  double _zoomAtGestureStart = 1;

  /// The picture point (image px) under the fingers when the gesture began. The pinch
  /// keeps that point under the fingers, so the spot you pinch is the spot that grows
  /// — it used to zoom toward the window's centre and drift away from the fingers.
  Offset _anchor = Offset.zero;

  /// Where the last double tap landed (box px): double-tap zooms in THERE.
  Offset? _doubleTapAt;

  /// Centre of the visible window in IMAGE pixels; null = centred.
  Offset? _focus;

  /// Sharp re-render of [_sharpWindow], or null when none is ready.
  ui.Image? _sharp;

  /// The part of the picture (image px) [_sharp] was rendered for. Kept because the
  /// pane keeps resizing while the settings are dragged, and the window moves with
  /// it: drawn into the WHOLE box, a sharp crop made for the previous size came out
  /// stretched and squashed until the next render landed — the "preview shrinks and
  /// behaves weird" bug in word art and stone art. Drawn where this window sits in
  /// the current one, it stays exactly right at any size.
  ui.Rect? _sharpWindow;
  int _token = 0;

  /// Last laid-out size, captured in [build] from the LayoutBuilder.
  ///
  /// NOT `context.size`: that throws if read during build, and the render request is
  /// triggered from `didUpdateWidget`, which IS build. Taking the box from the
  /// LayoutBuilder removes the timing dependency entirely.
  Size? _box;

  /// Coalesces render requests while the box is still moving — the preview pane
  /// resizes continuously as the studio's settings are scrolled, and re-rendering the
  /// geometry on every frame of that would be ruinous.
  Timer? _resize;

  static const double _maxZoom = 40;

  double get _imgW => widget.image.width.toDouble();
  double get _imgH => widget.image.height.toDouble();

  @override
  void didUpdateWidget(LoupePreviewImage old) {
    super.didUpdateWidget(old);
    // A new render (settings changed) invalidates the sharp crop — it belongs to the
    // previous picture and would otherwise linger on screen as a stale overlay.
    if (!identical(old.image, widget.image)) {
      _token++;
      _sharp?.dispose();
      _sharp = null;
      _scheduleSharp();
    }
  }

  @override
  void dispose() {
    _resize?.cancel();
    _sharp?.dispose();
    super.dispose();
  }

  /// Request a sharp render once things have stopped moving.
  ///
  /// Safe to call from build: the work always starts on a later turn of the event
  /// loop, so it can never read layout that this frame has not produced yet.
  void _scheduleSharp() {
    _resize?.cancel();
    _resize = Timer(const Duration(milliseconds: 120), () {
      if (mounted) _requestSharp();
    });
  }

  /// Window centre, clamped so it can never leave the picture. When the window is
  /// wider than the image on an axis, centre on that axis instead of clamping —
  /// otherwise the drag fights the user at the edges.
  Offset _clamp(Offset f, double winW, double winH) => Offset(
    winW >= _imgW ? _imgW / 2 : f.dx.clamp(winW / 2, _imgW - winW / 2),
    winH >= _imgH ? _imgH / 2 : f.dy.clamp(winH / 2, _imgH - winH / 2),
  );

  /// Contain-fit scale for a box: screen px per image px at zoom 1.
  double _fitScale(Size box) => math.min(box.width / _imgW, box.height / _imgH);

  ui.Rect _window(Size box) {
    final s = _fitScale(box) * _zoom;
    final w = box.width / s, h = box.height / s;
    final f = _clamp(_focus ?? Offset(_imgW / 2, _imgH / 2), w, h);
    return ui.Rect.fromCenter(center: f, width: w, height: h);
  }

  /// The visible part of the picture (image px), for tests.
  @visibleForTesting
  ui.Rect? get debugWindow => _box == null ? null : _window(_box!);

  /// A sharp render is running (live sharpening starts the next only after it).
  bool _inFlight = false;

  Future<void> _requestSharp() async {
    final render = widget.cropRenderer;
    final box = _box;
    if (render == null || box == null || box.isEmpty || !mounted) return;
    final token = ++_token;
    _inFlight = true;
    final crop = _window(box);
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1;
    // Ask for the window at its true device resolution — that, not the zoom factor,
    // is how many pixels actually reach the screen.
    final outW = (box.width * dpr).round().clamp(64, 2048);
    final outH = (box.height * dpr).round().clamp(64, 2048);
    try {
      final img = await render(crop, outW, outH);
      if (!mounted || token != _token) {
        img.dispose();
        return;
      }
      setState(() {
        _sharp?.dispose();
        _sharp = img;
        _sharpWindow = crop;
      });
    } catch (_) {
      // Fall back to magnifying the bitmap — a soft view beats a blank one.
    } finally {
      if (token == _token) _inFlight = false;
    }
  }

  void _dropSharp() {
    if (_sharp == null) return;
    _token++;
    _sharp?.dispose();
    _sharp = null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = constraints.biggest;
        if (_box != box) {
          _box = box;
          // Debounced, not immediate: the studio's preview pane resizes on every frame
          // while the settings are scrolled, and this fires for each of those.
          _scheduleSharp();
        }
        final win = _window(box);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
          // Double tap: zoom in 3× on the tapped spot; again to see the whole picture.
          onDoubleTap: () {
            setState(() {
              if (_zoom < 1.5) {
                final at = _doubleTapAt ?? box.center(Offset.zero);
                final w0 = _window(box);
                final s0 = _fitScale(box) * _zoom;
                final p = w0.topLeft + at / s0;
                _zoom = 3;
                final s = _fitScale(box) * _zoom;
                _focus = _clamp(
                  p - at / s + Offset(box.width / s, box.height / s) / 2,
                  box.width / s,
                  box.height / s,
                );
              } else {
                _zoom = 1;
                _focus = null;
              }
              _dropSharp();
            });
            _scheduleSharp();
          },
          onScaleStart: (d) {
            _zoomAtGestureStart = _zoom;
            final s0 = _fitScale(box) * _zoom;
            _anchor = _window(box).topLeft + d.localFocalPoint / s0;
            _resize?.cancel();
          },
          onScaleUpdate: (d) {
            setState(() {
              _zoom = (_zoomAtGestureStart * d.scale).clamp(1.0, _maxZoom);
              final s = _fitScale(box) * _zoom;
              final w = box.width / s, h = box.height / s;
              // Keep the anchor under the fingers (this also pans as they move).
              _focus = _clamp(
                _anchor - d.localFocalPoint / s + Offset(w, h) / 2,
                w,
                h,
              );
              // The sharp crop is KEPT: the painter draws it where its part of the
              // picture now sits, so the view stays crisp while moving instead of
              // dropping to the soft preview bitmap on the first frame.
            });
            if (widget.sharpenWhileMoving && !_inFlight) _requestSharp();
          },
          // Re-render once the gesture settles, not per frame: each render repaints the
          // whole geometry and would make the pinch stutter.
          onScaleEnd: (_) => _scheduleSharp(),
          child: ClipRect(
            child: CustomPaint(
              size: Size.infinite,
              painter: _ImageWindowPainter(
                image: widget.image,
                sharp: _sharp,
                sharpWindow: _sharpWindow,
                window: win,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ImageWindowPainter extends CustomPainter {
  _ImageWindowPainter({
    required this.image,
    required this.sharp,
    required this.sharpWindow,
    required this.window,
  });

  final ui.Image image;

  /// Natively-rendered pixels for [sharpWindow], when available.
  final ui.Image? sharp;
  final ui.Rect? sharpWindow;
  final ui.Rect window;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Offset.zero & size;
    canvas.drawRect(dst, Paint()..color = AppColors.background);
    // The fitted bitmap first: it fills any part of the window the sharp crop does
    // not cover (the window grew since the crop was rendered).
    canvas.drawImageRect(
      image,
      window,
      dst,
      Paint()
        ..filterQuality = FilterQuality.high
        ..isAntiAlias = true,
    );
    final s = sharp, sw = sharpWindow;
    if (s == null || sw == null || window.width <= 0) return;
    // Where the sharp crop's part of the picture sits on screen NOW. Window and box
    // share an aspect, so one scale maps image px to screen px on both axes.
    final k = size.width / window.width;
    final at = Rect.fromLTWH(
      (sw.left - window.left) * k,
      (sw.top - window.top) * k,
      sw.width * k,
      sw.height * k,
    );
    canvas.save();
    canvas.clipRect(dst);
    canvas.drawImageRect(
      s,
      Rect.fromLTWH(0, 0, s.width.toDouble(), s.height.toDouble()),
      at,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ImageWindowPainter old) =>
      old.image != image ||
      old.sharp != sharp ||
      old.sharpWindow != sharpWindow ||
      old.window != window;
}
