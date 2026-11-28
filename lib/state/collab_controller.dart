import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';

import '../api/collab_api.dart';
import 'auth_controller.dart';

final collabApiProvider = Provider(
  (ref) => CollabApi(ref.watch(apiClientProvider)),
);

/// The user's own spaces (the gallery's "Group mosaics" list).
final collabSpacesProvider =
    FutureProvider.autoDispose<List<CollabSpaceSummary>>((ref) async {
      final res = await ref.watch(collabApiProvider).list();
      if (!res.isOk) throw Exception(res.error ?? 'Could not load');
      return res.data ?? const [];
    });

/// Group mosaics the user was invited to by email (gallery + Group mosaics list).
/// Quietly empty when it can't load — an invite list is never worth an error screen.
final myCollabInvitesProvider = FutureProvider.autoDispose<List<CollabInvite>>((
  ref,
) async {
  final res = await ref.watch(collabApiProvider).myInvites();
  return res.isOk ? (res.data ?? const []) : const [];
});

/// The organiser's invites for one space.
final spaceInvitesProvider = FutureProvider.autoDispose
    .family<List<SpaceInvite>, String>((ref, shareId) async {
      final res = await ref.watch(collabApiProvider).spaceInvites(shareId);
      return res.isOk ? (res.data ?? const []) : const [];
    });

/// What one viewer sees of a space. Refreshed on open, pull-to-refresh, after own
/// changes, and when a push about it arrives — never on a timer.
final collabStateProvider = FutureProvider.autoDispose.family<CollabState, String>((
  ref,
  shareId,
) async {
  final res = await ref.watch(collabApiProvider).state(shareId);
  if (!res.isOk || res.data == null) {
    throw CollabLoadError(res.error ?? 'Could not load', res.status);
  }
  final st = res.data!;
  // A server from before name/kind/projectId were added: the organiser's own list
  // has them (without the project, "Build the mosaic" has nothing to open).
  if (st.isOrganiser &&
      (st.name == null || st.kind == null || st.projectId == null)) {
    final list = await ref.read(collabApiProvider).list();
    for (final s in list.data ?? const <CollabSpaceSummary>[]) {
      if (s.shareId == shareId) return st.withSummary(s);
    }
  }
  return st;
});

class CollabLoadError implements Exception {
  const CollabLoadError(this.message, this.status);
  final String message;
  final int status;
  @override
  String toString() => message;
}

/// Small in-memory cache of collab photo thumbnails (access-checked bytes).
final collabThumbProvider = FutureProvider.autoDispose.family<Uint8List?, String>((
  ref,
  contributionId,
) async {
  final link = ref.keepAlive();
  // Keep a thumbnail a little after it scrolls away, so scrolling back is instant.
  Timer? t;
  ref.onCancel(() => t = Timer(const Duration(minutes: 2), link.close));
  ref.onResume(() => t?.cancel());
  ref.onDispose(() => t?.cancel());
  return ref.read(collabApiProvider).imageBytes(contributionId, size: 256);
});

/// Upload progress for one space.
class CollabUploadState {
  const CollabUploadState({
    this.running = false,
    this.total = 0,
    this.done = 0,
    this.failed = 0,
    this.full = false,
    this.lastBatch = 0,
    this.error,
  });

  final bool running;
  final int total, done, failed;

  /// A live mosaic said it has no free spot left (the rest of the batch stopped).
  final bool full;

  /// Photos the last finished batch added (the thank-you state).
  final int lastBatch;
  final String? error;

  double get progress => total == 0 ? 0 : (done + failed) / total;
}

/// Picks, compresses and uploads photos to a space — the app's version of the web's
/// collab upload queue (collab-client.ts): longest side 1024 (tiles) / 1500 (main
/// picture), JPEG, a few in parallel, one retry, and a live mosaic's "full" stops it.
class CollabUploader extends Notifier<CollabUploadState> {
  CollabUploader(this.shareId);
  final String shareId;

  final _picker = ImagePicker();
  static const _parallel = 3;

  @override
  CollabUploadState build() => const CollabUploadState();

  /// Opens the gallery (multi-select) and uploads what was picked. Returns how many
  /// landed.
  Future<int> pickAndUpload() async {
    if (state.running) return 0;
    final List<XFile> files;
    try {
      files = await _picker.pickMultiImage();
    } catch (e) {
      state = CollabUploadState(error: 'Could not open your photos: $e');
      return 0;
    }
    if (files.isEmpty) return 0;
    return _run(files, type: 'tile');
  }

  /// One photo as the space's main picture (live mosaics need one).
  /// The last photo this uploader added (its contribution id).
  String? lastUploadedId;

  /// Picks one photo and adds it as a main picture. When [select], it also becomes the
  /// space's main picture (the server only auto-selects the FIRST one).
  Future<bool> pickAndUploadBase({bool select = false}) async {
    if (state.running) return false;
    final XFile? file;
    try {
      file = await _picker.pickImage(source: ImageSource.gallery);
    } catch (e) {
      state = CollabUploadState(error: 'Could not open your photos: $e');
      return false;
    }
    if (file == null) return false;
    lastUploadedId = null;
    final ok = await _run([file], type: 'base') > 0;
    final id = lastUploadedId;
    if (ok && select && id != null) {
      await ref.read(collabApiProvider).selectBase(shareId, id);
      ref.invalidate(collabStateProvider(shareId));
    }
    return ok;
  }

  /// A cropped main picture (bytes in memory) → a new base, selected.
  Future<bool> uploadBaseBytes(Uint8List bytes, String fileName) async {
    if (state.running) return false;
    state = const CollabUploadState(running: true, total: 1);
    final api = ref.read(collabApiProvider);
    CollabUploadResult res;
    try {
      final jpeg = await _compress(bytes, 1500, 92);
      res = await api.upload(
        shareId,
        jpeg,
        fileName: _jpgName(fileName, 0),
        type: 'base',
      );
    } catch (e) {
      res = CollabUploadResult(CollabUploadOutcome.failed, error: '$e');
    }
    final ok = res.outcome == CollabUploadOutcome.ok;
    final id = res.item?.id;
    if (ok && id != null) await api.selectBase(shareId, id);
    state = CollabUploadState(
      total: 1,
      done: ok ? 1 : 0,
      failed: ok ? 0 : 1,
      error: ok ? null : (res.error ?? 'Could not save the crop.'),
    );
    ref.invalidate(collabStateProvider(shareId));
    return ok;
  }

  Future<int> _run(List<XFile> files, {required String type}) async {
    final api = ref.read(collabApiProvider);
    state = CollabUploadState(running: true, total: files.length);
    var next = 0, done = 0, failed = 0;
    var full = false;
    String? firstError;

    Future<void> worker() async {
      while (!full) {
        final i = next++;
        if (i >= files.length) return;
        final f = files[i];
        CollabUploadResult? res;
        try {
          final raw = await f.readAsBytes();
          final jpeg = await _compress(
            raw,
            type == 'base' ? 1500 : 1024,
            type == 'base' ? 92 : 85,
          );
          if (jpeg.isEmpty) throw Exception('Unreadable photo');
          final name = _jpgName(f.name, i);
          for (var attempt = 0; attempt < 2; attempt++) {
            res = await api.upload(shareId, jpeg, fileName: name, type: type);
            if (res.outcome != CollabUploadOutcome.failed) break;
          }
        } catch (e) {
          res = CollabUploadResult(CollabUploadOutcome.failed, error: '$e');
        }
        switch (res?.outcome) {
          case CollabUploadOutcome.ok:
            done++;
            lastUploadedId = res?.item?.id ?? lastUploadedId;
          case CollabUploadOutcome.full:
            full = true;
          default:
            failed++;
            firstError ??= res?.error;
        }
        state = CollabUploadState(
          running: true,
          total: files.length,
          done: done,
          failed: failed,
          full: full,
        );
      }
    }

    await Future.wait([for (var k = 0; k < _parallel; k++) worker()]);
    state = CollabUploadState(
      total: files.length,
      done: done,
      failed: failed,
      full: full,
      lastBatch: done,
      error: failed > 0
          ? (firstError ?? 'Some photos could not be added.')
          : null,
    );
    ref.invalidate(collabStateProvider(shareId));
    ref.invalidate(collabSpacesProvider);
    return done;
  }

  void dismiss() => state = const CollabUploadState();

  // flutter_image_compress isn't safe concurrently — one at a time.
  static Future<void> _lock = Future<void>.value();

  static Future<Uint8List> _compress(Uint8List bytes, int long, int quality) {
    final result = _lock.then((_) async {
      // Small photos go as they are (the web does the same under ~400 KB) — unless
      // they aren't JPEG (HEIC etc.), which the server can't always read.
      final isJpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
      if (isJpeg && bytes.length <= 400 * 1024) return bytes;
      return FlutterImageCompress.compressWithList(
        bytes,
        minWidth: long,
        minHeight: long,
        quality: quality,
        format: CompressFormat.jpeg,
      );
    });
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  static String _jpgName(String name, int i) {
    final base = name.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
    final safe = base.replaceAll(RegExp(r'[^A-Za-z0-9 _.-]'), '').trim();
    return '${safe.isEmpty ? 'photo-$i' : safe}.jpg';
  }
}

final collabUploaderProvider =
    NotifierProvider.family<CollabUploader, CollabUploadState, String>(
      CollabUploader.new,
    );
