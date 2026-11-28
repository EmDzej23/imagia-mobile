import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../core/config.dart';
import 'api_client.dart';

/// Group mosaics ("collab spaces") — the same server API the web uses
/// (foto-mozaik app/api/collab/*, docs/group-mosaic-plan.md). The app is always signed
/// in, so a space it creates is OWNED by the user: they are its organiser, and anyone
/// else with the link adds photos — guests on the web page without an account, app
/// users through their account. No cookies are needed.

/// One of the user's spaces (GET /api/collab).
class CollabSpaceSummary {
  const CollabSpaceSummary({
    required this.shareId,
    required this.name,
    required this.projectId,
    required this.kind,
    required this.tileCount,
    required this.contributors,
    required this.liveSpots,
    required this.createdAt,
  });

  final String shareId;
  final String name;
  final String? projectId;
  final String kind; // 'collection' | 'live'
  final int tileCount;
  final int contributors;
  final int? liveSpots;
  final DateTime? createdAt;

  bool get isLive => kind == 'live';

  factory CollabSpaceSummary.fromJson(Map<String, dynamic> j) =>
      CollabSpaceSummary(
        shareId: j['shareId'] as String,
        name: (j['name'] as String?) ?? 'Group mosaic',
        projectId: j['projectId'] as String?,
        kind: j['kind'] == 'live' ? 'live' : 'collection',
        tileCount: (j['tileCount'] as num?)?.toInt() ?? 0,
        contributors: (j['contributors'] as num?)?.toInt() ?? 0,
        liveSpots: (j['liveSpots'] as num?)?.toInt(),
        createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? ''),
      );
}

/// One photo in a space. Never carries a blob URL — images come through
/// [CollabApi.imagePath], which checks who is asking.
class CollabItem {
  const CollabItem({
    required this.id,
    required this.type,
    required this.fileName,
    required this.contributorName,
    required this.createdAt,
    required this.selectedAsBase,
    required this.mine,
    this.tileKey,
  });

  final String id;
  final String type; // 'tile' | 'base'
  final String fileName;
  final String? contributorName;
  final DateTime? createdAt;
  final bool selectedAsBase;
  final bool mine;

  /// The studio's tile id for this photo — the key its crops are saved under
  /// (organiser only).
  final String? tileKey;

  bool get isTile => type == 'tile';

  factory CollabItem.fromJson(Map<String, dynamic> j) => CollabItem(
    id: j['id'] as String,
    type: j['type'] == 'base' ? 'base' : 'tile',
    fileName: (j['fileName'] as String?) ?? '',
    contributorName: j['contributorName'] as String?,
    createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? ''),
    selectedAsBase: j['selectedAsBase'] == true,
    mine: j['mine'] == true,
    tileKey: j['tileKey'] as String?,
  );
}

/// What one viewer sees of a space (GET /api/collab/{shareId}).
class CollabState {
  const CollabState({
    required this.tiles,
    required this.bases,
    required this.contributors,
    required this.mine,
    required this.items,
    required this.isOrganiser,
    required this.status,
    required this.name,
    required this.kind,
    required this.projectId,
    required this.livePaid,
  });

  final int tiles, bases, contributors, mine;
  final List<CollabItem> items;
  final bool isOrganiser;
  final String status;

  /// Null on a server from before these fields (the app then asks the live route).
  final String? name;
  final String? kind;

  /// Organiser only.
  final String? projectId;
  final bool livePaid;

  bool get isLive => kind == 'live';

  /// Fills what an older server leaves out (name / kind / project) from the user's own
  /// space list — the organiser's spaces are always in it.
  CollabState withSummary(CollabSpaceSummary s) => CollabState(
    tiles: tiles,
    bases: bases,
    contributors: contributors,
    mine: mine,
    items: items,
    isOrganiser: isOrganiser,
    status: status,
    name: name ?? s.name,
    kind: kind ?? s.kind,
    projectId: projectId ?? s.projectId,
    livePaid: livePaid,
  );

  List<CollabItem> get tileItems => [
    for (final i in items)
      if (i.isTile) i,
  ];
  CollabItem? get base {
    for (final i in items) {
      if (!i.isTile && i.selectedAsBase) return i;
    }
    for (final i in items) {
      if (!i.isTile) return i;
    }
    return null;
  }

  factory CollabState.fromJson(Map<String, dynamic> j) {
    final c = (j['counts'] as Map?) ?? const {};
    int n(String k) => (c[k] as num?)?.toInt() ?? 0;
    return CollabState(
      tiles: n('tiles'),
      bases: n('bases'),
      contributors: n('contributors'),
      mine: n('mine'),
      items: [
        for (final it in (j['items'] as List? ?? const []))
          if (it is Map) CollabItem.fromJson(it.cast<String, dynamic>()),
      ],
      isOrganiser: j['isOrganiser'] == true,
      status: (j['status'] as String?) ?? 'draft',
      name: j['name'] as String?,
      kind: j['kind'] as String?,
      projectId: j['projectId'] as String?,
      livePaid: j['livePaid'] == true,
    );
  }
}

/// Result of one upload.
enum CollabUploadOutcome { ok, full, failed }

class CollabUploadResult {
  const CollabUploadResult(this.outcome, {this.item, this.error});
  final CollabUploadOutcome outcome;
  final CollabItem? item;
  final String? error;
}

/// The web's goal bar (collab-client.ts `photoGoal`): 300, then the next hundred.
int collabPhotoGoal(int tiles) =>
    tiles < 300 ? 300 : ((tiles + 1) / 100).ceil() * 100;

/// The link guests open (the same page the web shares).
String collabShareUrl(String shareId) =>
    '${AppConfig.webBaseUrl}/collab/$shareId';

/// The full-screen event screen on the web.
String collabLiveScreenUrl(String shareId) => '${collabShareUrl(shareId)}/live';

/// The ready-made invite (web messages/en.json `Collab.inviteMessage`).
String collabInviteMessage(String name, String shareId) =>
    'Help me make a photo mosaic for “$name”: add your photos here 👉 ${collabShareUrl(shareId)}';

/// An email invite waiting for the signed-in user (GET /api/collab/invites).
class CollabInvite {
  const CollabInvite({
    required this.id,
    required this.shareId,
    required this.name,
    required this.kind,
    required this.inviterName,
    required this.opened,
  });

  final String id, shareId, name, kind;
  final String? inviterName;
  final bool opened;

  factory CollabInvite.fromJson(Map<String, dynamic> j) => CollabInvite(
    id: j['id'] as String,
    shareId: j['shareId'] as String,
    name: (j['name'] as String?) ?? 'Group mosaic',
    kind: j['kind'] == 'live' ? 'live' : 'collection',
    inviterName: j['inviterName'] as String?,
    opened: j['opened'] == true,
  );
}

/// One address the organiser invited, and how far it got.
class SpaceInvite {
  const SpaceInvite({
    required this.id,
    required this.address,
    required this.status,
  });
  final String id, address;

  /// 'invited' | 'opened' | 'joined' (added photos).
  final String status;

  factory SpaceInvite.fromJson(Map<String, dynamic> j) => SpaceInvite(
    id: j['id'] as String,
    address: (j['email'] as String?) ?? '',
    status: (j['status'] as String?) ?? 'invited',
  );
}

/// What sending invites did: who got one, and who was skipped (and why).
class InviteSendResult {
  const InviteSendResult(this.sent, this.skipped);
  final List<String> sent;

  /// address → reason ('invalid' | 'already' | 'self' | 'limit').
  final Map<String, String> skipped;
}

class CollabApi {
  CollabApi(this._client);
  final ApiClient _client;

  // ── Email invites ──────────────────────────────────────────────────────────

  Future<ApiResult<InviteSendResult>> sendInvites(
    String shareId,
    List<String> addresses,
  ) async {
    final res = await _client.post<Map<String, dynamic>>(
      '${_p(shareId)}/invites',
      body: {'emails': addresses},
    );
    if (!res.isOk || res.data == null)
      return ApiResult.fail(res.error, res.status);
    final skipped = <String, String>{};
    for (final s in (res.data!['skipped'] as List? ?? const [])) {
      if (s is Map && s['email'] is String)
        skipped[s['email'] as String] = '${s['reason']}';
    }
    return ApiResult.ok(
      InviteSendResult([
        for (final e in (res.data!['sent'] as List? ?? const [])) '$e',
      ], skipped),
      res.status,
    );
  }

  Future<ApiResult<List<SpaceInvite>>> spaceInvites(String shareId) async {
    final res = await _client.get<Map<String, dynamic>>(
      '${_p(shareId)}/invites',
    );
    if (!res.isOk) return ApiResult.fail(res.error, res.status);
    return ApiResult.ok([
      for (final i in (res.data?['invites'] as List? ?? const []))
        if (i is Map) SpaceInvite.fromJson(i.cast<String, dynamic>()),
    ], res.status);
  }

  Future<ApiResult<List<CollabInvite>>> myInvites() async {
    final res = await _client.get<Map<String, dynamic>>('/api/collab/invites');
    if (!res.isOk) return ApiResult.fail(res.error, res.status);
    return ApiResult.ok([
      for (final i in (res.data?['invites'] as List? ?? const []))
        if (i is Map) CollabInvite.fromJson(i.cast<String, dynamic>()),
    ], res.status);
  }

  Future<bool> dismissInvite(String inviteId) async {
    final res = await _client.delete<dynamic>(
      '/api/collab/invites/${Uri.encodeComponent(inviteId)}',
    );
    return res.isOk;
  }

  String _p(String shareId) => '/api/collab/${Uri.encodeComponent(shareId)}';

  /// The user's own spaces, newest first.
  Future<ApiResult<List<CollabSpaceSummary>>> list() async {
    final res = await _client.get<Map<String, dynamic>>('/api/collab');
    if (!res.isOk) return ApiResult.fail(res.error, res.status);
    final raw = res.data?['spaces'];
    return ApiResult.ok([
      for (final s in (raw is List ? raw : const []))
        if (s is Map) CollabSpaceSummary.fromJson(s.cast<String, dynamic>()),
    ], res.status);
  }

  /// Creates a space (and its project). Returns the share id.
  Future<ApiResult<({String shareId, String? projectId})>> create({
    required String name,
    required String kind,
  }) async {
    final res = await _client.post<Map<String, dynamic>>(
      '/api/collab',
      body: {'name': name, 'kind': kind, 'source': 'app'},
    );
    if (!res.isOk || res.data?['shareId'] is! String) {
      return ApiResult.fail(res.error ?? 'Could not create it.', res.status);
    }
    return ApiResult.ok((
      shareId: res.data!['shareId'] as String,
      projectId: res.data!['projectId'] as String?,
    ), res.status);
  }

  Future<ApiResult<CollabState>> state(String shareId) async {
    final res = await _client.get<Map<String, dynamic>>(_p(shareId));
    if (!res.isOk || res.data == null)
      return ApiResult.fail(res.error, res.status);
    return ApiResult.ok(CollabState.fromJson(res.data!), res.status);
  }

  /// Path (relative to the API base) of a photo, access-checked by the server.
  String imagePath(String contributionId, {int size = 256}) =>
      '/api/collab-image?id=${Uri.encodeComponent(contributionId)}&size=$size';

  Future<Uint8List?> imageBytes(String contributionId, {int size = 256}) =>
      _client.getBytes(
        '/api/collab-image',
        query: {'id': contributionId, 'size': size},
      );

  /// Uploads one already-compressed JPEG.
  Future<CollabUploadResult> upload(
    String shareId,
    Uint8List jpeg, {
    required String fileName,
    String type = 'tile',
  }) async {
    final form = FormData.fromMap({
      'type': type,
      'file': MultipartFile.fromBytes(
        jpeg,
        filename: fileName,
        contentType: DioMediaType('image', 'jpeg'),
      ),
    });
    final res = await _client.post<dynamic>(
      '${_p(shareId)}/upload',
      body: form,
      sendTimeout: const Duration(seconds: 60),
    );
    if (res.isOk && res.data is Map) {
      return CollabUploadResult(
        CollabUploadOutcome.ok,
        item: CollabItem.fromJson(
          (res.data as Map).cast<String, dynamic>()
            ..putIfAbsent('mine', () => true),
        ),
      );
    }
    if (res.status == 409 && (res.error == 'full')) {
      return const CollabUploadResult(CollabUploadOutcome.full);
    }
    return CollabUploadResult(CollabUploadOutcome.failed, error: res.error);
  }

  Future<bool> deleteContribution(String shareId, String contributionId) async {
    final res = await _client.delete<dynamic>(
      '${_p(shareId)}/contribution/${Uri.encodeComponent(contributionId)}',
    );
    return res.isOk;
  }

  /// Saves (or with null clears) a photo's crop, as fractions of the photo. Square
  /// crops go in the bare-id slot the studio's Square mode reads.
  Future<bool> setCrop(
    String shareId,
    String tileKey,
    Map<String, dynamic>? crop,
  ) async {
    final res = await _client.post<dynamic>(
      '${_p(shareId)}/crop',
      body: {'tileId': tileKey, 'crop': crop},
    );
    return res.isOk;
  }

  Future<bool> selectBase(String shareId, String contributionId) async {
    final res = await _client.post<dynamic>(
      '${_p(shareId)}/select-base',
      body: {'contributionId': contributionId},
    );
    return res.isOk;
  }

  /// Deletes the whole space and its project (organiser only).
  Future<bool> deleteSpace(String shareId) async {
    final res = await _client.delete<dynamic>(_p(shareId));
    return res.isOk;
  }

  // ── Live group mosaic ──────────────────────────────────────────────────────

  Future<ApiResult<Map<String, dynamic>>> liveState(String shareId, {int? v}) =>
      _client.get<Map<String, dynamic>>(
        '${_p(shareId)}/live',
        query: v == null ? null : {'v': v},
      );

  /// Sets the live grid up (or changes its size/shape). The server answers 202 while
  /// it is still measuring the photos — call again until it doesn't.
  Future<ApiResult<Map<String, dynamic>>> liveSetup(
    String shareId, {
    required int target,
    required String mode,
  }) => _client.post<Map<String, dynamic>>(
    '${_p(shareId)}/live',
    body: {'target': target, 'mode': mode},
    receiveTimeout: const Duration(seconds: 120),
  );

  Future<ApiResult<Map<String, dynamic>>> liveRearrange(String shareId) =>
      _client.post<Map<String, dynamic>>(
        '${_p(shareId)}/live/rearrange',
        receiveTimeout: const Duration(seconds: 120),
      );

  Future<ApiResult<Map<String, dynamic>>> liveOverlay(
    String shareId, {
    double? strength,
    bool? blur,
    double? saturation,
    double? recolor,
  }) => _client.post<Map<String, dynamic>>(
    '${_p(shareId)}/live/overlay',
    body: {
      'strength': ?strength,
      'blur': ?blur,
      'saturation': ?saturation,
      'recolor': ?recolor,
    },
  );

  /// One sprite sheet: up to 48 placed photos, each cut to [w]×[h], 8 per row.
  /// Returns the JPEG bytes and the ids the server could not serve.
  Future<({Uint8List bytes, Set<String> missing})?> liveSprite(
    String shareId,
    List<String> ids, {
    required int w,
    required int h,
    int rev = 0,
  }) async {
    try {
      final res = await _client.raw.get<List<int>>(
        '${_p(shareId)}/live/sprite',
        queryParameters: {
          'ids': ids.join(','),
          'w': w,
          'h': h,
          if (rev > 0) 'r': rev,
        },
        options: Options(responseType: ResponseType.bytes),
      );
      if ((res.statusCode ?? 0) != 200 || res.data == null) return null;
      final miss = res.headers.value('x-sprite-missing') ?? '';
      return (
        bytes: Uint8List.fromList(res.data!),
        missing: miss.split(',').where((s) => s.isNotEmpty).toSet(),
      );
    } on DioException {
      return null;
    }
  }

  /// The live push stream (Server-Sent Events) as raw response lines.
  Future<Stream<List<int>>?> liveStream(
    String shareId,
    CancelToken cancel,
  ) async {
    try {
      final res = await _client.raw.get<ResponseBody>(
        '${_p(shareId)}/live/stream',
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(minutes: 6),
          headers: {'Accept': 'text/event-stream'},
        ),
      );
      if ((res.statusCode ?? 0) != 200 || res.data == null) return null;
      return res.data!.stream;
    } on DioException {
      return null;
    }
  }

  /// The grid + `[cell, blobUrl]` the live mosaic placed (for Finish & export).
  Future<ApiResult<Map<String, dynamic>>> liveLayout(String projectId) =>
      _client.get<Map<String, dynamic>>(
        '/api/projects/${Uri.encodeComponent(projectId)}/live-layout',
      );
}
