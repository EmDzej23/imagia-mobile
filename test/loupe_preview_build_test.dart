import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/screens/create/loupe_preview.dart';

/// Regression: the widget used to ask its own element for `context.size` to decide
/// what to render, and it did so from `didUpdateWidget` — which runs during build.
/// Flutter throws "Cannot get size during build" there, and it fired on device the
/// moment a pinch coincided with a rebuild.
///
/// The size now comes from the LayoutBuilder, so there is no timing dependency left.
/// These tests fail loudly (an unhandled exception fails the test) if it comes back.
Future<ui.Image> _solid(int w, int h, Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()))
      .drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = c);
  return rec.endRecording().toImage(w, h);
}

void main() {
  testWidgets('rebuilding with a new image does not read size during build',
      (tester) async {
    final a = await _solid(120, 80, const Color(0xFF203040));
    final b = await _solid(120, 80, const Color(0xFF405060));

    Widget host(ui.Image img) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 200,
              child: LoupePreviewImage(
                image: img,
                cropRenderer: (crop, outW, outH) =>
                    _solid(outW, outH, const Color(0xFF708090)),
              ),
            ),
          ),
        );

    await tester.pumpWidget(host(a));
    // The swap is what used to throw: a new image triggers didUpdateWidget, which
    // asked for the element's size mid-build.
    await tester.pumpWidget(host(b));
    await tester.pump(const Duration(milliseconds: 200)); // let the debounce fire
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('resizing the box does not read size during build', (tester) async {
    final img = await _solid(120, 80, const Color(0xFF203040));

    Widget host(double h) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: h,
              child: LoupePreviewImage(image: img),
            ),
          ),
        );

    // The studio's preview pane resizes continuously as the settings scroll, so a
    // changing box is the normal case, not an edge one.
    await tester.pumpWidget(host(200));
    await tester.pumpWidget(host(120));
    await tester.pumpWidget(host(60));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  group('zoom gestures', () {
    // 200×200 picture in a 200×200 box: fit scale 1, so box px = picture px at zoom 1.
    Future<ui.Rect> windowAfter(
      WidgetTester tester,
      Future<void> Function(Offset topLeft) gesture,
    ) async {
      final img = await _solid(200, 200, const Color(0xFF203040));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              height: 200,
              child: LoupePreviewImage(image: img),
            ),
          ),
        ),
      ));
      final at = tester.getTopLeft(find.byType(LoupePreviewImage));
      await gesture(at);
      await tester.pumpAndSettle();
      final st = tester.state(find.byType(LoupePreviewImage)) as dynamic;
      return st.debugWindow as ui.Rect;
    }

    testWidgets('pinch keeps the pinched spot under the fingers', (tester) async {
      final win = await windowAfter(tester, (o) async {
        // Fingers around (50,50), spreading from 20 px apart to 80 px apart.
        final a = await tester.startGesture(o + const Offset(40, 50));
        final b = await tester.startGesture(o + const Offset(60, 50));
        await tester.pump();
        for (var i = 1; i <= 10; i++) {
          await a.moveTo(o + Offset(40 - 3.0 * i, 50));
          await b.moveTo(o + Offset(60 + 3.0 * i, 50));
          await tester.pump();
        }
        await a.up();
        await b.up();
      });
      // Zoomed in, and picture point (50,50) is still at box (50,50).
      expect(win.width, lessThan(190));
      expect(win.left + 50 * win.width / 200, closeTo(50, 1.5));
      expect(win.top + 50 * win.height / 200, closeTo(50, 1.5));
    });

    testWidgets('double tap zooms in on the tapped spot, again zooms out',
        (tester) async {
      Future<void> doubleTap(WidgetTester t, Offset p) async {
        await t.tapAt(p);
        await t.pump(const Duration(milliseconds: 60));
        await t.tapAt(p);
        await t.pump(const Duration(milliseconds: 400));
      }

      final win = await windowAfter(
          tester, (o) => doubleTap(tester, o + const Offset(30, 40)));
      expect(win.width, closeTo(200 / 3, 1));
      // Tapped picture point (30,40) is still under the finger.
      expect(win.left + 30 / 3, closeTo(30, 1));
      expect(win.top + 40 / 3, closeTo(40, 1));

      final at = tester.getTopLeft(find.byType(LoupePreviewImage));
      await doubleTap(tester, at + const Offset(100, 100));
      await tester.pumpAndSettle();
      final st = tester.state(find.byType(LoupePreviewImage)) as dynamic;
      expect((st.debugWindow as ui.Rect).width, closeTo(200, 0.5));
    });
  });
}
