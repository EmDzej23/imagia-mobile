
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/render_api.dart';
import '../mosaic/download_tiers.dart';
import '../wordart/parse_texts.dart';
import '../wordart/starter_words.dart';
import '../wordart/wordart_renderer.dart';
import '../services/haptics.dart';
import '../services/notifications.dart';
import 'auth_controller.dart';
import 'features_providers.dart';
import 'collage_controller.dart';
import 'studio_controller.dart';
import '../collage/collage_renderer.dart' show collagePlanJson;

final renderApiProvider =
    Provider((ref) => RenderApi(ref.watch(apiClientProvider)));

/// True while the export/render screen is mounted. The app-wide render
/// indicator hides itself when this is true (so it doesn't show on the very
/// screen it would link to). The export screen toggles it on mount/unmount.
class OnRenderScreen extends Notifier<bool> {
  @override
  bool build() => false;
  set value(bool v) => state = v;
}

final onRenderScreenProvider =
    NotifierProvider<OnRenderScreen, bool>(OnRenderScreen.new);

enum RenderPhase { idle, rendering, completed, failed }

class RenderUiState {
  const RenderUiState({
    this.phase = RenderPhase.idle,
    this.message = '',
    this.result,
    this.error,
  });

  final RenderPhase phase;
  final String message;
  final RenderResult? result;
  final String? error;

  bool get isBusy => phase == RenderPhase.rendering;

  RenderUiState copyWith({
    RenderPhase? phase,
    String? message,
    RenderResult? result,
    String? error,
  }) =>
      RenderUiState(
        phase: phase ?? this.phase,
        message: message ?? this.message,
        result: result ?? this.result,
        error: error,
      );
}

final renderControllerProvider =
    NotifierProvider<RenderController, RenderUiState>(RenderController.new);

class RenderController extends Notifier<RenderUiState> {
  @override
  RenderUiState build() => const RenderUiState();

  RenderApi get _api => ref.read(renderApiProvider);

  /// The download tier this export is for (lib/mosaic/download_tiers.dart). Set by
  /// [reset] when an export starts; kept for a retry. The server caps the file to it
  /// and spends that tier's credit.
  DownloadTier _tier = DownloadTier.ultra;
  DownloadTier get tier => _tier;

  /// Builds the slim plan + tileUrls from current studio state and runs the
  /// final server render synchronously (the route returns the result directly,
  /// proxying to the Cloud Run render service when enabled).
  Future<void> start() async {
    // Never run two renders at once (re-entering the export screen via the
    // global indicator must not restart an in-flight render).
    if (state.phase == RenderPhase.rendering) return;
    final studio = ref.read(studioControllerProvider);
    // Collage: no base photo — the photos are the picture.
    if (studio.settings.mosaicMode == 'collage') {
      NotificationService.instance.requestPermission();
      await _startCollage(studio);
      return;
    }
    final base = studio.base;
    if (base == null) return;

    // Ask for notification permission now, in context, so we can alert the user
    // when the (possibly long) render finishes — even if they background the app.
    NotificationService.instance.requestPermission();

    // Tile-less modes (ancient / word art) have no tile plan — they render
    // server-side from the base + look params via /api/render-generative (1 token).
    final mode = studio.settings.mosaicMode;
    if (mode == 'ancient' || mode == 'ancient-curved' || mode == 'wordart') {
      await _startGenerative(studio, mode);
      return;
    }

    final plan = studio.plan;
    if (plan == null) return;

    state = const RenderUiState(
        phase: RenderPhase.rendering, message: 'Rendering your mosaic…');

    final tileUrls = {for (final t in studio.tiles) t.id: t.blobUrl};
    // Render at the server's in-app max resolution (the plan default is small).
    final maxRes = await ref.read(maxResolutionProvider.future);
    final res = await _api.render(
      plan: plan,
      tileUrls: tileUrls,
      baseUrl: base.blobUrl,
      fileName: '${base.name}-mosaic.jpg',
      // …or the bought tier's size (Social / HD) — the server enforces the same cap.
      // Social / HD always ask for their own size, even when the server's max couldn't be
      // read (null): the studio's output size (8000 wide) made portraits too tall for HD.
      outputLongSide: maxRes != null
          ? tierLongSide(_tier, TierFamily.photo, maxRes)
          : (_tier == DownloadTier.ultra ? null : tierLongSide(_tier, TierFamily.photo, 1 << 30)),
      tier: _tier.wire,
    );

    if (!res.isOk || res.data == null) {
      state = state.copyWith(
          phase: RenderPhase.failed, error: res.error ?? 'Render failed.');
      return;
    }

    state = state.copyWith(phase: RenderPhase.completed, result: res.data);
    // Celebrate, notify (deep-links to the preview) + refresh the token balance.
    Haptics.success();
    NotificationService.instance.showRenderDone(fileName: res.data!.fileName);
    ref.read(authControllerProvider.notifier).refreshUser();
  }

  /// Collage export: lay the SAME pile the preview shows (same photos, settings and
  /// shuffle) and send it to the server compositor.
  Future<void> _startCollage(StudioState studio) async {
    final collage = ref.read(collageControllerProvider.notifier);
    if (!collage.settled) {
      state = state.copyWith(
          phase: RenderPhase.failed,
          error: 'The collage is still getting ready — try again in a moment.');
      return;
    }
    state = const RenderUiState(
        phase: RenderPhase.rendering, message: 'Rendering your collage…');
    final params = collageParamsFrom(studio, collage.seedNonce);
    final placements = await layPile(collage.pieces(), params);
    final urls = <String, String>{};
    for (final p in placements) {
      final src = collage.sourceFor(p.tileId, p.kind);
      if (src != null) urls[p.tileId] = src;
    }
    final kept = [for (final p in placements) if (urls.containsKey(p.tileId)) p];
    if (kept.isEmpty) {
      state = state.copyWith(
          phase: RenderPhase.failed, error: 'Add photos to make a collage.');
      return;
    }
    final res = await _api.renderCollage(
      collagePlan: collagePlanJson(placements: kept, params: params),
      tileUrls: urls,
      tier: _tier.wire,
    );
    if (!res.isOk || res.data == null) {
      state = state.copyWith(
          phase: RenderPhase.failed, error: res.error ?? 'Render failed.');
      return;
    }
    state = state.copyWith(phase: RenderPhase.completed, result: res.data);
    Haptics.success();
    NotificationService.instance.showRenderDone(fileName: res.data!.fileName);
    ref.read(authControllerProvider.notifier).refreshUser();
  }

  /// Server render for the tile-less modes (word art / ancient shapes) via
  /// /api/render-generative. Builds the look params from settings — the same
  /// shape the web sends — and reuses the completed/failed phases + download flow.
  Future<void> _startGenerative(StudioState studio, String mode) async {
    final base = studio.base!;
    final baseUrl = base.blobUrl;
    if (baseUrl.isEmpty) {
      state = state.copyWith(
          phase: RenderPhase.failed,
          error: 'The base photo is still uploading — try again in a moment.');
      return;
    }

    final isWord = mode == 'wordart';
    state = RenderUiState(
        phase: RenderPhase.rendering,
        message: _tier == DownloadTier.ultra
            ? (isWord ? 'Rendering your word art at 10K…' : 'Rendering your mosaic at 10K…')
            : (isWord ? 'Rendering your word art…' : 'Rendering your mosaic…'));

    final s = studio.settings;
    final Map<String, dynamic> params;
    Map<String, dynamic>? bakedLayout;
    if (isWord) {
      final phrases = usablePhrases(
          parseTextPhrases(studio.textInput, uppercase: studio.textUppercase));
      final trueColor = s.wordartTrueColor;
      final saturate = trueColor ? 1.0 : s.wordartSaturate;
      final brightness = trueColor ? 1.0 : s.wordartBrightness;
      // No words of their own: the example words the preview showed (the studio adopts
      // them as the user's words when export starts, so this is only a safety net).
      final phraseList = phrases.isEmpty
          ? usablePhrases(
              parseTextPhrases(exampleWordsText, uppercase: studio.textUppercase))
          : phrases;
      final caption = s.wordartCaption.trim();
      final titleColor = s.wordartTitleColor.trim();
      params = {
        'phrases': phraseList,
        'density': s.wordartDensity,
        'rotation': s.wordartRotation,
        'contrast': s.wordartContrast,
        'palette': s.wordartPalette.round(),
        'ground': s.wordartGround,
        'vivid': s.wordartVivid,
        'empty': s.wordartEmpty,
        'coverage': s.wordartCoverage,
        'seedNonce': studio.wordartSeedNonce,
        'caption': caption,
        'captionColor': titleColor.isEmpty ? null : titleColor,
        'saturate': saturate,
        'brightness': brightness,
        'trueColor': trueColor,
      };
      // Bake the layout in-app (identical to the preview) so the 10K export reproduces THIS
      // exact arrangement instead of re-packing on the server (which diverges by engine).
      try {
        // Same sampling + layout size as the preview (wordArtSourceFromImage).
        final src = await wordArtSourceFromImage(base.thumbnail);
        if (src != null) {
          final geo = await buildWordArtFromSource(
            src,
            WordArtParams(
              phrases: phraseList,
              density: s.wordartDensity,
              rotation: s.wordartRotation,
              contrast: s.wordartContrast,
              palette: s.wordartPalette.round(),
              ground: s.wordartGround,
              vivid: s.wordartVivid,
              empty: s.wordartEmpty,
              coverage: s.wordartCoverage,
              seedNonce: studio.wordartSeedNonce,
              caption: caption,
              captionColor: titleColor.isEmpty ? null : titleColor,
              saturate: saturate,
              brightness: brightness,
              trueColor: trueColor,
            ),
          );
          bakedLayout = wordArtLayoutJson(geo, src.w, src.h);
        }
      } catch (_) {
        /* baking failed — server will re-render from params */
      }
    } else {
      final curved = mode == 'ancient-curved';
      params = {
        'stoneSize': s.ancientStoneSize,
        'grout': s.ancientGrout,
        'irregularity': s.ancientIrregularity,
        'variation': s.ancientVariation,
        'bevel': s.ancientBevel,
        'groutColor': s.ancientGroutColor,
        'curviness': curved ? s.ancientCurviness : 0,
        'shape': curved ? s.ancientShape : 'none',
        'seedNonce': studio.ancientSeedNonce,
      };
    }

    final suffix = isWord ? 'word-art' : 'ancient-mosaic';
    // The exact size the paywall showed (same inputs): word art in the baked layout's
    // shape, stone in the photo's. The server renders this size when it fits the tier.
    final long = tierLongSide(_tier, tierFamily(mode), 10000);
    final shape = bakedLayout != null
        ? (bakedLayout['w'] as num) / (bakedLayout['h'] as num)
        : base.thumbnail.width / base.thumbnail.height;
    final size = sizeForLong(long, shape.toDouble());
    final res = await _api.renderGenerative(
      mode: mode,
      baseUrl: baseUrl,
      params: params,
      bakedLayout: bakedLayout,
      fileName: '${base.name}-$suffix',
      longSide: long,
      tier: _tier.wire,
      size: {'w': size.width.round(), 'h': size.height.round()},
    );

    if (!res.isOk || res.data == null) {
      state = state.copyWith(
          phase: RenderPhase.failed, error: res.error ?? 'Render failed.');
      return;
    }

    state = state.copyWith(phase: RenderPhase.completed, result: res.data);
    Haptics.success();
    NotificationService.instance.showRenderDone(fileName: res.data!.fileName);
    ref.read(authControllerProvider.notifier).refreshUser();
  }

  /// A fresh export, for [tier] (Ultra unless the paywall sold or used another).
  void reset({DownloadTier tier = DownloadTier.ultra}) {
    _tier = tier;
    state = const RenderUiState();
  }
}
