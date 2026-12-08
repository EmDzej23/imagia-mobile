import 'dart:math' as math;
import 'dart:ui' show Size;

/// Download tiers — the mirror of foto-mozaik/lib/download-tiers.ts. The SERVER enforces
/// the size (it caps the render and spends that tier's credit); the paywall shows the
/// exact size before anyone pays.
///
///   Social €4.99 · HD €9.99 · Ultra HD €17.99 (= the original single download)
///
/// `tokenBalance` stays the Ultra count (every pre-tier token is one); the server's
/// `tierBalances` adds HD and Social.
enum DownloadTier { social, hd, ultra }

extension DownloadTierX on DownloadTier {
  /// The value the server reads (`tier` in the render requests).
  String get wire => name;

  String get label => switch (this) {
    DownloadTier.social => 'Social',
    DownloadTier.hd => 'HD',
    DownloadTier.ultra => 'Ultra HD',
  };

  /// The store product (same id on the App Store and Google Play). Ultra is the
  /// original single-token product, so old purchases and old builds line up.
  String get productId => switch (this) {
    DownloadTier.social => 'com.imagiastore.studio.tokens.social',
    DownloadTier.hd => 'com.imagiastore.studio.tokens.hd',
    DownloadTier.ultra => 'com.imagiastore.studio.tokens.single',
  };

  /// Shown only until the store's own (localized) price has loaded.
  String get fallbackPrice => switch (this) {
    DownloadTier.social => '€4.99',
    DownloadTier.hd => '€9.99',
    DownloadTier.ultra => '€17.99',
  };
}

DownloadTier? tierOfProduct(String productId) {
  for (final t in DownloadTier.values) {
    if (t.productId == productId) return t;
  }
  return null;
}

/// Which size ladder a mode uses.
enum TierFamily { photo, collage, wordart, ancient }

TierFamily tierFamily(String mode) => switch (mode) {
  'wordart' => TierFamily.wordart,
  'collage' => TierFamily.collage,
  'ancient' || 'ancient-curved' || 'dice' || 'dice-3d' => TierFamily.ancient,
  _ => TierFamily.photo,
};

const Map<TierFamily, ({int social, int hd})> _tierLong = {
  TierFamily.photo: (social: 3000, hd: 8000),
  TierFamily.collage: (social: 3000, hd: 8000),
  TierFamily.wordart: (social: 3000, hd: 10000),
  TierFamily.ancient: (social: 3000, hd: 8000),
};

/// The long side of a tier's file; [fullLong] is what Ultra gets for the mode.
int tierLongSide(DownloadTier tier, TierFamily family, int fullLong) {
  final l = _tierLong[family]!;
  return switch (tier) {
    DownloadTier.ultra => fullLong,
    DownloadTier.hd => math.min(l.hd, fullLong),
    DownloadTier.social => math.min(l.social, fullLong),
  };
}

/// A long side fitted to an aspect ratio (w/h) — the same rounding as the export.
Size sizeForLong(int long, double aspect) => aspect >= 1
    ? Size(long.toDouble(), math.max(1, (long / aspect).roundToDouble()))
    : Size(math.max(1, (long * aspect).roundToDouble()), long.toDouble());

/// The print size a file stays sharp at — 250 to 200 dpi — as "80–100", each end
/// rounded down to 10 cm. Same as the web popup.
String printCmRange(double longPx) {
  int at(int dpi) => math.max(10, ((longPx / dpi) * 2.54 / 10).floor() * 10);
  final lo = at(250), hi = at(200);
  // Word joiners: "100–120" never breaks at the dash.
  return lo == hi ? '$lo' : '$lo\u2060–\u2060$hi';
}

/// The biggest print a file stays sharp at (200 dpi), rounded down to 10 cm — the
/// popup's Ultra HD line. Same as the web popup.
int printCmAt200(double longPx) => math.max(10, ((longPx / 200) * 2.54 / 10).floor() * 10);
