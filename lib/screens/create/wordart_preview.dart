import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../wordart/wordart_renderer.dart';
import '../../wordart/wordart_sprites.dart' show releaseWordArtStencils;
import '../../state/studio_controller.dart';
import '../../wordart/parse_texts.dart';
import '../../wordart/starter_words.dart';
import '../../theme/app_colors.dart';
import 'loupe_preview.dart';

/// Long side (px) the word-art preview BITMAP is rasterised at. The words are laid out
/// at [wordartLayoutLong] (2400, like the web) and drawn scaled down into this; the
/// zoom re-renders the visible window sharp from the geometry anyway.
const double _previewLong = 1400;

/// Live word-art preview. Samples the base once, then — debounced on any
/// look-setting change — packs the words and RASTERISES to a single [ui.Image].
/// The widget then just displays that static bitmap (like [AncientPreview]).
class WordArtPreview extends StatefulWidget {
  const WordArtPreview({
    super.key,
    required this.base,
    required this.params,
    this.showingExampleWords = false,
    this.wordCount = 0,
    this.onEditWords,
  });

  final BaseImage base;
  final WordArtParams params;

  /// No words of their own yet — the picture shows the example words. The button on
  /// the picture says so and opens the words sheet.
  final bool showingExampleWords;

  /// How many of their own words the picture uses (shown on the button).
  final int wordCount;

  /// Opens the "Your words" sheet. Null = no button.
  final VoidCallback? onEditWords;

  @override
  State<WordArtPreview> createState() => _WordArtPreviewState();
}

class _WordArtPreviewState extends State<WordArtPreview> {
  /// The sampled base + layout size ([_w]×[_h], 2400 on the long side).
  WordArtSource? _src;
  int _w = 0, _h = 0;

  /// The bitmap's size ([_previewLong] on the long side).
  int _rw = 0, _rh = 0;
  ui.Image? _image;

  /// Kept so the loupe can re-render a crop at device resolution. Geometry is small
  /// (a word list), unlike the raster it produces, so holding it costs almost nothing.
  WordArtGeometry? _geo;

  /// [wordArtLayoutKey] of the params [_geo] was packed with. A change that keeps
  /// it (saturation, brightness, true colour, title colour) only recolours [_geo] —
  /// the same colours a new pack would give, without the seconds-long packing.
  WordArtParams? _geoKey;
  Timer? _debounce;
  int _token = 0;
  bool _building = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WordArtPreview old) {
    super.didUpdateWidget(old);
    if (old.base != widget.base) {
      _token++;
      _src = null;
      _geoKey = null; // the layout belongs to the old photo
      _load();
    } else if (old.params != widget.params) {
      _scheduleBuild();
    }
  }

  Future<void> _load() async {
    final base = widget.base;
    final src = await wordArtSourceFromImage(base.thumbnail);
    if (!mounted || src == null || base != widget.base) return;
    _src = src;
    _w = src.w;
    _h = src.h;
    final k = _previewLong / math.max(_w, _h);
    _rw = math.max(1, (_w * k).round());
    _rh = math.max(1, (_h * k).round());
    _build();
  }

  void _scheduleBuild() {
    _debounce?.cancel();
    _token++; // whatever is in flight is now stale
    if (!_building) setState(() => _building = true);
    // Longer than a slider tick: while a finger drags, wait for it to rest.
    _debounce = Timer(const Duration(milliseconds: 250), _build);
  }

  /// One build at a time. On a slow phone packing takes seconds; starting another for
  /// every pause of a slider ran several at once (each slowing the others) and then
  /// drew every finished-but-stale result too. Now a request made while one runs just
  /// marks it stale, and the latest settings are built once it returns.
  bool _running = false;
  bool _again = false;

  Future<void> _build() async {
    final src = _src;
    if (src == null || _w < 2 || _h < 2) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    if (!_building) setState(() => _building = true);
    try {
      do {
        _again = false;
        final token = ++_token;
        bool stale() => !mounted || token != _token;
        final sw = Stopwatch()..start();
        final params = widget.params;
        final key = wordArtLayoutKey(params);
        final prev = _geo;
        final geo = (prev != null && _geoKey == key
                ? recolorWordArt(prev, params)
                : null) ??
            await buildWordArtFromSource(src, params);
        final tPack = sw.elapsedMilliseconds;
        if (stale()) {
          continue; // the debounce (or a run it queued) builds the latest
        }
        sw.reset();
        final img = await renderWordArtPreview(
          geo,
          _w,
          _h,
          _rw,
          _rh,
          isCancelled: stale,
        );
        if (img == null) {
          continue; // the debounce (or a run it queued) builds the latest
        }
        // ignore: avoid_print
        print(
          '[wordart] ${geo.placements.length} words: pack ${tPack}ms, '
          'draw ${sw.elapsedMilliseconds}ms',
        );
        if (stale()) {
          img.dispose();
          continue; // the debounce (or a run it queued) builds the latest
        }
        _image?.dispose();
        setState(() {
          _image = img;
          _geo = geo;
          _geoKey = key;
          _building = false;
        });
      } while (_again && mounted);
    } catch (e) {
      // Never leave "Arranging words…" up for good: report it and stop the veil.
      // ignore: avoid_print
      print('[wordart] preview failed: $e');
      if (mounted) setState(() => _building = false);
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    releaseWordArtStencils();
    _debounce?.cancel();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return RepaintBoundary(
      child: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (img != null)
              LoupePreviewImage(
                image: img,
                sharpenWhileMoving: true,
                cropRenderer: _geo == null
                    ? null
                    // The loupe's crop is in BITMAP px; the geometry is in layout px.
                    : (crop, outW, outH) {
                        final k = _w / _rw;
                        final sw = Stopwatch()..start();
                        return renderWordArtCrop(
                          _geo!,
                          _w,
                          _h,
                          ui.Rect.fromLTWH(
                            crop.left * k,
                            crop.top * k,
                            crop.width * k,
                            crop.height * k,
                          ),
                          outW,
                          outH,
                        ).then((img) {
                          // ignore: avoid_print
                          print(
                            '[wordart] zoom ${outW}x$outH '
                            '${sw.elapsedMilliseconds}ms',
                          );
                          return img;
                        });
                      },
              ),
            if (img == null || _building)
              Container(
                color: img == null
                    ? null
                    : Colors.black.withValues(alpha: 0.35),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: AppColors.accent),
                      SizedBox(height: 12),
                      Text(
                        'Arranging words…',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            // Last, so it stays tappable over the "Arranging words…" veil.
            if (widget.onEditWords != null && img != null)
              // Bottom-left: the studio puts "Pinch to zoom" top-left and the
              // full-screen button bottom-right.
              Positioned(
                left: 8,
                bottom: 8,
                right: 56,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: _WordsButton(
                    example: widget.showingExampleWords,
                    count: widget.wordCount,
                    onTap: widget.onEditWords!,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Build [WordArtParams] from the studio state (phrases come from the shared
/// [StudioState.textInput] / [StudioState.textUppercase], parsed the same way
/// the old text mode did).
WordArtParams wordartParamsFromState(StudioState studio) {
  final s = studio.settings;
  final own = usablePhrases(
    parseTextPhrases(studio.textInput, uppercase: studio.textUppercase),
  );
  // No words of their own yet: the example words (the web does the same), never a
  // picture made of "WORD". Export adopts them as the user's words first.
  final phrases = own.isNotEmpty
      ? own
      : usablePhrases(
          parseTextPhrases(exampleWordsText, uppercase: studio.textUppercase),
        );
  final titleColor = s.wordartTitleColor.trim();
  return WordArtParams(
    phrases: phrases,
    palette: s.wordartPalette.round(),
    density: s.wordartDensity,
    rotation: s.wordartRotation,
    contrast: s.wordartContrast,
    ground: s.wordartGround,
    vivid: s.wordartVivid,
    empty: s.wordartEmpty,
    coverage: s.wordartCoverage,
    seedNonce: studio.wordartSeedNonce,
    caption: s.wordartCaption.trim(),
    captionColor: titleColor.isEmpty ? null : titleColor,
    saturate: s.wordartTrueColor ? 1 : s.wordartSaturate,
    brightness: s.wordartTrueColor ? 1 : s.wordartBrightness,
    trueColor: s.wordartTrueColor,
  );
}

/// The button on the picture: amber "These are example words — add yours" while the
/// example words show, else a quiet "Words (N)". Opens the words sheet.
class _WordsButton extends StatelessWidget {
  const _WordsButton({
    required this.example,
    required this.count,
    required this.onTap,
  });

  final bool example;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFFF2D28B);
    return Material(
      color: example ? const Color(0xE62A2110) : const Color(0xCC0A0B0F),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: example
              ? amber.withValues(alpha: 0.6)
              : const Color(0x33FFFFFF),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.edit_outlined,
                size: 15,
                color: example ? amber : Colors.white70,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  example
                      ? 'These are example words — add yours'
                      : 'Words ($count)',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: example ? const Color(0xFFF7E7C0) : Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
