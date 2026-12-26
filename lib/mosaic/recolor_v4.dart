import 'dart:math' as math;
import 'dart:typed_data';

/// Tile recolouring, VERSION 4 — the Dart port of foto-mozaik `lib/mosaic/recolor-v4.ts`
/// (web studio + export server since 2026-12-24). Same maths, same operation order, so
/// the app's preview matches its export (`test/recolor_v4_test.dart` checks it against
/// the web's output; a value may differ by 1 level where the platform's cube root / exp
/// round their last bit differently).
///
/// Versions 1–3 (local_recolor.dart) first faded each tile's colour to 60% and pulled it
/// toward the photo in RGB — the milky veil. Version 4:
///   - no fading: every pixel of the tile moves by the SAME amount in OKLab (a colour
///     space that matches how we see), so the tile keeps its own colours and contrast;
///   - "Shading inside tiles": a soft 5×5 field following the photo's light/colour
///     pattern inside the cell (minus the tile's own broad pattern), limited to the cell;
///   - soft ends: lightness eases into black/white instead of clipping.
/// Plans sent with `recolorVersion: 4` get it on the server; older builds keep 1–3.

/// How far the tile's average moves toward the photo's at "Tile colour" 1.
const double recolorV4Strength = 0.85;

/// Default "Shading inside tiles" (0..1, studio slider) — 0.6.
const double defaultTileShading = 0.6;

const int _n = 5;

/// sRGB byte → linear, exact.
final Float64List _srgbToLin = () {
  final t = Float64List(256);
  for (var i = 0; i < 256; i++) {
    final v = i / 255;
    t[i] = v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }
  return t;
}();

/// linear 0..1 → sRGB 0..255 (unrounded), table + linear interpolation — only used to
/// build [_linToByte], exactly as the web builds its table.
const int _linSteps = 16384;
final Float64List _linToSrgb = () {
  final t = Float64List(_linSteps + 2);
  for (var i = 0; i <= _linSteps + 1; i++) {
    final v = math.min(1.0, i / _linSteps);
    t[i] = 255 *
        (v <= 0.0031308
            ? v * 12.92
            : 1.055 * math.pow(v, 1 / 2.4).toDouble() - 0.055);
  }
  return t;
}();
double _linToSrgb255(double v) {
  if (!(v > 0)) return 0;
  if (v >= 1) return 255;
  final f = v * _linSteps;
  final i = f.floor();
  final t = f - i;
  return _linToSrgb[i] + (_linToSrgb[i + 1] - _linToSrgb[i]) * t;
}

/// linear 0..1 → rounded sRGB byte, by table (65536 bins) — the web's LIN_TO_BYTE.
const int _linBins = 65535;
final Uint8List _linToByteT = () {
  final t = Uint8List(_linBins + 1);
  for (var i = 0; i <= _linBins; i++) {
    // JS Math.round: half up.
    t[i] = (_linToSrgb255((i + 0.5) / (_linBins + 1)) + 0.5).floor();
  }
  return t;
}();
@pragma('vm:prefer-inline')
int _linToByte(double v) =>
    v > 0 ? (v < 1 ? _linToByteT[(v * (_linBins + 1)).toInt()] : 255) : 0;

/// Cube root. Dart has no `cbrt`: a table gives a close start (or `pow` near 0), then
/// one Halley step makes it the correctly rounded cube root in practice (like JS
/// Math.cbrt) — about 3× faster than `pow` alone.
const int _cbrtSteps = 4096;
final Float64List _cbrtT = () {
  final t = Float64List(_cbrtSteps + 2);
  for (var i = 0; i <= _cbrtSteps + 1; i++) {
    t[i] = math.pow(math.min(1.0, i / _cbrtSteps), 1 / 3).toDouble();
  }
  return t;
}();
@pragma('vm:prefer-inline')
double _cbrt(double x) {
  double y;
  if (x > 1.0 / 256 && x < 1) {
    final f = x * _cbrtSteps;
    final i = f.toInt();
    y = _cbrtT[i] + (_cbrtT[i + 1] - _cbrtT[i]) * (f - i);
  } else {
    if (!(x > 0)) return x == 0 ? 0 : -_cbrt(-x);
    y = math.pow(x, 1 / 3).toDouble();
  }
  final y3 = y * y * y;
  return y * (y3 + 2 * x) / (2 * y3 + x);
}

/// OKLab of a (possibly fractional) 0..255 sRGB colour — for averages.
void _rgbToOklab(double r, double g, double b, Float64List o, int oi) {
  double lin(double c) {
    final v = c.clamp(0.0, 255.0) / 255;
    return v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  final lr = lin(r), lg = lin(g), lb = lin(b);
  final l = _cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
  final m = _cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
  final s = _cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
  o[oi] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
  o[oi + 1] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  o[oi + 2] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
}

/// Lightness eased into the printable range instead of clipping.
@pragma('vm:prefer-inline')
double _softL(double l) => l < 0.04
    ? 0.04 - 0.04 * (1 - math.exp((l - 0.04) / 0.04))
    : l > 0.97
        ? 0.97 + 0.03 * (1 - math.exp(-(l - 0.97) / 0.03))
        : l;

/// Recolour one cell in place — the web's `recolorCellV4`.
///
/// [data] holds rows of [stride] pixels with [channels] bytes each; buffer row 0 is
/// canvas row [rowOffset]. Pixels in [x0,x1)×[y0,y1) are processed; ([cx],[cy],[cw],[ch])
/// is the cell's full rectangle, which positions the 5×5 grid. With 4 channels, pixels
/// with alpha < 128 are left alone; [contains] (pixel centre → in the cell) does the same
/// for shaped cells. [region] = the cell's photo colour (0..255), [photo] = the photo's
/// 5×5 colours (75 values, row-major) or null for a plain colour shift. [strength] is the
/// "Tile colour" slider, [shading] "Shading inside tiles"; both scaled by [strength].
void recolorCellV4(
  Uint8List data,
  int stride,
  int channels,
  int rowOffset,
  int x0,
  int y0,
  int x1,
  int y1,
  double cx,
  double cy,
  double cw,
  double ch,
  List<double> region,
  List<double>? photo,
  double strength,
  double shading, {
  bool Function(double px, double py)? contains,
}) {
  final st = strength.clamp(0.0, 1.0);
  if (!(st > 0) || x1 <= x0 || y1 <= y0 || !(cw > 0) || !(ch > 0)) return;
  final sS = recolorV4Strength * st;
  final sh = photo != null ? shading.clamp(0.0, 1.0) * st : 0.0;
  final c4 = channels, w = x1 - x0, h = y1 - y0;

  final colBlock = Int32List(w), colA = Int32List(w), colB = Int32List(w);
  final colW = Float64List(w);
  for (var c = 0; c < w; c++) {
    final u = (x0 + c + 0.5 - cx) / cw;
    colBlock[c] = math.min(_n - 1, math.max(0, (u * _n).floor()));
    final f = math.min(_n - 1.0, math.max(0.0, u * _n - 0.5));
    final a = f.floor();
    colA[c] = a;
    colB[c] = math.min(_n - 1, a + 1);
    colW[c] = f - a;
  }

  // Pass 1: every pixel's OKLab (kept), the tile's 5×5 block means and overall mean.
  final lab = Float32List(w * h * 3);
  final use = Uint8List(w * h);
  final sums = Float64List(_n * _n * 3), counts = Float64List(_n * _n);
  var t0 = 0.0, t1 = 0.0, t2 = 0.0;
  var n = 0;
  final lut = _srgbToLin;
  for (var y = y0; y < y1; y++) {
    final gy = math.min(_n - 1, math.max(0, (((y + 0.5 - cy) / ch) * _n).floor())) * _n;
    var i = ((y - rowOffset) * stride + x0) * c4;
    for (var c = 0; c < w; c++, i += c4) {
      if (c4 == 4 && data[i + 3] < 128) continue;
      if (contains != null && !contains(x0 + c + 0.5, y + 0.5)) continue;
      final p = (y - y0) * w + c, li = p * 3;
      use[p] = 1;
      final r = lut[data[i]], g = lut[data[i + 1]], bb = lut[data[i + 2]];
      final l_ = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bb);
      final m_ = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bb);
      final s_ = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bb);
      final lL = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_;
      final aA = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_;
      final bB = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_;
      lab[li] = lL;
      lab[li + 1] = aA;
      lab[li + 2] = bB;
      final bi = gy + colBlock[c], b3 = bi * 3;
      // The full-precision values, as the web sums them (lab keeps float32 copies).
      sums[b3] += lL;
      sums[b3 + 1] += aA;
      sums[b3 + 2] += bB;
      counts[bi]++;
      t0 += lL;
      t1 += aA;
      t2 += bB;
      n++;
    }
  }
  if (n == 0) return;
  final tm = [t0 / n, t1 / n, t2 / n];

  // The correction field: shift S·(photo − tile) in OKLab, plus the shading
  // sh·(photo's pattern − tile's own pattern) per 5×5 block.
  final anchor = Float64List(3);
  _rgbToOklab(region[0], region[1], region[2], anchor, 0);
  final f = Float64List(_n * _n * 3);
  final pl = Float64List(_n * _n * 3);
  final pm = Float64List(3);
  if (sh > 0 && photo != null) {
    for (var q = 0; q < _n * _n; q++) {
      _rgbToOklab(photo[q * 3], photo[q * 3 + 1], photo[q * 3 + 2], pl, q * 3);
      pm[0] += pl[q * 3];
      pm[1] += pl[q * 3 + 1];
      pm[2] += pl[q * 3 + 2];
    }
    pm[0] /= _n * _n;
    pm[1] /= _n * _n;
    pm[2] /= _n * _n;
  }
  for (var q = 0; q < _n * _n; q++) {
    for (var k = 0; k < 3; k++) {
      var v = sS * (anchor[k] - tm[k]);
      if (sh > 0) {
        final tb = counts[q] > 0 ? sums[q * 3 + k] / counts[q] : tm[k];
        v += sh * ((pl[q * 3 + k] - pm[k]) - (tb - tm[k]));
      }
      f[q * 3 + k] = v;
    }
  }

  // Pass 2: the field blended in y once per row, then per pixel in x; ease the
  // lightness; back to sRGB bytes.
  final rr = Float64List(_n * 3);
  for (var y = y0; y < y1; y++) {
    final fy = math.max(0.0, math.min(_n - 1.0, ((y + 0.5 - cy) / ch) * _n - 0.5));
    final ya = fy.floor(), yb = math.min(_n - 1, ya + 1);
    final wy = fy - ya, wy1 = 1 - wy;
    for (var q = 0; q < _n * 3; q++) {
      rr[q] = f[ya * _n * 3 + q] * wy1 + f[yb * _n * 3 + q] * wy;
    }
    var i = ((y - rowOffset) * stride + x0) * c4;
    for (var c = 0; c < w; c++, i += c4) {
      final p = (y - y0) * w + c;
      if (use[p] == 0) continue;
      final wx = colW[c], wx1 = 1 - wx, a = colA[c] * 3, b = colB[c] * 3;
      final li = p * 3;
      final lL = _softL(lab[li] + rr[a] * wx1 + rr[b] * wx);
      final aA = lab[li + 1] + rr[a + 1] * wx1 + rr[b + 1] * wx;
      final bB = lab[li + 2] + rr[a + 2] * wx1 + rr[b + 2] * wx;
      var l = lL + 0.3963377774 * aA + 0.2158037573 * bB;
      var m = lL - 0.1055613458 * aA - 0.0638541728 * bB;
      var s = lL - 0.0894841775 * aA - 1.2914855480 * bB;
      l = l * l * l;
      m = m * m * m;
      s = s * s * s;
      data[i] = _linToByte(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s);
      data[i + 1] = _linToByte(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s);
      data[i + 2] = _linToByte(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
    }
  }
}
