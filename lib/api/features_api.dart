import 'api_client.dart';

/// Server feature flags / limits from `GET /api/features`. We mainly need the
/// in-app **max output resolution** so the render produces full-size output
/// (the regular render uses the plan's `outputWidth`, so the client must set
/// it — same as the web does at export).
class FeaturesApi {
  FeaturesApi(this._client);
  final ApiClient _client;

  /// In-app max output long side (px), or null if it can't be determined.
  Future<int?> maxResolution() async {
    final res = await _client.get<Map<String, dynamic>>('/api/features');
    if (res.isOk && res.data != null) {
      final v = (res.data!['maxResolution'] as num?)?.toInt();
      if (v != null && v >= 1000) return v;
    }
    return null;
  }

  /// The collage download's long side (admin → Performance → Collage export size), or
  /// null if unknown. The server applies it to every collage render.
  Future<int?> collageExportLong() async {
    final res = await _client.get<Map<String, dynamic>>('/api/features');
    if (res.isOk && res.data != null) {
      final v = (res.data!['collageExportLong'] as num?)?.toInt();
      if (v != null && v >= 1000) return v;
    }
    return null;
  }

  /// The tint a new project starts with (admin → Studio defaults), or null if unknown.
  Future<double?> defaultTintStrength() async {
    final res = await _client.get<Map<String, dynamic>>('/api/features');
    if (!res.isOk || res.data == null) return null;
    final d = res.data!['mosaicDefaults'];
    final v = d is Map ? (d['tintStrength'] as num?)?.toDouble() : null;
    if (v == null || !v.isFinite) return null;
    return v.clamp(0.0, 0.5).toDouble();
  }

  /// Whether the collage mode is offered to this user (admin switch, or an admin) —
  /// the same flag the web studio reads.
  Future<bool> collageEnabled() async {
    final res = await _client.get<Map<String, dynamic>>('/api/features');
    return res.isOk && res.data != null && res.data!['collageEnabled'] == true;
  }
}
