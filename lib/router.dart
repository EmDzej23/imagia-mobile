import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'screens/account/account_screen.dart';
import 'screens/collab/collab_list_screen.dart';
import 'screens/collab/collab_space_screen.dart';
import 'screens/auth/sign_in_screen.dart';
import 'screens/auth/sign_up_screen.dart';
import 'screens/create/export_screen.dart';
import 'screens/create/source_picker_screen.dart';
import 'screens/create/studio_screen.dart';
import 'screens/create/tile_library_screen.dart';
import 'api/downloads_api.dart';
import 'screens/downloads/downloads_screen.dart';
import 'screens/gallery/gallery_screen.dart';
import 'screens/preview/mosaic_preview_screen.dart';
import 'screens/print/wall_art_screen.dart';
import 'screens/video/video_export_screen.dart';
import 'screens/splash_screen.dart';
import 'state/auth_controller.dart';

/// Bridges a Riverpod provider to a [Listenable] so GoRouter re-evaluates its
/// redirect whenever auth state changes.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen(authControllerProvider, (_, _) => notifyListeners());
  }
}

/// Root navigator key — lets non-widget code (e.g. a tapped notification)
/// drive navigation.
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

/// A collab link that opened the app (universal / app link) before the user was
/// signed in — taken once they are.
String? _pendingLink;

/// `/collab/<id>`, also with the web's language prefix (`/sr/collab/<id>`) and the
/// event-screen suffix (`/collab/<id>/live`) → the app's `/collab/<id>`. Null if
/// [path] isn't a collab link.
String? _collabLocation(String path) {
  final m = RegExp(r'^/(?:[a-z]{2}/)?collab/([A-Za-z0-9_-]{4,64})(?:/live)?/?$').firstMatch(path);
  return m == null ? null : '/collab/${m.group(1)}';
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final status = ref.read(authControllerProvider).status;
      final loc = state.matchedLocation;
      final onAuthRoute = loc == '/sign-in' || loc == '/sign-up';

      // A collab link from outside (https://…/collab/<id>, any language prefix).
      final collab = _collabLocation(state.uri.path);
      if (collab != null && collab != state.uri.path) return collab;
      if (collab != null && status != AuthStatus.signedIn) _pendingLink = collab;

      switch (status) {
        case AuthStatus.unknown:
          return loc == '/splash' ? null : '/splash';
        case AuthStatus.signedOut:
          return onAuthRoute ? null : '/sign-in';
        case AuthStatus.signedIn:
          if (onAuthRoute || loc == '/splash') {
            final next = _pendingLink;
            _pendingLink = null;
            return next ?? '/';
          }
          return null;
      }
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/sign-up', builder: (_, _) => const SignUpScreen()),
      GoRoute(path: '/', builder: (_, _) => const GalleryScreen()),
      GoRoute(
          path: '/create/source',
          builder: (_, _) => const SourcePickerScreen()),
      GoRoute(
          path: '/create/tiles',
          builder: (_, _) => const TileLibraryScreen()),
      GoRoute(
          path: '/create/studio', builder: (_, _) => const StudioScreen()),
      GoRoute(
          path: '/create/export', builder: (_, _) => const ExportScreen()),
      GoRoute(
          path: '/create/video',
          builder: (_, _) => const VideoExportScreen()),
      GoRoute(
          path: '/create/wallart',
          builder: (_, _) => const WallArtScreen()),
      GoRoute(path: '/downloads', builder: (_, _) => const DownloadsScreen()),
      GoRoute(path: '/account', builder: (_, _) => const AccountScreen()),
      GoRoute(path: '/collab', builder: (_, _) => const CollabListScreen()),
      GoRoute(
        path: '/collab/:shareId',
        builder: (_, state) =>
            CollabSpaceScreen(shareId: state.pathParameters['shareId']!),
      ),
      GoRoute(
        path: '/preview',
        builder: (_, state) =>
            MosaicPreviewScreen(record: state.extra as DownloadRecord?),
      ),
    ],
  );
});
