import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/wordart/parse_texts.dart';
import 'package:imagia_mobile/wordart/starter_words.dart';
import 'package:imagia_mobile/wordart/wordart_renderer.dart';

/// The studio skips packing when only colour settings change and recolours the
/// last layout instead. That is only allowed because it gives EXACTLY what a fresh
/// pack gives — this pins it: same words, same places, same colours.
void main() {
  testWidgets('recolouring equals packing for colour-only changes',
      (tester) async {
    await tester.runAsync(() async {
      for (final w in ['Black', 'ExtraBold']) {
        final l = FontLoader('Inter')
          ..addFont(Future.value(ByteData.sublistView(
              File('assets/fonts/Inter-$w.ttf').readAsBytesSync())));
        await l.load();
      }
      final codec = await ui.instantiateImageCodec(
          File('test/design/fixtures/p1.jpg').readAsBytesSync());
      final src =
          (await wordArtSourceFromImage((await codec.getNextFrame()).image))!;
      final phrases = usablePhrases(parseTextPhrases(exampleWordsText));
      WordArtParams params({
        double sat = 1,
        double bright = 1,
        bool trueColor = false,
        String? titleColor,
      }) =>
          WordArtParams(
            phrases: phrases,
            density: 43,
            coverage: 1,
            caption: 'Ana & Marko',
            captionColor: titleColor,
            saturate: sat,
            brightness: bright,
            trueColor: trueColor,
          );

      final base = await buildWordArtFromSource(src, params());
      for (final next in [
        params(sat: 1.5, bright: 0.8),
        params(trueColor: true),
        params(titleColor: '#ff3366'),
        params(sat: 1.2, titleColor: '#123456'),
      ]) {
        expect(wordArtLayoutKey(next), wordArtLayoutKey(params()));
        final recoloured = recolorWordArt(base, next)!;
        final packed = await buildWordArtFromSource(src, next);
        expect(recoloured.placements.length, packed.placements.length);
        expect(recoloured.ground, packed.ground);
        for (var i = 0; i < packed.placements.length; i++) {
          final a = recoloured.placements[i], b = packed.placements[i];
          expect(a.cx, b.cx);
          expect(a.cy, b.cy);
          expect(a.size, b.size);
          expect(a.lines, b.lines);
          expect(a.color, b.color, reason: 'placement $i');
        }
      }
    });
  });
}
