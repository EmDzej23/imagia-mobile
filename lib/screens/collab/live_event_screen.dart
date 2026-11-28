import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../api/collab_api.dart';
import '../../collab/live_mosaic_controller.dart';
import '../../collab/live_mosaic_view.dart';
import '../../state/collab_controller.dart';

/// The live mosaic full-screen, for a phone or tablet propped up at the event (the
/// app's version of the web's `/collab/<id>/live`): the mosaic filling in, the name and
/// counter, a QR code guests scan to add photos (until it's full), and a short toast
/// per arrival. Keeps the screen on; tap to show the close button.
class LiveEventScreen extends ConsumerStatefulWidget {
  const LiveEventScreen({super.key, required this.shareId, required this.name});
  final String shareId, name;

  @override
  ConsumerState<LiveEventScreen> createState() => _LiveEventScreenState();
}

class _LiveEventScreenState extends ConsumerState<LiveEventScreen> {
  late final LiveMosaicController _c = LiveMosaicController(
    ref.read(collabApiProvider),
    widget.shareId,
  );
  final List<_Toast> _toasts = [];
  bool _chrome = true;
  Timer? _hideChrome;
  int _toastSeq = 0;

  @override
  void initState() {
    super.initState();
    _c.onArrival = _arrived;
    _c.addListener(_onChange);
    unawaited(_c.start());
    unawaited(WakelockPlus.enable().catchError((_) {}));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _scheduleHide();
  }

  @override
  void dispose() {
    _hideChrome?.cancel();
    _c.removeListener(_onChange);
    _c.dispose();
    unawaited(WakelockPlus.disable().catchError((_) {}));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  void _scheduleHide() {
    _hideChrome?.cancel();
    _hideChrome = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _chrome = false);
    });
  }

  /// "Ana added 3 photos": arrivals from the same person within a few seconds merge.
  void _arrived(String name) {
    final now = DateTime.now();
    final last = _toasts.isEmpty ? null : _toasts.last;
    if (last != null &&
        last.name == name &&
        now.difference(last.at).inSeconds < 6) {
      last.count++;
      last.at = now;
    } else {
      _toasts.add(_Toast(++_toastSeq, name, now));
      if (_toasts.length > 3) _toasts.removeAt(0);
    }
    Timer(const Duration(seconds: 6), () {
      if (!mounted) return;
      setState(
        () => _toasts.removeWhere(
          (t) => DateTime.now().difference(t.at) >= const Duration(seconds: 6),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _c.config;
    final full = cfg != null && _c.placed >= cfg.spots;
    final short = MediaQuery.sizeOf(context).shortestSide;
    final qr = (short * 0.26).clamp(96.0, 220.0);
    return Scaffold(
      backgroundColor: const Color(0xFF06080E),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _chrome = true);
          _scheduleHide();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            LiveMosaicView(controller: _c, interactive: false),
            // Name + counter.
            Positioned(
              left: 20,
              top: 16 + MediaQuery.paddingOf(context).top,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.6,
                ),
                child: _Glass(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.name.isNotEmpty)
                        Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Text(
                        cfg == null
                            ? 'Starting…'
                            : '${_c.placed} of ${cfg.spots} photos · ${_c.contributors} '
                                  '${_c.contributors == 1 ? 'person' : 'people'}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // QR (or "Complete").
            Positioned(
              right: 20,
              bottom: 20 + MediaQuery.paddingOf(context).bottom,
              child: full
                  ? const _Glass(
                      child: Text(
                        'Complete! 🎉',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  : Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          QrImageView(
                            data: collabShareUrl(widget.shareId),
                            size: qr,
                            padding: EdgeInsets.zero,
                            backgroundColor: Colors.white,
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Scan to add your photo',
                            style: TextStyle(
                              color: Color(0xFF111111),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          // The link itself, tap to copy (to paste in a chat or
                          // on a slide).
                          SizedBox(
                            width: qr,
                            child: _CopyLink(
                              url: collabShareUrl(widget.shareId),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            // Arrivals.
            Positioned(
              left: 20,
              bottom: 20 + MediaQuery.paddingOf(context).bottom,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final t in _toasts)
                    Padding(
                      key: ValueKey(t.id),
                      padding: const EdgeInsets.only(top: 8),
                      child: _Glass(
                        child: Text(
                          '${t.name} added ${t.count} photo${t.count == 1 ? '' : 's'}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_chrome)
              Positioned(
                right: 12,
                top: 8 + MediaQuery.paddingOf(context).top,
                child: IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white),
                  tooltip: 'Close',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Toast {
  _Toast(this.id, this.name, this.at);
  final int id;
  final String name;
  DateTime at;
  int count = 1;
}

class _Glass extends StatelessWidget {
  const _Glass({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xB3000000),
      borderRadius: BorderRadius.circular(12),
    ),
    child: child,
  );
}

/// The space's link under the QR code; a tap copies it ("Copied ✓" for a moment).
class _CopyLink extends StatefulWidget {
  const _CopyLink({required this.url});
  final String url;

  @override
  State<_CopyLink> createState() => _CopyLinkState();
}

class _CopyLinkState extends State<_CopyLink> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.url.replaceFirst(RegExp(r'^https?://'), '');
    return Material(
      color: const Color(0xFFF1F2F4),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: _copy,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _copied ? 'Link copied ✓' : shown,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _copied
                        ? const Color(0xFF1B7A3A)
                        : const Color(0xFF333333),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                _copied ? Icons.check : Icons.copy_rounded,
                size: 16,
                color: _copied
                    ? const Color(0xFF1B7A3A)
                    : const Color(0xFF333333),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
