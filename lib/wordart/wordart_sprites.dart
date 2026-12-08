import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'wordart_renderer.dart';

/// Word art drawn from a STENCIL ATLAS instead of laying out text per word.
///
/// Measured on the Honor test phone (2026-12-08): 4,786 words took 24 s to draw and a
/// zoom 14.5 s. Every word is a different font size, so the phone shaped and
/// rasterised text ~5,000 times per picture (and again per zoom). Here each distinct
/// line of text is laid out ONCE (white, [_spriteFont] px) into an atlas image, with
/// half/quarter/eighth-size copies; the picture is then a handful of `drawRawAtlas`
/// calls that stamp, scale, rotate and tint those stencils — GPU work, a few ms.
/// Slider changes reuse the atlas (same words); only a new word list rebuilds it.
///
/// Words bigger on screen than the stencil are still drawn as real text, so nothing
/// is ever magnified past its stencil — at zoom those are the few words in view.
/// Layout is untouched; this only changes how the app PREVIEWS it (the purchased
/// file is drawn by the server).
/// Stencil font sizes to try, largest first: a long word list (151 song titles on the
/// test phone made a 5,376 px tall sheet at 64 px) drops to a smaller stencil so the
/// sheet stays within [_maxAtlasHeight]. Words bigger than the stencil on screen are
/// drawn as real text, so a smaller stencil costs only a few more of those.
const List<double> _spriteFonts = [64, 48, 40, 32, 24];
/// Copies at every half-octave down to F/8 (F, F/√2, F/2 … F/8), so a stencil is
/// never shrunk by more than √2 when stamped — stays as crisp as text drawn directly.
const int _levels = 7;
final double _step = math.sqrt2;
const int _pad = 8; // at level 0 (≥1 px at the last level)

/// The same constants as the renderer (`_inkStroke`, `_lineStep`): each word is its
/// fill plus an outline of [_ink] × its size, exactly as the export draws it.
const double _ink = 0.045;
const double _lineStepK = 0.86;
const int _atlasWidth = 2048;
const int _maxAtlasHeight = 4096; // safe texture size on low-end phone GPUs

class _Sprite {
  _Sprite(this.x, this.y, this.w, this.h);
  final double x, y; // top-left of the text box in level-0 px (padding outside)
  final double w, h; // text box size at [_spriteFont]
}

class _Atlas {
  _Atlas(this.font, this.sprites, this.levels);
  final double font; // stencil font size at level 0
  final Map<String, _Sprite> sprites; // 'weight|line'
  final List<ui.Image> levels;

  void dispose() {
    for (final l in levels) {
      l.dispose();
    }
  }
}

_Atlas? _atlas;
Future<_Atlas>? _building;

String _key(int weight, String line) => '$weight|$line';

TextPainter _painter(String line, int weight, double size, Color color,
        {bool outline = false}) =>
    TextPainter(
      text: TextSpan(
        text: line,
        style: TextStyle(
          fontFamily: 'Inter',
          fontWeight: weight == 900 ? FontWeight.w900 : FontWeight.w800,
          fontSize: size,
          color: outline ? null : color,
          foreground: outline
              ? (Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = size * _ink
                ..strokeJoin = StrokeJoin.round
                ..color = color)
              : null,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();

/// One line as the renderer draws it: outline first, then the fill, same colour.
void _paintLine(Canvas c, String line, int weight, double size, Color color,
    double cy) {
  final o = _painter(line, weight, size, color, outline: true);
  o.paint(c, Offset(-o.width / 2, cy - o.height / 2));
  final f = _painter(line, weight, size, color);
  f.paint(c, Offset(-f.width / 2, cy - f.height / 2));
}

/// The atlas holding every line of [geo] — the current one when it already has them
/// all, else a new one for the union (so the old lines stay and it rarely rebuilds).
Future<_Atlas> _atlasFor(WordArtGeometry geo) async {
  while (true) {
    final pending = _building;
    if (pending != null) {
      await pending;
      continue;
    }
    final need = <String>{};
    for (final pl in geo.placements) {
      for (final ln in pl.lines) {
        need.add(_key(pl.weight, ln));
      }
    }
    final cur = _atlas;
    if (cur != null && need.every(cur.sprites.containsKey)) return cur;
    final keys = {...?cur?.sprites.keys, ...need};
    // The union keeps earlier lines (fewer rebuilds); if that no longer fits, start
    // over with just this picture's lines.
    final f = _buildAtlas(keys).catchError(
      (Object _) => _buildAtlas(need),
      test: (e) => e is StateError && keys.length > need.length,
    );
    _building = f;
    try {
      final a = await f;
      _atlas?.dispose();
      _atlas = a;
      return a;
    } finally {
      _building = null;
    }
  }
}

Future<_Atlas> _buildAtlas(Set<String> keys) async {
  // Lay out each line once (fill + outline, white) at the largest stencil size,
  // yielding now and then so the UI keeps breathing. Smaller stencil sizes paint
  // these same layouts scaled — the outline scales with them, as it does with size.
  final fill = <String, TextPainter>{};
  final edge = <String, TextPainter>{};
  var n = 0;
  const white = Color(0xFFFFFFFF);
  final top = _spriteFonts.first;
  for (final k in keys) {
    final bar = k.indexOf('|');
    final weight = int.parse(k.substring(0, bar));
    final line = k.substring(bar + 1);
    fill[k] = _painter(line, weight, top, white);
    edge[k] = _painter(line, weight, top, white, outline: true);
    if (++n % 40 == 0) await Future<void>.delayed(Duration.zero);
  }
  // Tallest first. Positions are multiples of 8 so the copies land near whole pixels.
  final order = fill.keys.toList()
    ..sort((a, b) => fill[b]!.height.compareTo(fill[a]!.height));
  int up8(double v) => ((v / 8).ceil() * 8);
  for (final font in _spriteFonts) {
    final f = font / top;
    final sprites = <String, _Sprite>{};
    var x = 0, y = 0, rowH = 0;
    for (final k in order) {
      final tp = fill[k]!;
      final tw = tp.width * f, th = tp.height * f;
      final cw = up8(tw + 2 * _pad), ch = up8(th + 2 * _pad);
      if (x + cw > _atlasWidth) {
        x = 0;
        y += rowH;
        rowH = 0;
      }
      sprites[k] = _Sprite(x + _pad.toDouble(), y + _pad.toDouble(), tw, th);
      x += cw;
      rowH = math.max(rowH, ch);
    }
    final height = math.max(8, up8((y + rowH).toDouble()));
    if (height > _maxAtlasHeight) continue; // too many lines: smaller stencil
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    for (final k in order) {
      final sp = sprites[k]!;
      c.save();
      c.translate(sp.x, sp.y);
      c.scale(f);
      edge[k]!.paint(c, Offset.zero); // outline first, then the fill
      fill[k]!.paint(c, Offset.zero);
      c.restore();
      if (++n % 40 == 0) await Future<void>.delayed(Duration.zero);
    }
    final level0 = await rec.endRecording().toImage(_atlasWidth, height);
    // Each smaller copy is made straight from level 0 in one high-quality resample
    // (chaining copies of copies blurred the small words more at every step).
    final levels = <ui.Image>[level0];
    for (var i = 1; i < _levels; i++) {
      final prev = level0;
      final w = math.max(1, (level0.width / math.pow(_step, i)).round());
      final h = math.max(1, (level0.height / math.pow(_step, i)).round());
      final r = ui.PictureRecorder();
      Canvas(r).drawImageRect(
        prev,
        Rect.fromLTWH(0, 0, prev.width.toDouble(), prev.height.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..filterQuality = FilterQuality.high,
      );
      levels.add(await r.endRecording().toImage(w, h));
    }
    return _Atlas(font, sprites, levels);
  }
  throw StateError('word art atlas: ${keys.length} lines do not fit');
}

/// Frees the stencil sheet (tens of MB of images). Called when word art closes — the
/// photo modes need the memory on a 4 GB phone; reopening word art rebuilds it.
void releaseWordArtStencils() {
  if (_building != null) return; // in use right now; the next release frees it
  _atlas?.dispose();
  _atlas = null;
}

/// Rasterise [crop] (layout px) of [geo] into an [outW]×[outH] image from the atlas.
/// Null when [isCancelled] turned true while the atlas was being prepared.
Future<ui.Image?> renderWordArtSprites(
  WordArtGeometry geo,
  ui.Rect crop,
  int outW,
  int outH, {
  bool Function()? isCancelled,
}) async {
  final atlas = await _atlasFor(geo);
  if (isCancelled?.call() ?? false) return null;
  final k = outW / crop.width; // output px per layout px
  final perLevel = List.generate(
      _levels, (_) => (t: <double>[], r: <double>[], c: <int>[]));
  final big = <({WordArtPlacement pl, int line, double ly})>[];
  final logStep = math.log(_step);
  for (final pl in geo.placements) {
    final fontPx = pl.size * k;
    // Cull: anything whose bounding circle misses the crop.
    var maxW = 0.0;
    for (final lw in pl.lineWidths) {
      if (lw > maxW) maxW = lw;
    }
    final blockH = pl.size * (0.8 + (pl.lines.length - 1) * _lineStepK);
    final rad = math.sqrt(maxW * maxW + blockH * blockH) / 2 + pl.size * 0.2;
    if (pl.cx + rad < crop.left ||
        pl.cx - rad > crop.right ||
        pl.cy + rad < crop.top ||
        pl.cy - rad > crop.bottom) {
      continue;
    }
    final lineH = pl.size * _lineStepK;
    final cosA = math.cos(pl.angle), sinA = math.sin(pl.angle);
    var ly = -((pl.lines.length - 1) * lineH) / 2;
    for (var i = 0; i < pl.lines.length; i++) {
      final sp = atlas.sprites[_key(pl.weight, pl.lines[i])];
      if (fontPx > atlas.font || sp == null) {
        big.add((pl: pl, line: i, ly: ly));
        ly += lineH;
        continue;
      }
      // Smallest copy still at least as big as the word on screen.
      final lv =
          (math.log(atlas.font / fontPx) / logStep).floor().clamp(0, _levels - 1);
      final d = math.pow(_step, lv).toDouble();
      final scale = fontPx / (atlas.font / d);
      // Line centre in layout px → output px.
      final px = (pl.cx - ly * sinA - crop.left) * k;
      final py = (pl.cy + ly * cosA - crop.top) * k;
      // Each stencil is cut with a margin (the outline and glyph ink reach a little
      // past the text box); the anchor is the text box centre, in the cut-out's own
      // coordinates.
      const m = _pad / 2;
      final ax = (sp.w / 2 + m) / d, ay = (sp.h / 2 + m) / d;
      final scos = cosA * scale, ssin = sinA * scale;
      final b = perLevel[lv];
      b.t.addAll([
        scos,
        ssin,
        px - scos * ax + ssin * ay,
        py - ssin * ax - scos * ay,
      ]);
      b.r.addAll([
        (sp.x - m) / d,
        (sp.y - m) / d,
        (sp.x + sp.w + m) / d,
        (sp.y + sp.h + m) / d,
      ]);
      b.c.add(pl.color.toARGB32());
      ly += lineH;
    }
  }

  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      Paint()..color = geo.ground);
  // Placement order matters where outlines touch; stamping level by level only
  // reorders words that cannot overlap (the packer keeps every box apart).
  final paint = Paint()
    ..filterQuality = FilterQuality.medium
    ..isAntiAlias = true;
  for (var lv = 0; lv < _levels; lv++) {
    final b = perLevel[lv];
    if (b.c.isEmpty) continue;
    canvas.drawRawAtlas(
      atlas.levels[lv],
      Float32List.fromList(b.t),
      Float32List.fromList(b.r),
      Int32List.fromList(b.c),
      BlendMode.modulate,
      null,
      paint,
    );
  }
  // Words larger than the stencil: real text (only the few big ones in view).
  for (final e in big) {
    final pl = e.pl;
    canvas.save();
    canvas.translate((pl.cx - crop.left) * k, (pl.cy - crop.top) * k);
    if (pl.angle != 0) canvas.rotate(pl.angle);
    _paintLine(canvas, pl.lines[e.line], pl.weight, pl.size * k, pl.color,
        e.ly * k);
    canvas.restore();
  }
  final pic = rec.endRecording();
  final img = await pic.toImage(outW, outH);
  pic.dispose();
  return img;
}
