// Design review renders, part 2 (gallery, group mosaics, wall art) — see
// render_helpers.dart. Sample data only; the photos are the web's demo picture.
@Tags(['design'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:imagia_mobile/api/api_client.dart';
import 'package:imagia_mobile/api/collab_api.dart';
import 'package:imagia_mobile/api/projects_api.dart';
import 'package:imagia_mobile/screens/collab/collab_list_screen.dart';
import 'package:imagia_mobile/screens/collab/collab_space_screen.dart';
import 'package:imagia_mobile/screens/gallery/gallery_screen.dart';
import 'package:imagia_mobile/screens/print/wall_art_screen.dart';
import 'package:imagia_mobile/services/token_storage.dart';
import 'package:imagia_mobile/state/collab_controller.dart';
import 'package:imagia_mobile/state/library_providers.dart';
import 'package:imagia_mobile/theme/app_theme.dart';

import 'render_helpers.dart';

class _Tokens extends TokenStorage {
  @override
  Future<String?> read() async => 'test-token';
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.routes);
  final Map<String, Object> routes;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final r = routes['${o.method} ${o.uri.path}'];
    return ResponseBody.fromString(jsonEncode(r ?? {'error': 'nf'}), r == null ? 404 : 200,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
  }

  @override
  void close({bool force = false}) {}
}

CollabApi _collabApi(Map<String, Object> routes) => CollabApi(ApiClient(_Tokens(),
    dio: Dio(BaseOptions(baseUrl: 'https://x.test', validateStatus: (_) => true))
      ..httpClientAdapter = _Adapter(routes)));

Future<void> _shoot(WidgetTester t, String name, Widget app, {bool small = false}) async {
  small ? smallPhoneSize(t) : phoneSize(t);
  await t.runAsync(() async {
    await t.pumpWidget(app);
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  }
  // Image.memory decodes for real: let it, then paint.
  await t.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pump(const Duration(milliseconds: 100));
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  await t.pump(const Duration(seconds: 30));
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 30));
}

Widget _app(Widget home, {List overrides = const []}) => ProviderScope(
      overrides: [...overrides],
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.current, home: home),
    );

void main() {
  setUpAll(loadDesignFonts);

  final names = ["Anna's 40th", 'Summer in Split', 'Dad', 'Our dog', 'Wedding', 'Graduation'];
  final projects = [
    for (var i = 0; i < 6; i++)
      ProjectSummary(
        id: 'p$i',
        name: names[i],
        hasBase: true,
        tileCount: [312, 150, 0, 86, 540, 40][i],
        createdAt: '2026-12-0${i + 1}T10:00:00Z',
        updatedAt: '2026-12-0${i + 1}T10:00:00Z',
        baseImageUrl: 'https://x.test/p$i.jpg',
        hasTips: i == 1,
      ),
  ];
  Map<String, Uint8List> thumbs() => {
        for (var i = 0; i < 6; i++)
          'https://x.test/p$i.jpg': File('test/design/fixtures/p${i + 1}.jpg').readAsBytesSync(),
      };

  testWidgets('gallery', (t) => _shoot(t, 'gallery_full', _app(const GalleryScreen(), overrides: [
        projectsListProvider.overrideWith((ref) async => projects),
        projectThumbnailsProvider.overrideWith((ref, key) => Stream.value(ProjectThumbs(thumbs(), done: true))),
      ])));

  testWidgets('gallery empty', (t) => _shoot(t, 'gallery_empty', _app(const GalleryScreen(), overrides: [
        projectsListProvider.overrideWith((ref) async => <ProjectSummary>[]),
      ])));

  testWidgets('collab list', (t) => _shoot(t, 'collab_list', _app(const CollabListScreen(), overrides: [
        collabSpacesProvider.overrideWith((ref) async => [
              const CollabSpaceSummary(shareId: 'a', name: "Anna's 40th", projectId: 'p0', kind: 'collection', tileCount: 128, contributors: 14, liveSpots: null, createdAt: null),
              const CollabSpaceSummary(shareId: 'b', name: 'Company party', projectId: null, kind: 'live', tileCount: 46, contributors: 9, liveSpots: 600, createdAt: null),
            ]),
      ])));

  testWidgets('collab space', (t) => _shoot(t, 'collab_space', ProviderScope(
        overrides: [
          collabApiProvider.overrideWithValue(_collabApi({
            'GET /api/collab/abc': {
              'counts': {'tiles': 2, 'bases': 0, 'contributors': 2, 'mine': 0},
              'items': [
                {'id': 'c1', 'type': 'tile', 'fileName': 'a.jpg', 'contributorName': 'Ana', 'createdAt': '2026-11-28T10:00:00Z', 'selectedAsBase': false, 'mine': false},
                {'id': 'c2', 'type': 'tile', 'fileName': 'b.jpg', 'contributorName': null, 'createdAt': '2026-11-28T10:01:00Z', 'selectedAsBase': false, 'mine': false},
              ],
              'isOrganiser': true,
              'status': 'draft',
              'name': "Anna's 40th",
              'kind': 'collection',
              'projectId': 'proj-1',
            },
          })),
        ],
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.current,
          routerConfig: GoRouter(initialLocation: '/collab/abc', routes: [
            GoRoute(path: '/', builder: (_, _) => const SizedBox()),
            GoRoute(path: '/collab/:id', builder: (_, s) => CollabSpaceScreen(shareId: s.pathParameters['id']!)),
          ]),
        ),
      )));

  testWidgets('wall art', (t) => _shoot(t, 'wall_art', _app(const WallArtScreen())));
}
