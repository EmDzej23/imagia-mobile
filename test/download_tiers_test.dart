import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/mosaic/download_tiers.dart';

/// Pins the tier ladder to foto-mozaik/lib/download-tiers.ts — the server enforces
/// those sizes, so the paywall must show exactly the same ones.
void main() {
  test('sizes per family match the server', () {
    expect(tierLongSide(DownloadTier.social, TierFamily.photo, 22000), 3000);
    expect(tierLongSide(DownloadTier.hd, TierFamily.photo, 22000), 8000);
    expect(tierLongSide(DownloadTier.ultra, TierFamily.photo, 22000), 22000);
    expect(tierLongSide(DownloadTier.hd, TierFamily.wordart, 10000), 10000);
    expect(tierLongSide(DownloadTier.hd, TierFamily.ancient, 10000), 8000);
    expect(tierLongSide(DownloadTier.hd, TierFamily.collage, 6000), 6000); // never above full
  });

  test('product ids map back to tiers; Ultra is the original single product', () {
    expect(DownloadTier.ultra.productId, 'com.imagiastore.studio.tokens.single');
    for (final t in DownloadTier.values) {
      expect(tierOfProduct(t.productId), t);
    }
    expect(tierOfProduct('com.imagiastore.studio.tokens.pack5'), isNull);
  });

  test('mode families', () {
    expect(tierFamily('wordart'), TierFamily.wordart);
    expect(tierFamily('collage'), TierFamily.collage);
    expect(tierFamily('ancient-curved'), TierFamily.ancient);
    expect(tierFamily('square'), TierFamily.photo);
  });

  test('size fits the aspect like the export', () {
    expect(sizeForLong(3000, 2 / 3), const Size(2000, 3000));
    expect(printCmRange(8000), '80\u2060–\u2060100'); // 250–200 dpi
    expect(printCmRange(22000), '220\u2060–\u2060270');
  });
}
