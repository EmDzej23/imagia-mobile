import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'live_mosaic_controller.dart';

/// The ghost of the main picture under empty spots (web `GHOST`).
const double _ghost = 0.12;
const Duration _pop = Duration(milliseconds: 420);
const ui.Color _bg = ui.Color(0xFF06080E);

/// Draws a live group mosaic (port of the web's live-mosaic.tsx canvas): the faint main
/// picture under empty spots, each placed photo in its spot (its average colour until
/// its picture arrives, or when the spot is too small to be worth one), the studio's
/// photo blend + saturation on top, a pop-in for new arrivals and a glow on [mine].
/// Pinch / drag to zoom; after a gesture settles only the spots on screen fetch
/// sharper copies.
class LiveMosaicView extends StatefulWidget {
  const LiveMosaicView({
    super.key,
    required this.controller,
    this.mine = const {},
    this.interactive = true,
  });

  final LiveMosaicController controller;
  final Set<String> mine;
  final bool interactive;

  @override
  State<LiveMosaicView> createState() => _LiveMosaicViewState();
}

class _LiveMosaicViewState extends State<LiveMosaicView>
    with SingleTickerProviderStateMixin {
  final TransformationController _zoom = TransformationController();

  /// Runs only while a photo is popping in (created on first need).
  Ticker? _ticker;
  Timer? _settle;
  Size _box = Size.zero;
  ui.Image? _smallBase;
  ui.Image? _smallFor;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void didUpdateWidget(LiveMosaicView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _ticker?.dispose();
    _settle?.cancel();
    _zoom.dispose();
    _smallBase?.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    _makeSmallBase();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (widget.controller.poppedAt.values.any(
      (t) => now - t < _pop.inMilliseconds,
    )) {
      final tk = _ticker ??= createTicker((_) => _tick());
      if (!tk.isActive) tk.start();
    }
    setState(() {});
    _scheduleWant();
  }

  void _tick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final c = widget.controller;
    c.poppedAt.removeWhere((_, t) => now - t > _pop.inMilliseconds);
    if (c.poppedAt.isEmpty) _ticker?.stop();
    setState(() {});
  }

  /// The photo blend draws the main picture tiny and stretched — the web's blur
  /// (about 100 px on its short side).
  Future<void> _makeSmallBase() async {
    final b = widget.controller.base;
    if (b == null || b == _smallFor) return;
    _smallFor = b;
    final k = 100 / math.min(b.width, b.height);
    final w = math.max(1, (b.width * k).round()),
        h = math.max(1, (b.height * k).round());
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImageRect(
      b,
      Rect.fromLTWH(0, 0, b.width.toDouble(), b.height.toDouble()),
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final pic = rec.endRecording();
    final img = await pic.toImage(w, h);
    pic.dispose();
    if (!mounted) {
      img.dispose();
      return;
    }
    _smallBase?.dispose();
    setState(() => _smallBase = img);
  }

  void _scheduleWant() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 180), _want);
  }

  /// Ask for pictures of the spots on screen, at the size they're shown.
  void _want() {
    if (!mounted) return;
    final c = widget.controller;
    final cfg = c.config;
    if (cfg == null || _box.isEmpty) return;
    final g = _GridGeom(cfg, _box);
    final scale = _zoom.value.getMaxScaleOnAxis();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cellPx = math.max(g.cw, g.ch) * scale * dpr;
    if (cellPx < 11) return; // colour is all you'd see
    final inv = Matrix4.tryInvert(_zoom.value);
    Rect view = Offset.zero & _box;
    if (inv != null) {
      final a = MatrixUtils.transformPoint(inv, Offset.zero);
      final b = MatrixUtils.transformPoint(
        inv,
        Offset(_box.width, _box.height),
      );
      view = Rect.fromPoints(a, b);
    }
    final c0 = ((view.left - g.ox) / g.cw).floor().clamp(0, cfg.cols - 1);
    final c1 = ((view.right - g.ox) / g.cw).ceil().clamp(0, cfg.cols);
    final r0 = ((view.top - g.oy) / g.ch).floor().clamp(0, cfg.rows - 1);
    final r1 = ((view.bottom - g.oy) / g.ch).ceil().clamp(0, cfg.rows);
    // Every spot on screen. Only a ZOOMED view caps how many sharper copies it asks for
    // (the web caps those at ~400); at the fitted size every photo is wanted — the old
    // cap here broke out of one row only, so past 600 photos most of the wall stayed
    // colour.
    final cap = scale > 1.05 ? 600 : 1 << 30;
    final ids = <String>[];
    rows:
    for (var r = r0; r < r1; r++) {
      for (var col = c0; col < c1; col++) {
        final p = c.bySpot[r * cfg.cols + col];
        if (p != null) ids.add(p.id);
        if (ids.length >= cap) break rows;
      }
    }
    c.want(ids, cellPx.round());
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cfg = c.config;
    if (cfg == null) {
      return const ColoredBox(color: _bg, child: SizedBox.expand());
    }
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        if (size != _box) {
          _box = size;
          WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleWant());
        }
        final paint = RepaintBoundary(
          child: CustomPaint(
            size: size,
            painter: _LivePainter(
              controller: c,
              smallBase: _smallBase,
              mine: widget.mine,
              now: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );
        if (!widget.interactive) return ColoredBox(color: _bg, child: paint);
        final g = _GridGeom(cfg, size);
        // Max zoom puts a spot at about 140 px (the web's limit).
        final maxScale = math.max(2.0, 140 / math.max(1, math.min(g.cw, g.ch)));
        return ColoredBox(
          color: _bg,
          child: GestureDetector(
            onDoubleTap: () {
              _zoom.value = _zoom.value.getMaxScaleOnAxis() > 1.05
                  ? Matrix4.identity()
                  // 3× around the centre.
                  : (Matrix4.identity()
                      ..translateByDouble(-size.width, -size.height, 0, 1)
                      ..scaleByDouble(3, 3, 1, 1));
              _scheduleWant();
            },
            child: InteractiveViewer(
              transformationController: _zoom,
              minScale: 1,
              maxScale: maxScale,
              onInteractionEnd: (_) => _scheduleWant(),
              child: paint,
            ),
          ),
        );
      },
    );
  }
}

/// Where the grid sits in the box (contain-fit).
class _GridGeom {
  _GridGeom(LiveConfig cfg, Size box) {
    final gw = cfg.cols * cfg.cellAspect, gh = cfg.rows.toDouble();
    final k = math.min(box.width / gw, box.height / gh);
    cw = cfg.cellAspect * k;
    ch = k;
    w = gw * k;
    h = gh * k;
    ox = (box.width - w) / 2;
    oy = (box.height - h) / 2;
  }
  late final double cw, ch, w, h, ox, oy;
}

List<double> _saturationMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return [
    sr + s, sg, sb, 0, 0, //
    sr, sg + s, sb, 0, 0, //
    sr, sg, sb + s, 0, 0, //
    0, 0, 0, 1, 0,
  ];
}

class _LivePainter extends CustomPainter {
  _LivePainter({
    required this.controller,
    required this.smallBase,
    required this.mine,
    required this.now,
  }) : super(repaint: controller);

  final LiveMosaicController controller;
  final ui.Image? smallBase;
  final Set<String> mine;
  final int now;

  @override
  void paint(Canvas canvas, Size size) {
    final c = controller;
    final cfg = c.config;
    if (cfg == null) return;
    final g = _GridGeom(cfg, size);
    final grid = Rect.fromLTWH(g.ox, g.oy, g.w, g.h);
    canvas.drawRect(Offset.zero & size, Paint()..color = _bg);

    final base = c.base;
    final blend = smallBase ?? base;
    // The faint main picture under everything (empty spots keep only this).
    if (base != null) {
      canvas.drawImageRect(
        base,
        Rect.fromLTWH(0, 0, base.width.toDouble(), base.height.toDouble()),
        grid,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = const Color.fromRGBO(0, 0, 0, _ghost),
      );
    }

    // Photos (saturation applied to the whole photo layer, like the web's CSS filter).
    canvas.saveLayer(
      grid,
      Paint()
        ..colorFilter = ColorFilter.matrix(_saturationMatrix(c.saturation)),
    );
    final fill = Paint();
    final img = Paint()..filterQuality = FilterQuality.medium;
    final cells = <Rect>[];
    c.bySpot.forEach((spot, p) {
      final col = spot % cfg.cols, row = spot ~/ cfg.cols;
      if (row >= cfg.rows) return;
      var r = Rect.fromLTWH(g.ox + col * g.cw, g.oy + row * g.ch, g.cw, g.ch);
      final t = c.poppedAt[spot];
      if (t != null) {
        final k = Curves.easeOutBack.transform(
          ((now - t) / _pop.inMilliseconds).clamp(0.0, 1.0),
        );
        r = Rect.fromCenter(
          center: r.center,
          width: r.width * k,
          height: r.height * k,
        );
      }
      cells.add(r);
      final sp = c.spriteOf(p.id);
      if (sp != null) {
        canvas.drawImageRect(sp.sheet, sp.src, r, img);
      } else {
        canvas.drawRect(r, fill..color = p.color);
      }
    });
    canvas.restore();

    // The photo blend over the photos: each cell gets its part of the main picture.
    if (blend != null && c.overlayStrength > 0.001) {
      final over = Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, c.overlayStrength.clamp(0.0, 0.5));
      final sx = blend.width / g.w, sy = blend.height / g.h;
      for (final r in cells) {
        final src = Rect.fromLTWH(
          (r.left - g.ox) * sx,
          (r.top - g.oy) * sy,
          r.width * sx,
          r.height * sy,
        );
        canvas.drawImageRect(blend, src, r, over);
      }
    }

    // The viewer's own photos glow.
    if (mine.isNotEmpty) {
      final glow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, math.min(g.cw, g.ch) * 0.08)
        ..color = const Color(0xFFF2D28B);
      c.bySpot.forEach((spot, p) {
        if (!mine.contains(p.id)) return;
        final col = spot % cfg.cols, row = spot ~/ cfg.cols;
        canvas.drawRect(
          Rect.fromLTWH(
            g.ox + col * g.cw,
            g.oy + row * g.ch,
            g.cw,
            g.ch,
          ).deflate(glow.strokeWidth / 2),
          glow,
        );
      });
    }
  }

  @override
  bool shouldRepaint(covariant _LivePainter old) =>
      old.smallBase != smallBase || old.mine != mine || old.now != now;
}
