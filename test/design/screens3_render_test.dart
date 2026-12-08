// Design review renders, part 3 (remaining screens) — see render_helpers.dart.
@Tags(['design'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/api/downloads_api.dart';
import 'package:imagia_mobile/api/print_api.dart';
import 'package:imagia_mobile/screens/auth/sign_up_screen.dart';
import 'package:imagia_mobile/screens/auth/verify_email_screen.dart';
import 'package:imagia_mobile/screens/collab/collab_qr_screen.dart';
import 'package:imagia_mobile/screens/downloads/downloads_screen.dart';
import 'package:imagia_mobile/screens/legal/help_screen.dart';
import 'package:imagia_mobile/screens/legal/legal_screen.dart';
import 'package:imagia_mobile/screens/print/my_orders_screen.dart';
import 'package:imagia_mobile/screens/splash_screen.dart';
import 'package:imagia_mobile/state/library_providers.dart';
import 'package:imagia_mobile/state/print_providers.dart';
import 'package:imagia_mobile/theme/app_theme.dart';

import 'render_helpers.dart';

Future<void> _shoot(WidgetTester t, String name, Widget home, {List overrides = const []}) async {
  phoneSize(t);
  await t.pumpWidget(ProviderScope(
    overrides: [...overrides],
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

void main() {
  setUpAll(loadDesignFonts);

  testWidgets('sign up', (t) => _shoot(t, 'sign_up', const SignUpScreen()));
  testWidgets('verify email', (t) => _shoot(t, 'verify_email', const VerifyEmailScreen(email: 'you@example.com', password: 'x')));
  testWidgets('splash', (t) => _shoot(t, 'splash', const SplashScreen()));
  testWidgets('help', (t) => _shoot(t, 'help', const HelpScreen()));
  testWidgets('privacy', (t) => _shoot(t, 'privacy', LegalScreen.privacy()));
  testWidgets('qr', (t) => _shoot(t, 'qr', const CollabQrScreen(shareId: 'abc123', name: "Anna's 40th")));
  testWidgets('downloads', (t) => _shoot(t, 'downloads', const DownloadsScreen(), overrides: [
        downloadsListProvider.overrideWith((ref) async => [
              DownloadRecord(id: '1', downloadToken: 't1', fileName: "anna-40th-mosaic.jpg", expiresAt: '2026-12-30T10:00:00Z', createdAt: '2026-12-06T10:00:00Z', fileSizeBytes: 18200000),
              DownloadRecord(id: '2', downloadToken: 't2', fileName: 'summer-in-split.jpg', expiresAt: '2026-12-20T10:00:00Z', createdAt: '2026-12-01T10:00:00Z', fileSizeBytes: 6400000),
              DownloadRecord(id: '3', downloadToken: 't3', fileName: 'dad-word-art.jpg', expiresAt: '2026-12-10T10:00:00Z', createdAt: '2026-11-20T10:00:00Z', fileSizeBytes: 9100000),
            ]),
      ]));
  testWidgets('downloads empty', (t) => _shoot(t, 'downloads_empty', const DownloadsScreen(), overrides: [
        downloadsListProvider.overrideWith((ref) async => <DownloadRecord>[]),
      ]));
  testWidgets('my orders', (t) => _shoot(t, 'my_orders', const MyOrdersScreen(), overrides: [
        printOrdersProvider.overrideWith((ref) async => [
              PrintOrderDto(id: 'o1', productName: 'Framed print 50×70 cm', status: 'in_production', totalFormatted: '€79.00', createdAt: '2026-12-05T10:00:00Z'),
              PrintOrderDto(id: 'o2', productName: 'Canvas 40×60 cm', status: 'shipped', totalFormatted: '€64.00', createdAt: '2026-11-21T10:00:00Z'),
            ]),
      ]));
}
