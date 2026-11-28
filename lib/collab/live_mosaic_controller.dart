import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../api/collab_api.dart';
import '../mosaic/local_recolor.dart' show RecolorCell, applyLocalRecolor;

/// The live grid as the server set it up (GET /api/collab/{id}/live `config`).
class LiveConfig {
  const LiveConfig({
    required this.mode,
    required this.target,
    required this.cols,
    required this.rows,
    required this.baseW,
    required this.baseH,
    required this.baseId,
  });

  final String mode; // 'square' | 'portrait' | 'landscape'
  final int target, cols, rows;
  final double baseW, baseH;
  final String? baseId;

  int get spots => cols * rows;

  /// Cell width / height (lib/live-mosaic.ts).
  double get cellAspect =>
      mode == 'portrait' ? 2 / 3 : (mode == 'landscape' ? 3 / 2 : 1);

  static LiveConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    final cols = (j['cols'] as num?)?.toInt() ?? 0,
        rows = (j['rows'] as num?)?.toInt() ?? 0;
    if (cols <= 0 || rows <= 0) return null;
    return LiveConfig(
      mode: (j['mode'] as String?) ?? 'square',
      target: (j['target'] as num?)?.toInt() ?? cols * rows,
      cols: cols,
      rows: rows,
      baseW: (j['baseW'] as num?)?.toDouble() ?? cols.toDouble(),
      baseH: (j['baseH'] as num?)?.toDouble() ?? rows.toDouble(),
      baseId: j['baseId'] as String?,
    );
  }
}

/// One placed photo.
class LivePlacement {
  const LivePlacement(this.spot, this.id, this.name, this.color);
  final int spot;
  final String id;
  final String name;
  final ui.Color color;

  static LivePlacement? fromJson(Object? p) {
    if (p is! List || p.length < 2) return null;
    final spot = (p[0] as num?)?.toInt();
    final id = p[1];
    if (spot == null || id is! String) return null;
    return LivePlacement(
      spot,
      id,
      p.length > 2 ? (p[2]?.toString() ?? '') : '',
      _hex(p.length > 3 ? p[3]?.toString() : null),
    );
  }

  static ui.Color _hex(String? h) {
    final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(h ?? '');
    if (m == null) return const ui.Color(0xFF1A1D26);
    return ui.Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
  }
}

/// Where a photo's picture is: a rect inside a decoded sprite sheet.
class LiveSprite {
  const LiveSprite(this.sheet, this.src, this.px);
  final ui.Image sheet;
  final ui.Rect src;

  /// The size it was cut at (device px of the cell's long side).
  final int px;
}

/// A space's live group mosaic, kept current by the server's push stream — the app
/// port of the web's live-mosaic.tsx client (no polling, ever):
/// - GET …/live for the full state; the SSE stream sends `hello {v}` on every connect,
///   then one delta per change (`add` / `del` / `full` / `retile`) with `v` bumped by
///   exactly 1. A delta is applied only when it follows our version; anything else
///   re-fetches once.
/// - Photos load as sprite sheets (≤48 per request, cut to the spot size by the
///   server), so a 1,000-photo screen is ~21 small requests.
class LiveMosaicController extends ChangeNotifier {
  LiveMosaicController(this._api, this.shareId);

  final CollabApi _api;
  final String shareId;

  LiveConfig? config;
  final Map<int, LivePlacement> bySpot = {};
  int placed = 0, photos = 0, contributors = 0;
  double overlayStrength = 0.4, saturation = 1.2;
  bool overlayBlur = true;

  /// Tile colour: each photo is recoloured toward its spot of the main picture (the
  /// studio's in-cell recolour, from the project's settings — default 1), like the web
  /// wall. 0 = photos as they are.
  double recolor = 1;

  /// The main picture sampled 5×5 per spot (RGBA, cols·5 × rows·5) for the recolour.
  Uint8List? _spotSamples;
  String? _samplesKey;
  bool loaded = false;
  String? error;

  /// The main picture (for the faint ghost under empty spots and the photo blend).
  ui.Image? base;
  String? _baseLoadedFor;

  /// When each spot last received a photo (for the pop-in).
  final Map<int, int> poppedAt = {};

  /// Called for every photo arrival seen on the stream (event screen toasts).
  void Function(String name)? onArrival;

  int _v = -1;
  bool _disposed = false;
  CancelToken? _cancel;
  Timer? _retry;

  final Map<String, LiveSprite> _sprites = {};
  final Set<String> _loading = {};
  final Set<String> _missing = {};
  int _rev = 0;
  int _inFlight = 0;
  final List<_SheetJob> _queue = [];

  LiveSprite? spriteOf(String id) => _sprites[id];

  // ── lifecycle ─────────────────────────────────────────────────────────────

  Future<void> start() async {
    await refresh();
    _listen();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryWant?.cancel();
    _cancel?.cancel();
    _retry?.cancel();
    final sheets = <ui.Image>{for (final s in _sprites.values) s.sheet};
    for (final s in sheets) {
      s.dispose();
    }
    base?.dispose();
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Re-reads the whole state (start, a version gap, `full`, after own changes).
  Future<void> refresh() async {
    final res = await _api.liveState(shareId);
    if (_disposed) return;
    if (!res.isOk || res.data == null) {
      error = res.error ?? 'Could not load the live mosaic.';
      loaded = true;
      _changed();
      return;
    }
    _apply(res.data!);
  }

  void _apply(Map<String, dynamic> j) {
    if (j['same'] == true) return;
    _v = (j['v'] as num?)?.toInt() ?? _v;
    final cfg = LiveConfig.fromJson(j['config']);
    final gridChanged =
        config == null ||
        cfg == null ||
        cfg.cols != config!.cols ||
        cfg.rows != config!.rows ||
        cfg.mode != config!.mode;
    config = cfg;
    final spotBefore = {for (final e in bySpot.entries) e.value.id: e.key};
    bySpot.clear();
    for (final p in (j['placements'] as List? ?? const [])) {
      final pl = LivePlacement.fromJson(p);
      if (pl != null) bySpot[pl.spot] = pl;
    }
    _counts(j['counts']);
    final o = j['overlay'];
    if (o is Map) {
      overlayStrength = (o['strength'] as num?)?.toDouble() ?? overlayStrength;
      overlayBlur = o['blur'] != false;
      saturation = (o['saturation'] as num?)?.toDouble() ?? saturation;
      final rc = (o['recolor'] as num?)?.toDouble().clamp(0.0, 1.0);
      if (rc != null && rc != recolor) {
        recolor = rc;
        _dropSprites(); // recoloured at the old strength
      }
    }
    if (gridChanged) {
      _dropSprites();
    } else if (recolor > 0) {
      // A photo that moved (rearrange) was recoloured for its old spot.
      for (final e in bySpot.entries) {
        final was = spotBefore[e.value.id];
        if (was != null && was != e.key) _sprites.remove(e.value.id);
      }
    }
    error = null;
    loaded = true;
    _loadBase();
    _changed();
  }

  void _counts(Object? k) {
    if (k is! Map) return;
    placed = (k['placed'] as num?)?.toInt() ?? placed;
    photos = (k['photos'] as num?)?.toInt() ?? photos;
    contributors = (k['contributors'] as num?)?.toInt() ?? contributors;
  }

  Future<void> _loadBase() async {
    final id = config?.baseId;
    if (id == null || id == _baseLoadedFor) return;
    _baseLoadedFor = id;
    final bytes = await _api.imageBytes(id, size: 768);
    if (bytes == null || _disposed) return;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final img = (await codec.getNextFrame()).image;
      if (_disposed) {
        img.dispose();
        return;
      }
      base?.dispose();
      base = img;
      _spotSamples = null;
      _samplesKey = null;
      // Photos that arrived before the main picture weren't recoloured yet.
      if (recolor > 0) _dropSprites();
      _changed();
    } catch (_) {
      /* no ghost — the photos still show */
    }
  }

  // ── push stream ───────────────────────────────────────────────────────────

  Future<void> _listen() async {
    if (_disposed) return;
    _cancel = CancelToken();
    final stream = await _api.liveStream(shareId, _cancel!);
    if (stream == null) {
      _scheduleReconnect();
      return;
    }
    var event = 'message';
    final data = StringBuffer();
    try {
      await for (final line
          in stream
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (_disposed) return;
        if (line.isEmpty) {
          if (data.isNotEmpty) _onEvent(event, data.toString());
          event = 'message';
          data.clear();
        } else if (line.startsWith(':')) {
          // heartbeat
        } else if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          if (data.isNotEmpty) data.write('\n');
          data.write(line.substring(5).trimLeft());
        }
      }
    } catch (_) {
      /* dropped — reconnect */
    }
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _retry?.cancel();
    // The server closes the stream every ~5 min on purpose; reconnect at once-ish.
    _retry = Timer(const Duration(seconds: 2), _listen);
  }

  void _onEvent(String event, String raw) {
    Map<String, dynamic> m;
    try {
      m = (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final v = (m['v'] as num?)?.toInt();
    if (event == 'hello') {
      if (v != _v) unawaited(refresh());
      return;
    }
    final t = m['t'];
    if (t == 'full' || v == null || v != _v + 1) {
      if (t == 'retile' && v != _v + 1) _dropSprites();
      unawaited(refresh());
      return;
    }
    _v = v;
    _counts(m['k']);
    switch (t) {
      case 'add':
        final pl = LivePlacement.fromJson(m['p']);
        if (pl != null) {
          // A move: the photo leaves its old spot (and its recolour with it).
          final moved = bySpot.values.any(
            (p) => p.id == pl.id && p.spot != pl.spot,
          );
          if (moved && recolor > 0) _sprites.remove(pl.id);
          bySpot.removeWhere((_, p) => p.id == pl.id);
          bySpot[pl.spot] = pl;
          poppedAt[pl.spot] = DateTime.now().millisecondsSinceEpoch;
          if (pl.name.isNotEmpty) onArrival?.call(pl.name);
        }
      case 'del':
        final spot = (m['spot'] as num?)?.toInt();
        if (spot != null) bySpot.remove(spot);
      case 'retile':
        final id = m['id'];
        if (id is String) {
          _sprites.remove(id);
          _missing.remove(id);
          _rev++;
        }
    }
    _changed();
  }

  // ── photos (sprite sheets) ────────────────────────────────────────────────

  void _dropSprites() {
    final sheets = <ui.Image>{for (final s in _sprites.values) s.sheet};
    _sprites.clear();
    _missing.clear();
    // Queued photos are no longer "loading": the next want() asks for them again.
    // (Leaving them marked was the bug that left part of the wall as flat colour.)
    for (final j in _queue) {
      _loading.removeAll(j.ids);
    }
    _queue.clear();
    // Sheets still in flight were asked for under the old state: their result is
    // thrown away (see _loadSheet) and those photos asked for again.
    _gen++;
    for (final s in sheets) {
      s.dispose();
    }
    _rewantSoon(Duration.zero);
  }

  /// Bumped by [_dropSprites]; a sheet started under an older one is discarded.
  int _gen = 0;

  /// The ids of the last want() — re-asked after a reset or a failed sheet.
  List<String> _lastWantIds = const [];
  int _lastWantPx = 0;
  Timer? _retryWant;

  /// Ask again for the last wanted photos, a moment from now (a reset, a failed or
  /// discarded sheet). The view asks only when something changes, so without this a
  /// failed sheet would stay colour until the next arrival.
  void _rewantSoon([Duration delay = const Duration(seconds: 2)]) {
    if (_disposed || _lastWantIds.isEmpty) return;
    _retryWant?.cancel();
    _retryWant = Timer(delay, () {
      if (!_disposed) want(_lastWantIds, _lastWantPx);
    });
  }

  /// Make sure [ids] have pictures of at least [px] device px (long side). Small
  /// spots (under ~11 px) never ask — they draw as their average colour.
  void want(Iterable<String> ids, int px) {
    final cfg = config;
    if (cfg == null) return;
    _lastWantIds = ids.toList();
    _lastWantPx = px;
    px = px.clamp(8, 256);
    final need = <String>[];
    for (final id in ids) {
      if (_loading.contains(id) || _missing.contains(id)) continue;
      final have = _sprites[id];
      if (have != null && have.px >= px * 0.8) continue;
      need.add(id);
    }
    if (need.isEmpty) return;
    final a = cfg.cellAspect;
    final w = a >= 1 ? px : math.max(8, (px * a).round());
    final h = a >= 1 ? math.max(8, (px / a).round()) : px;
    for (var i = 0; i < need.length; i += 48) {
      final chunk = need.sublist(i, math.min(need.length, i + 48));
      _loading.addAll(chunk);
      _queue.add(_SheetJob(chunk, w, h, px, _gen));
    }
    _pump();
  }

  void _pump() {
    while (_inFlight < 3 && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _inFlight++;
      unawaited(
        _loadSheet(job).whenComplete(() {
          _inFlight--;
          _pump();
        }),
      );
    }
  }

  Future<void> _loadSheet(_SheetJob job) async {
    try {
      final res = await _api.liveSprite(
        shareId,
        job.ids,
        w: job.w,
        h: job.h,
        rev: _rev,
      );
      if (_disposed) return;
      if (res == null) {
        _rewantSoon(const Duration(seconds: 3)); // network hiccup: try again
        return;
      }
      final codec = await ui.instantiateImageCodec(res.bytes);
      var sheet = (await codec.getNextFrame()).image;
      if (_disposed) {
        sheet.dispose();
        return;
      }
      sheet = await _recolorSheet(sheet, job);
      if (_disposed) {
        sheet.dispose();
        return;
      }
      if (job.gen != _gen) {
        // Reset while it loaded (main picture arrived, grid / Tile colour changed).
        sheet.dispose();
        _rewantSoon(Duration.zero);
        return;
      }
      var used = false;
      for (var i = 0; i < job.ids.length; i++) {
        final id = job.ids[i];
        if (res.missing.contains(id)) {
          _missing.add(id);
          continue;
        }
        final old = _sprites[id];
        _sprites[id] = LiveSprite(
          sheet,
          ui.Rect.fromLTWH(
            ((i % 8) * job.w).toDouble(),
            ((i ~/ 8) * job.h).toDouble(),
            job.w.toDouble(),
            job.h.toDouble(),
          ),
          job.px,
        );
        used = true;
        if (old != null && !_sprites.values.any((s) => s.sheet == old.sheet)) {
          old.sheet.dispose();
        }
      }
      if (!used) sheet.dispose();
      _changed();
    } catch (_) {
      _rewantSoon(const Duration(seconds: 3)); // colour for now; try again
    } finally {
      _loading.removeAll(job.ids);
    }
  }

  /// The main picture sampled 5×5 per spot (same as the web's spot samples).
  Future<Uint8List?> _samples() async {
    final cfg = config, img = base;
    if (cfg == null || img == null) return null;
    final key = '${cfg.baseId}:${cfg.cols}x${cfg.rows}';
    if (_samplesKey == key && _spotSamples != null) return _spotSamples;
    final w = cfg.cols * 5, h = cfg.rows * 5;
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImageRect(
      img,
      ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final pic = rec.endRecording();
    final small = await pic.toImage(w, h);
    pic.dispose();
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    small.dispose();
    if (data == null) return null;
    _samplesKey = key;
    return _spotSamples = data.buffer.asUint8List();
  }

  /// Tile colour on a freshly loaded sheet: each photo toned toward its spot (the
  /// studio's in-cell recolour, byte-for-byte the web's applyLocalRecolor). Returns the
  /// sheet unchanged when off, or before the main picture has loaded.
  Future<ui.Image> _recolorSheet(ui.Image sheet, _SheetJob job) async {
    final cfg = config;
    if (recolor <= 0 || cfg == null) return sheet;
    final samples = await _samples();
    if (samples == null) return sheet;
    final spotOf = {for (final p in bySpot.values) p.id: p.spot};
    final cells = <RecolorCell>[];
    final W = cfg.cols * 5;
    for (var i = 0; i < job.ids.length; i++) {
      final spot = spotOf[job.ids[i]];
      if (spot == null) continue;
      final col = spot % cfg.cols, row = spot ~/ cfg.cols;
      final grid = Float64List(75);
      var r = 0.0, g = 0.0, b = 0.0;
      for (var yy = 0; yy < 5; yy++) {
        for (var xx = 0; xx < 5; xx++) {
          final k = ((row * 5 + yy) * W + col * 5 + xx) * 4;
          final o = (yy * 5 + xx) * 3;
          grid[o] = samples[k].toDouble();
          grid[o + 1] = samples[k + 1].toDouble();
          grid[o + 2] = samples[k + 2].toDouble();
          r += samples[k];
          g += samples[k + 1];
          b += samples[k + 2];
        }
      }
      cells.add(
        RecolorCell(
          x: ((i % 8) * job.w).toDouble(),
          y: ((i ~/ 8) * job.h).toDouble(),
          w: job.w.toDouble(),
          h: job.h.toDouble(),
          avg: [r / 25, g / 25, b / 25],
          grid: grid,
        ),
      );
    }
    if (cells.isEmpty) return sheet;
    final data = await sheet.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return sheet;
    final px = data.buffer.asUint8List();
    applyLocalRecolor(px, sheet.width, sheet.height, cells, recolor);
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      px,
      sheet.width,
      sheet.height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    final out = await done.future;
    sheet.dispose();
    return out;
  }
}

class _SheetJob {
  _SheetJob(this.ids, this.w, this.h, this.px, this.gen);
  final List<String> ids;
  final int w, h, px, gen;
}
