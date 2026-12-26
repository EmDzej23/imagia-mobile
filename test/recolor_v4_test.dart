import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/mosaic/recolor_v4.dart';

/// Recolour v4 parity with the web (foto-mozaik lib/mosaic/recolor-v4.ts — the same code
/// the export server runs). Fixture: foto-mozaik scripts/recolor-v4-fixture-gen.ts.
/// Dart has no cube root of its own and its exp may round the last bit differently, so
/// a value may be off by 1 level now and then — never more, and rarely.
void main() {
  final fx = jsonDecode(File('test/fixtures/recolor_v4.json').readAsStringSync())
      as Map<String, dynamic>;
  final cases = (fx['cases'] as List).cast<Map<String, dynamic>>();

  test('recolorCellV4 matches the web within 1 level', () {
    var total = 0, off = 0, maxDiff = 0;
    for (final c in cases) {
      final w = c['w'] as int, h = c['h'] as int, ch = c['channels'] as int;
      final data = base64Decode(c['input'] as String);
      final want = base64Decode(c['output'] as String);
      final cell = c['cell'] as Map<String, dynamic>;
      recolorCellV4(
        data, w, ch, 0, 0, 0, w, h,
        (cell['x'] as num).toDouble(), (cell['y'] as num).toDouble(),
        (cell['w'] as num).toDouble(), (cell['h'] as num).toDouble(),
        (c['region'] as List).map((v) => (v as num).toDouble()).toList(),
        (c['photo'] as List?)?.map((v) => (v as num).toDouble()).toList(),
        (c['strength'] as num).toDouble(),
        (c['shading'] as num).toDouble(),
      );
      for (var i = 0; i < data.length; i++) {
        final d = (data[i] - want[i]).abs();
        total++;
        if (d > 0) off++;
        if (d > maxDiff) maxDiff = d;
      }
    }
    // ignore: avoid_print
    print('recolor v4 parity: $off of $total values differ, max $maxDiff');
    expect(maxDiff, lessThanOrEqualTo(1));
    expect(off / total, lessThan(0.005));
  });
}
