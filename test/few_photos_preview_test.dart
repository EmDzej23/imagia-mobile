import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/mosaic/mosaic_engine.dart';
import 'package:imagia_mobile/mosaic/shared.dart';
import 'package:imagia_mobile/mosaic/types.dart';

/// "Couldn't build the preview" with 4–30 photos (live until 2026-11-25): the optimal
/// placement pass read pred[-1] and the whole plan failed. Small libraries, every mode.
Future<Uint8List> _photo(math.Random r, int w, int h) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  Color col() => Color.fromARGB(255, r.nextInt(256), r.nextInt(256), r.nextInt(256));
  c.drawRect(Rect.fromLTWH(0, 0, w * 1.0, h * 1.0), Paint()..color = col());
  for (var i = 0; i < 14; i++) {
    c.drawCircle(Offset(r.nextDouble() * w, r.nextDouble() * h), w * (0.05 + 0.3 * r.nextDouble()), Paint()..color = col());
  }
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a preview is built with few photos, in every mode', () async {
    final r = math.Random(4);
    final base = await _photo(r, 400, 480);
    final all = <TileDescriptor>[];
    const sizes = [(120, 120), (120, 90), (90, 120), (120, 80)];
    for (var i = 0; i < 30; i++) {
      final (w, h) = sizes[i % 4];
      all.add(await analyzeTile('photo-$i', 'photo-$i.jpg', await _photo(r, w, h)));
    }
    for (final n in [1, 2, 4, 7, 8, 9, 10, 11, 12, 15, 20, 30]) {
      for (final mode in ['square', 'original', 'blocks', 'portrait', 'landscape', 'hexagon', 'rhombille']) {
        for (final density in [20.0, 40.0, 60.0, 90.0]) {
          for (final uses in [0, 8]) {
            final plan = await buildMosaicPlan(
              baseBytes: base,
              tiles: all.sublist(0, n),
              rawSettings: defaultSettings().copyWith(mosaicMode: mode, density: density, maxTileUses: uses),
              isMobile: true,
              useIsolate: false,
            );
            expect(plan.placements, isNotEmpty, reason: '$n photos, $mode, $density, max $uses');
          }
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
