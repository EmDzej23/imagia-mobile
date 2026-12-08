// Design review renders, part 4 (print order steps) — see render_helpers.dart.
@Tags(['design'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/api/print_api.dart';
import 'package:imagia_mobile/print/print_catalog.dart';
import 'package:imagia_mobile/print/print_order_draft.dart';
import 'package:imagia_mobile/screens/print/order_review_screen.dart';
import 'package:imagia_mobile/screens/print/shipping_address_screen.dart';
import 'package:imagia_mobile/theme/app_theme.dart';

import 'render_helpers.dart';

void main() {
  setUpAll(loadDesignFonts);

  Future<ui.Image> art(WidgetTester t) async => (await t.runAsync(() async {
        final codec = await ui.instantiateImageCodec(File('test/design/fixtures/p2.jpg').readAsBytesSync());
        return (await codec.getNextFrame()).image;
      }))!;

  Future<void> shoot(WidgetTester t, String name, Widget home) async {
    phoneSize(t);
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.current, home: home),
    ));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
    await t.pump(const Duration(seconds: 30));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  PrintOrderDraft draft(ui.Image img) => PrintOrderDraft(
        type: PrintType.framedPrint,
        orientation: PrintOrientation.portrait,
        mosaic: img,
        cropSrc: Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        priceEur: 79,
      );

  testWidgets('shipping', (t) async => shoot(t, 'print_shipping', ShippingAddressScreen(draft: draft(await art(t)))));
  testWidgets('review', (t) async => shoot(
      t,
      'print_review',
      OrderReviewScreen(
        draft: draft(await art(t)),
        recipient: PrintRecipient(name: 'Ana Petrović', email: 'ana@example.com', address1: 'Knez Mihailova 1', city: 'Beograd', countryCode: 'RS', zip: '11000'),
      )));
}
