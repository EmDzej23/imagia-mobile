import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';
import 'services/install_ping.dart';
import 'services/notifications.dart';
import 'services/push_service.dart';
import 'services/thumb_cache.dart';
import 'services/tile_analysis_cache.dart';
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';
import 'theme/theme_mode.dart';
import 'widgets/render_indicator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await NotificationService.instance.init();
  await PushService.instance.init();
  // Not awaited: housekeeping must never delay first paint, and a failure here is
  // harmless — a stale cover is still a cover.
  unawaited(ThumbCache.evictStale());
  unawaited(TileAnalysisCache.evictStale());
  // Not awaited: one-time anonymous install count; retries next launch on failure.
  unawaited(InstallPing.run());
  // Light / dark before the first frame, so the app never opens in the wrong colours.
  final themeChoice = await loadThemeChoice();
  AppColors.use(
    paletteFor(themeChoice, PlatformDispatcher.instance.platformBrightness),
  );
  runApp(
    ProviderScope(
      overrides: [initialThemeChoiceProvider.overrideWithValue(themeChoice)],
      child: const ImagiaApp(),
    ),
  );
}

class ImagiaApp extends ConsumerStatefulWidget {
  const ImagiaApp({super.key});

  @override
  ConsumerState<ImagiaApp> createState() => _ImagiaAppState();
}

class _ImagiaAppState extends ConsumerState<ImagiaApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The phone switched light/dark (matters only for "System").
  @override
  void didChangePlatformBrightness() => _applyTheme();

  /// Switch palettes if the choice or the phone's setting now calls for the other one.
  void _applyTheme() {
    final palette = paletteFor(
      ref.read(themeChoiceProvider),
      PlatformDispatcher.instance.platformBrightness,
    );
    if (identical(palette, AppColors.palette) || !mounted) return;
    AppColors.use(palette);
    setState(() {});
    rebuildAllWidgets(context);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(themeChoiceProvider, (_, _) => _applyTheme());
    final router = ref.watch(routerProvider);
    final light = AppColors.isLight;
    return MaterialApp.router(
      title: 'Imagia',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.current,
      routerConfig: router,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        // Status bar icons readable on screens without an app bar.
        value: light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
        child: RenderIndicatorOverlay(child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}
