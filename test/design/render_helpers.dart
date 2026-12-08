// Design review renders (2026-12-08): draws real screens/widgets to PNGs on the host
// (no device, no app build) so layout and type can be judged by eye.
// Run: flutter test test/design --update-goldens  → PNGs in test/design/goldens/.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/theme/app_colors.dart';

/// Native plugins the screens touch on open (token storage, prefs): answered with
/// "nothing stored", so screens render their signed-out / first-run state.
void stubPlugins() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final ch in [
    'plugins.it_nomads.com/flutter_secure_storage',
    'plugins.flutter.io/shared_preferences',
    'plugins.flutter.io/path_provider',
  ]) {
    m.setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
  }
}

Future<void> loadDesignFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  stubPlugins();
  // `--dart-define=LIGHT=true`: render the light palette instead.
  if (const bool.fromEnvironment('LIGHT')) AppColors.use(AppPalette.light);
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(rootBundle.load(f));
    }
    await loader.load();
  }

  await family('Geist', [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold'])
      'assets/fonts/Geist-$w.ttf',
  ]);
  await family('Inter', [
    'assets/fonts/Inter-Regular.ttf',
    'assets/fonts/Inter-SemiBold.ttf',
  ]);
  final sdk =
      Platform.environment['FLUTTER_ROOT'] ??
      '/Users/marko/development/flutter';
  final icons = File(
    '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await l.load();
  }
}

/// iPhone 15-ish: 390 × 844 logical at 3×.
void phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// iPhone SE: 375 × 667 logical at 2× — the small screen everything must still fit.
void smallPhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(750, 1334);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}
