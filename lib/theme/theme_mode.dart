import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_colors.dart';

/// Account → Appearance. [dark] is the default (matches the store screenshots);
/// [system] follows the phone's light/dark setting.
enum AppThemeChoice { system, light, dark }

const _key = 'ui_theme_v1';

/// Read once before the first frame (main.dart), so the app opens in the right colours.
Future<AppThemeChoice> loadThemeChoice([FlutterSecureStorage? storage]) async {
  try {
    final v = await (storage ?? const FlutterSecureStorage()).read(key: _key);
    return AppThemeChoice.values.firstWhere(
      (c) => c.name == v,
      orElse: () => AppThemeChoice.dark,
    );
  } catch (_) {
    return AppThemeChoice.dark;
  }
}

/// The palette for a choice and the phone's current brightness.
AppPalette paletteFor(AppThemeChoice choice, Brightness platform) =>
    switch (choice) {
      AppThemeChoice.light => AppPalette.light,
      AppThemeChoice.dark => AppPalette.dark,
      AppThemeChoice.system =>
        platform == Brightness.light ? AppPalette.light : AppPalette.dark,
    };

/// Overridden in main.dart with the stored value.
final initialThemeChoiceProvider = Provider<AppThemeChoice>(
  (ref) => AppThemeChoice.dark,
);

final themeChoiceProvider =
    NotifierProvider<ThemeChoiceController, AppThemeChoice>(
      ThemeChoiceController.new,
    );

class ThemeChoiceController extends Notifier<AppThemeChoice> {
  @override
  AppThemeChoice build() => ref.read(initialThemeChoiceProvider);

  Future<void> set(AppThemeChoice choice) async {
    if (choice == state) return;
    state = choice;
    try {
      await const FlutterSecureStorage().write(key: _key, value: choice.name);
    } catch (_) {
      // Not saved: this session still uses it; the next launch falls back.
    }
  }
}

/// Every widget reads [AppColors] at build time, so after a palette switch the whole
/// tree is marked for rebuild (state is kept — same trick as hot reload).
void rebuildAllWidgets(BuildContext context) {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  (context as Element).visitChildren(mark);
}
