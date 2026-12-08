// Design review renders — see render_helpers.dart. Not a behaviour test.
@Tags(['design'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/screens/auth/sign_in_screen.dart';
import 'package:imagia_mobile/screens/create/source_picker_screen.dart';
import 'package:imagia_mobile/screens/create/studio_screen.dart';
import 'package:imagia_mobile/screens/gallery/gallery_screen.dart';
import 'package:imagia_mobile/screens/account/account_screen.dart';
import 'package:imagia_mobile/screens/create/tile_library_screen.dart';
import 'package:imagia_mobile/screens/onboarding/onboarding_screen.dart';
import 'package:imagia_mobile/theme/app_theme.dart';

import 'render_helpers.dart';

Future<void> shoot(
  WidgetTester tester,
  String name,
  Widget screen, {
  bool small = false,
}) async {
  small ? smallPhoneSize(tester) : phoneSize(tester);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.current,
        home: screen,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
  // Let screens' debounce/poll timers run out after unmounting.
  await tester.pump(const Duration(seconds: 30));
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  setUpAll(loadDesignFonts);
  testWidgets(
    'source picker',
    (t) => shoot(t, 'source_picker', const SourcePickerScreen()),
  );
  testWidgets(
    'tile library',
    (t) => shoot(t, 'tile_library', const TileLibraryScreen()),
  );
  testWidgets('sign in', (t) => shoot(t, 'sign_in', const SignInScreen()));
  testWidgets(
    'onboarding',
    (t) => shoot(t, 'onboarding', const OnboardingScreen()),
  );
  testWidgets('studio', (t) => shoot(t, 'studio', const StudioScreen()));
  testWidgets('gallery', (t) => shoot(t, 'gallery', const GalleryScreen()));
  testWidgets('account', (t) => shoot(t, 'account', const AccountScreen()));
  testWidgets(
    'source picker SE',
    (t) =>
        shoot(t, 'se_source_picker', const SourcePickerScreen(), small: true),
  );
  testWidgets(
    'tile library SE',
    (t) => shoot(t, 'se_tile_library', const TileLibraryScreen(), small: true),
  );
  testWidgets(
    'sign in SE',
    (t) => shoot(t, 'se_sign_in', const SignInScreen(), small: true),
  );
}
