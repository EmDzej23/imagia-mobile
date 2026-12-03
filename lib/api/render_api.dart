import '../mosaic/types.dart';
import 'api_client.dart';

class RenderResult {
  RenderResult({
    required this.downloadUrl,
    required this.downloadToken,
    required this.expiresAt,
    required this.fileName,
    required this.renderTimeMs,
  });
  final String downloadUrl;
  final String downloadToken;
  final String expiresAt;
  final String fileName;
  final int renderTimeMs;

  factory RenderResult.fromJson(Map<String, dynamic> j) => RenderResult(
        downloadUrl: j['downloadUrl'] as String? ?? '',
        downloadToken: j['downloadToken'] as String? ?? '',
        expiresAt: j['expiresAt'] as String? ?? '',
        fileName: j['fileName'] as String? ?? 'mosaic.jpg',
        renderTimeMs: (j['renderTimeMs'] as num?)?.toInt() ?? 0,
      );
}

/// Final high-res render via `POST /api/render`.
///
/// IMPORTANT: uses **`mode: "sync"`**, mirroring the web client. The route's
/// render-service (Cloud Run) branch runs first and returns the result directly
/// — it never issues a `jobId`, so an async/poll flow breaks in production. The
/// HTTP request therefore stays open for the whole render; we use a long
/// receive timeout.
class RenderApi {
  RenderApi(this._client);
  final ApiClient _client;

  static const _renderTimeout = Duration(minutes: 6);

  Future<ApiResult<RenderResult>> render({
    required SlimMosaicPlan plan,
    required Map<String, String> tileUrls,
    String? baseUrl,
    String? fileName,
    int? outputLongSide,
    String? tier,
  }) async {
    // The server renders at the plan's outputWidth/outputHeight, so to get a
    // full-size export the client must set them (the plan default is small).
    // Scale so the LONG side == outputLongSide (server caps at its max res).
    final planJson = plan.toJson();
    if (outputLongSide != null && outputLongSide > 0) {
      final bw = plan.baseWidth, bh = plan.baseHeight;
      final double ow, oh;
      if (bw >= bh) {
        ow = outputLongSide.toDouble();
        oh = (outputLongSide * bh / bw).roundToDouble();
      } else {
        oh = outputLongSide.toDouble();
        ow = (outputLongSide * bw / bh).roundToDouble();
      }
      planJson['outputWidth'] = ow;
      planJson['outputHeight'] = oh;
    }

    final res = await _client.post<Map<String, dynamic>>(
      '/api/render',
      body: {
        'mode': 'sync',
        'plan': planJson,
        'tileUrls': tileUrls,
        'baseUrl': ?baseUrl,
        'fileName': ?fileName,
        'tier': ?tier,
      },
      receiveTimeout: _renderTimeout,
      sendTimeout: const Duration(minutes: 2),
    );
    if (!res.isOk || res.data == null) {
      return ApiResult.fail(res.error ?? 'Render failed.', res.status);
    }
    final data = res.data!;
    if (data['success'] != true || data['downloadUrl'] == null) {
      return ApiResult.fail(
          data['error'] as String? ?? 'Render failed.', res.status);
    }
    return ApiResult.ok(RenderResult.fromJson(data), res.status);
  }

  /// Collage high-res render via `POST /api/render` with `kind: "collage"` — the
  /// pile laid on the device ([collagePlan], plan version 2) is composited on Cloud
  /// Run (`render-collage`). Same response shape, token and download flow as [render].
  Future<ApiResult<RenderResult>> renderCollage({
    required Map<String, dynamic> collagePlan,
    required Map<String, String> tileUrls,
    String fileName = 'photo-collage.jpg',
    String? tier,
  }) async {
    final res = await _client.post<Map<String, dynamic>>(
      '/api/render',
      body: {
        'kind': 'collage',
        'collagePlan': collagePlan,
        'tileUrls': tileUrls,
        'fileName': fileName,
        'tier': ?tier,
      },
      receiveTimeout: _renderTimeout,
      sendTimeout: const Duration(minutes: 2),
    );
    if (!res.isOk || res.data == null) {
      return ApiResult.fail(res.error ?? 'Render failed.', res.status);
    }
    final data = res.data!;
    if (data['success'] != true || data['downloadUrl'] == null) {
      return ApiResult.fail(
          data['error'] as String? ?? 'Render failed.', res.status);
    }
    return ApiResult.ok(RenderResult.fromJson(data), res.status);
  }

  /// Tile-less high-res render via `POST /api/render-generative` (word-art /
  /// ancient shapes). Rendered in-Node with @napi-rs/canvas — no tiles, no plan.
  /// Costs 1 token like [render] (free only while `AppConfig.freeRenders` sends
  /// the bridge key). Same response shape as [render], so it reuses
  /// [RenderResult] and the export screen's download flow.
  Future<ApiResult<RenderResult>> renderGenerative({
    required String mode, // 'wordart' | 'ancient' | 'ancient-curved'
    required String baseUrl,
    required Map<String, dynamic> params,
    Map<String, dynamic>? bakedLayout,
    String? fileName,
    int longSide = 10000,
    String? tier,
    Map<String, int>? size,
  }) async {
    final res = await _client.post<Map<String, dynamic>>(
      '/api/render-generative',
      body: {
        'mode': mode,
        'baseUrl': baseUrl,
        'params': params,
        'bakedLayout': ?bakedLayout,
        'longSide': longSide,
        'fileName': ?fileName,
        'tier': ?tier,
        'size': ?size,
      },
      receiveTimeout: _renderTimeout,
      sendTimeout: const Duration(minutes: 2),
    );
    if (!res.isOk || res.data == null) {
      return ApiResult.fail(res.error ?? 'Render failed.', res.status);
    }
    final data = res.data!;
    if (data['success'] != true || data['downloadUrl'] == null) {
      return ApiResult.fail(
          data['error'] as String? ?? 'Render failed.', res.status);
    }
    return ApiResult.ok(RenderResult.fromJson(data), res.status);
  }
}
