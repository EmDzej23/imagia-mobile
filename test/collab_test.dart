import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:imagia_mobile/api/api_client.dart';
import 'package:imagia_mobile/api/collab_api.dart';
import 'package:imagia_mobile/collab/live_mosaic_controller.dart';
import 'package:imagia_mobile/collab/live_mosaic_view.dart';
import 'package:imagia_mobile/mosaic/shared.dart';
import 'package:imagia_mobile/mosaic/types.dart';
import 'package:imagia_mobile/screens/collab/collab_invite_widgets.dart';
import 'package:imagia_mobile/screens/collab/collab_space_screen.dart';
import 'package:imagia_mobile/services/token_storage.dart';
import 'package:imagia_mobile/state/collab_controller.dart';
import 'package:imagia_mobile/state/studio_controller.dart';

class _Tokens extends TokenStorage {
  @override
  Future<String?> read() async => 'test-token';
}

typedef _Handler = FutureOr<ResponseBody> Function(RequestOptions o);

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.routes);
  final Map<String, _Handler> routes;
  final List<String> calls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    calls.add(
      '${o.method} ${o.uri.path}${o.uri.query.isEmpty ? '' : '?${o.uri.query}'}',
    );
    final h = routes['${o.method} ${o.uri.path}'];
    if (h == null) return _json({'error': 'not found'}, 404);
    return h(o);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

CollabApi _api(_FakeAdapter a) {
  final client = ApiClient(
    _Tokens(),
    dio: Dio(
      BaseOptions(baseUrl: 'https://x.test', validateStatus: (_) => true),
    )..httpClientAdapter = a,
  );
  return CollabApi(client);
}

void main() {
  test(
    'pinPlanToLiveLayout keeps the live photo in each cell and drops empty ones',
    () {
      SlimPlacement cell(int i, int col, int row) => SlimPlacement(
        index: i,
        x: col * 10.0,
        y: row * 10.0,
        width: 10,
        height: 10,
        tileId: 'studio-$i',
      );
      final plan = SlimMosaicPlan(
        baseWidth: 30,
        baseHeight: 20,
        outputWidth: 300,
        outputHeight: 200,
        tintStrength: 0,
        baseBlur: 0,
        placements: [
          for (var r = 0; r < 2; r++)
            for (var c = 0; c < 3; c++) cell(r * 3 + c, c, r),
        ],
      );
      final live = LiveLayout.fromJson({
        'mode': 'square',
        'cols': 3,
        'rows': 2,
        'cells': [
          [0, 'https://b/a.jpg'],
          [4, 'https://b/b.jpg'],
          [5, 'https://b/gone.jpg'],
        ],
      })!;
      final a = stableTileIdFromUrl('https://b/a.jpg'),
          b = stableTileIdFromUrl('https://b/b.jpg');
      final r = pinPlanToLiveLayout(
        plan,
        live,
        mode: 'square',
        tileIds: {a, b},
      );
      expect(r.mismatch, isFalse);
      expect(r.empty, 4); // 3 never filled + 1 whose photo isn't in the library
      expect(r.plan.placements.map((p) => p.tileId), [a, b]);
      expect(r.plan.placements.map((p) => p.index), [0, 4]);

      final other = pinPlanToLiveLayout(
        plan,
        live,
        mode: 'portrait',
        tileIds: {a, b},
      );
      expect(other.mismatch, isTrue);
    },
  );

  test('live controller applies in-order deltas and re-fetches on a gap', () async {
    var version = 5;
    var placements = [
      [0, 'p1', 'Ana', '#ff0000'],
      [3, 'p2', 'Ivan', '#00ff00'],
    ];
    final sse = StreamController<Uint8List>();
    final a = _FakeAdapter({
      'GET /api/collab/s1/live': (_) => _json({
        'v': version,
        'config': {
          'mode': 'square',
          'target': 6,
          'cols': 3,
          'rows': 2,
          'baseW': 30,
          'baseH': 20,
          'baseId': null,
          'total': 6,
        },
        'placements': placements,
        'counts': {
          'placed': placements.length,
          'photos': placements.length,
          'contributors': 2,
        },
        'overlay': {'strength': 0.3, 'blur': true, 'saturation': 1.1},
      }),
      'GET /api/collab/s1/live/stream': (_) => ResponseBody(
        sse.stream,
        200,
        headers: {
          'content-type': ['text/event-stream'],
        },
      ),
    });
    final c = LiveMosaicController(_api(a), 's1');
    final arrivals = <String>[];
    c.onArrival = arrivals.add;
    await c.start();
    expect(c.config!.spots, 6);
    expect(c.bySpot.keys.toSet(), {0, 3});
    expect(c.overlayStrength, 0.3);

    void send(String event, Map<String, dynamic> data) => sse.add(
      Uint8List.fromList(
        utf8.encode(
          '${event == 'message' ? '' : 'event: $event\n'}data: ${jsonEncode(data)}\n\n',
        ),
      ),
    );
    Future<void> settle() => Future.delayed(const Duration(milliseconds: 30));

    send('hello', {'v': 5});
    send('message', {
      't': 'add',
      'v': 6,
      'p': [1, 'p3', 'Mia', '#0000ff'],
      'k': {'placed': 3, 'photos': 3, 'contributors': 3},
    });
    await settle();
    expect(c.bySpot[1]?.id, 'p3');
    expect(c.placed, 3);
    expect(arrivals, ['Mia']);

    // A move: p1 goes from spot 0 to spot 5.
    send('message', {
      't': 'add',
      'v': 7,
      'p': [5, 'p1', 'Ana', '#ff0000'],
    });
    send('message', {'t': 'del', 'v': 8, 'spot': 3});
    await settle();
    expect(c.bySpot.keys.toSet(), {1, 5});

    // A gap (v 10 after 8): the controller re-reads the whole state.
    version = 10;
    placements = [
      [2, 'p9', 'Zoe', '#ffffff'],
    ];
    final before = a.calls
        .where(
          (x) =>
              x.startsWith('GET /api/collab/s1/live?') ||
              x == 'GET /api/collab/s1/live',
        )
        .length;
    send('message', {
      't': 'add',
      'v': 10,
      'p': [4, 'p8', 'X', '#000000'],
    });
    await settle();
    final after = a.calls
        .where(
          (x) =>
              x.startsWith('GET /api/collab/s1/live?') ||
              x == 'GET /api/collab/s1/live',
        )
        .length;
    expect(after, before + 1);
    expect(c.bySpot.keys.toSet(), {2});

    // The server ends the stream every few minutes: the app reconnects by itself.
    final streams = a.calls.where((x) => x.contains('/live/stream')).length;
    await sse.close();
    await Future.delayed(const Duration(milliseconds: 2300));
    expect(
      a.calls.where((x) => x.contains('/live/stream')).length,
      greaterThan(streams),
    );

    c.dispose();
  });

  Future<void> pumpSpace(
    WidgetTester t,
    Map<String, dynamic> state, {
    Map<String, _Handler> extra = const {},
  }) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    final a = _FakeAdapter({
      'GET /api/collab/abc': (_) => _json(state),
      ...extra,
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [collabApiProvider.overrideWithValue(_api(a))],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/collab/abc',
            routes: [
              GoRoute(path: '/', builder: (_, _) => const SizedBox()),
              GoRoute(
                path: '/collab/:id',
                builder: (_, s) =>
                    CollabSpaceScreen(shareId: s.pathParameters['id']!),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  testWidgets('organiser view: share card, progress, build, photos', (t) async {
    await pumpSpace(t, {
      'counts': {'tiles': 2, 'bases': 0, 'contributors': 2, 'mine': 0},
      'items': [
        {
          'id': 'c1',
          'type': 'tile',
          'fileName': 'a.jpg',
          'contributorName': 'Ana',
          'createdAt': '2026-11-28T10:00:00Z',
          'selectedAsBase': false,
          'mine': false,
        },
        {
          'id': 'c2',
          'type': 'tile',
          'fileName': 'b.jpg',
          'contributorName': null,
          'createdAt': '2026-11-28T10:01:00Z',
          'selectedAsBase': false,
          'mine': false,
        },
      ],
      'isOrganiser': true,
      'status': 'draft',
      'name': "Anna's 40th",
      'kind': 'collection',
      'projectId': 'proj-1',
    });
    expect(find.text("Anna's 40th"), findsOneWidget);
    expect(find.text('Send the link'), findsOneWidget);
    expect(find.text('QR code'), findsOneWidget);
    expect(find.text('2 photos from 2 people'), findsOneWidget);
    // The list builds what is on screen; the taller 2026-12-08 controls push these
    // below the fold, so scroll to them.
    await t.scrollUntilVisible(find.text('Photos (2)'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Build the mosaic'), findsOneWidget);
    expect(find.text('Photos (2)'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets('contributor view: add photos, invite, own photos only', (
    t,
  ) async {
    await pumpSpace(t, {
      'counts': {'tiles': 40, 'bases': 1, 'contributors': 6, 'mine': 1},
      'items': [
        {
          'id': 'm1',
          'type': 'tile',
          'fileName': 'me.jpg',
          'contributorName': 'Me',
          'createdAt': '2026-11-28T10:00:00Z',
          'selectedAsBase': false,
          'mine': true,
        },
      ],
      'isOrganiser': false,
      'status': 'draft',
      'name': 'Team party',
      'kind': 'collection',
    });
    expect(find.text('Add your photos'), findsOneWidget);
    expect(find.text('Invite someone else'), findsOneWidget);
    expect(find.text('40 photos from 6 people so far'), findsOneWidget);
    expect(find.text('Your photos (1)'), findsOneWidget);
    expect(find.text('Build the mosaic'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets('live organiser: running mosaic, controls, event screen', (
    t,
  ) async {
    final overlayPosts = <Map>[];
    final sse = StreamController<Uint8List>();
    await pumpSpace(
      t,
      {
        'counts': {'tiles': 3, 'bases': 1, 'contributors': 2, 'mine': 0},
        'items': [
          {
            'id': 'b1',
            'type': 'base',
            'fileName': 'main.jpg',
            'contributorName': null,
            'createdAt': '2026-11-28T09:00:00Z',
            'selectedAsBase': true,
            'mine': true,
          },
        ],
        'isOrganiser': true,
        'status': 'draft',
        'name': 'Wedding',
        'kind': 'live',
        'projectId': 'proj-2',
        'livePaid': true,
      },
      extra: {
        'GET /api/collab/abc/live': (_) => _json({
          'v': 3,
          'config': {
            'mode': 'portrait',
            'target': 12,
            'cols': 4,
            'rows': 3,
            'baseW': 40,
            'baseH': 45,
            'baseId': 'b1',
            'total': 12,
          },
          'placements': [
            [0, 'p1', 'Ana', '#ff8800'],
            [5, 'p2', 'Ivo', '#0088ff'],
            [11, 'p3', 'Mia', '#88ff00'],
          ],
          'counts': {'placed': 3, 'photos': 3, 'contributors': 2},
          'overlay': {'strength': 0.4, 'blur': true, 'saturation': 1.2},
        }),
        'POST /api/collab/abc/live/overlay': (o) {
          overlayPosts.add(o.data as Map);
          return _json({'ok': true});
        },
        'GET /api/collab/abc/live/stream': (_) => ResponseBody(
          sse.stream,
          200,
          headers: {
            'content-type': ['text/event-stream'],
          },
        ),
      },
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('3 of 12 spots · 2 people'), findsOneWidget);
    expect(find.text('Event screen'), findsOneWidget);
    expect(find.text('Finish & export'), findsOneWidget);
    expect(find.text('Photo blend'), findsOneWidget);
    expect(find.text('Tile colour'), findsOneWidget);
    expect(find.text('Saturation'), findsOneWidget);
    // Tile colour: drag it down → saved on the project (debounced).
    final tileSlider = find.descendant(
      of: find.ancestor(
        of: find.text('Tile colour'),
        matching: find.byType(Row),
      ),
      matching: find.byType(Slider),
    );
    await t.ensureVisible(tileSlider);
    await t.drag(tileSlider, const Offset(-400, 0));
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(overlayPosts, isNotEmpty);
    expect(overlayPosts.last['recolor'], 0.0);
    expect(find.text('0%'), findsWidgets);
    // Live spaces show their own counter instead of the collection goal bar.
    expect(find.textContaining('aim:'), findsNothing);

    await t.ensureVisible(find.text('Event screen'));
    await t.pump();
    await t.tap(find.text('Event screen'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Scan to add your photo'), findsOneWidget);
    // The link under the QR: tap copies it.
    final link = find.textContaining('/collab/abc');
    expect(link, findsOneWidget);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData')
          copied = (call.arguments as Map)['text'] as String?;
        return null;
      },
    );
    await t.tap(link);
    await t.pump();
    expect(copied, endsWith('/collab/abc'));
    expect(find.text('Link copied ✓'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('3 of 12 photos · 2 people'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
  });

  test('splitAddresses / looksLikeAddress', () {
    expect(splitAddresses(' A@x.io, b@y.org;c@z.net\nbad '), [
      'a@x.io',
      'b@y.org',
      'c@z.net',
      'bad',
    ]);
    expect(looksLikeAddress('a@x.io'), isTrue);
    expect(looksLikeAddress('bad'), isFalse);
    expect(looksLikeAddress('a@b'), isFalse);
  });

  testWidgets('organiser invites by email; the list shows each status', (
    t,
  ) async {
    Object? sentBody;
    await pumpSpace(
      t,
      {
        'counts': {'tiles': 0, 'bases': 0, 'contributors': 0, 'mine': 0},
        'items': [],
        'isOrganiser': true,
        'status': 'draft',
        'name': 'Reunion',
        'kind': 'collection',
        'projectId': 'p',
      },
      extra: {
        'GET /api/collab/abc/invites': (_) => _json({
          'invites': [
            {'id': 'i1', 'email': 'ana@x.io', 'status': 'joined'},
            {'id': 'i2', 'email': 'ivo@x.io', 'status': 'opened'},
            {'id': 'i3', 'email': 'mia@x.io', 'status': 'invited'},
          ],
        }),
        'POST /api/collab/abc/invites': (o) {
          sentBody = o.data;
          return _json({
            'sent': ['zoe@x.io'],
            'skipped': [
              {'email': 'ana@x.io', 'reason': 'already'},
            ],
          });
        },
      },
    );
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Invited (3) · 1 added photos'), findsOneWidget);
    expect(find.text('added photos'), findsOneWidget);
    expect(find.text('opened'), findsOneWidget);

    await t.ensureVisible(find.text('Invite people on Imagia'));
    await t.tap(find.text('Invite people on Imagia'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField).last,
      'zoe@x.io, ana@x.io notanaddress',
    );
    await t.pump();
    expect(find.text('zoe@x.io'), findsOneWidget);
    expect(find.textContaining('doesn’t look like an email'), findsOneWidget);
    await t.tap(find.text('Send 2 invites'));
    await t.pumpAndSettle();
    expect((sentBody as Map)['emails'], ['zoe@x.io', 'ana@x.io']);
    expect(
      find.text('Invited 1 person (1 already was invited).'),
      findsOneWidget,
    );

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets('invitee sees the invite and can dismiss it', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    var invites = [
      {
        'id': 'v1',
        'shareId': 'abc',
        'name': 'Reunion',
        'kind': 'collection',
        'inviterName': 'Ivan',
        'opened': false,
      },
    ];
    var dismissed = false;
    final a = _FakeAdapter({
      'GET /api/collab/invites': (_) => _json({'invites': invites}),
      'DELETE /api/collab/invites/v1': (_) {
        dismissed = true;
        invites = [];
        return ResponseBody.fromString('', 204);
      },
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [collabApiProvider.overrideWithValue(_api(a))],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const Scaffold(body: MyInvitesSection()),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Ivan invited you'), findsOneWidget);
    expect(find.text('Add your photos to “Reunion”'), findsOneWidget);
    await t.tap(find.byTooltip('Dismiss'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(dismissed, isTrue);
    expect(find.text('Ivan invited you'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets(
    'older server: name + project come from the list; main picture card shows',
    (t) async {
      await pumpSpace(
        t,
        {
          'counts': {'tiles': 5, 'bases': 2, 'contributors': 2, 'mine': 0},
          'items': [
            {
              'id': 'b1',
              'type': 'base',
              'fileName': 'a.jpg',
              'contributorName': null,
              'createdAt': '2026-11-28T10:00:00Z',
              'selectedAsBase': true,
              'mine': true,
            },
            {
              'id': 'b2',
              'type': 'base',
              'fileName': 'b.jpg',
              'contributorName': 'Ana',
              'createdAt': '2026-11-28T10:01:00Z',
              'selectedAsBase': false,
              'mine': false,
            },
          ],
          'isOrganiser': true,
          'status': 'draft',
        },
        extra: {
          'GET /api/collab': (_) => _json({
            'spaces': [
              {
                'id': '1',
                'shareId': 'abc',
                'name': 'Old server space',
                'projectId': 'proj-9',
                'kind': 'collection',
                'tileCount': 5,
                'contributors': 2,
                'liveSpots': null,
                'createdAt': '2026-11-28T10:00:00Z',
              },
            ],
          }),
        },
      );
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Old server space'), findsOneWidget);
      expect(find.text('Main picture'), findsOneWidget);
      expect(
        find.text('Tap one to use it — guests suggested some.'),
        findsOneWidget,
      );
      expect(find.text('Use another photo'), findsOneWidget);
      expect(find.text('Crop (square)'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Build the mosaic'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Build the mosaic'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 3));
    },
  );

  testWidgets('photo sheet fits a tall photo on a small phone (no overflow)', (
    t,
  ) async {
    late Uint8List tall;
    await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(
        const Rect.fromLTWH(0, 0, 300, 800),
        Paint()..color = const Color(0xFF884422),
      );
      final img = await rec.endRecording().toImage(300, 800);
      tall = (await img.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
    });
    t.view.physicalSize = const Size(320 * 2, 568 * 2);
    t.view.devicePixelRatio = 2;
    final a = _FakeAdapter({
      'GET /api/collab/abc': (_) => _json({
        'counts': {'tiles': 1, 'bases': 0, 'contributors': 1, 'mine': 0},
        'items': [
          {
            'id': 'c1',
            'type': 'tile',
            'fileName': 'a.jpg',
            'contributorName': 'Ana',
            'createdAt': '2026-11-28T10:00:00Z',
            'selectedAsBase': false,
            'mine': false,
            'tileKey': 'k1',
          },
        ],
        'isOrganiser': true,
        'status': 'draft',
        'name': 'Small',
        'kind': 'collection',
        'projectId': 'p',
      }),
      'GET /api/collab-image': (_) => ResponseBody.fromBytes(
        tall,
        200,
        headers: {
          'content-type': ['image/png'],
        },
      ),
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [collabApiProvider.overrideWithValue(_api(a))],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/c',
            routes: [
              GoRoute(path: '/', builder: (_, _) => const SizedBox()),
              GoRoute(
                path: '/c',
                builder: (_, _) => const CollabSpaceScreen(shareId: 'abc'),
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 50));
    }
    // The grid sits below the cards on a small phone: scroll to it, let it load.
    await t.drag(find.byType(CustomScrollView), const Offset(0, -900));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(find.byType(Image).first);
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Added by Ana'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(find.text('Crop (square)'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 3));
  });

  test(
    'live wall applies Tile colour: photos lean toward their spot of the main picture',
    () async {
      Future<Uint8List> png(int w, int h, Color c) async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawRect(
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()..color = c,
        );
        final img = await rec.endRecording().toImage(w, h);
        return (await img.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      }

      // Main picture: pure red. Every photo: mid grey.
      final base = await png(64, 64, const Color(0xFFD02020));
      final sheet = await png(8 * 32, 32, const Color(0xFF808080));
      Future<List<int>> centre(LiveSprite sp) async {
        final d = (await sp.sheet.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final x = (sp.src.left + 16).toInt(), y = (sp.src.top + 16).toInt();
        final k = (y * sp.sheet.width + x) * 4;
        return [d.getUint8(k), d.getUint8(k + 1), d.getUint8(k + 2)];
      }

      Future<List<int>> run(double recolor) async {
        final a = _FakeAdapter({
          'GET /api/collab/s2/live': (_) => _json({
            'v': 1,
            'config': {
              'mode': 'square',
              'target': 4,
              'cols': 2,
              'rows': 2,
              'baseW': 64,
              'baseH': 64,
              'baseId': 'b1',
              'total': 4,
            },
            'placements': [
              [0, 'p1', 'Ana', '#808080'],
            ],
            'counts': {'placed': 1, 'photos': 1, 'contributors': 1},
            'overlay': {
              'strength': 0.4,
              'blur': true,
              'saturation': 1,
              'recolor': recolor,
            },
          }),
          'GET /api/collab/s2/live/stream': (_) =>
              ResponseBody(const Stream.empty(), 200),
          'GET /api/collab-image': (_) => ResponseBody.fromBytes(
            base,
            200,
            headers: {
              'content-type': ['image/png'],
            },
          ),
          'GET /api/collab/s2/live/sprite': (_) => ResponseBody.fromBytes(
            sheet,
            200,
            headers: {
              'content-type': ['image/png'],
            },
          ),
        });
        final c = LiveMosaicController(_api(a), 's2');
        await c.refresh();
        for (var i = 0; i < 20 && c.base == null; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
        }
        expect(c.base, isNotNull);
        c.want(['p1'], 32);
        for (var i = 0; i < 50 && c.spriteOf('p1') == null; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
        }
        final px = await centre(c.spriteOf('p1')!);
        c.dispose();
        return px;
      }

      final off = await run(0);
      final on = await run(1);
      expect(off, [128, 128, 128]); // Tile colour 0: the photo as it is
      expect(on[0], greaterThan(on[1] + 20)); // Tile colour 1: clearly reddened
    },
  );

  test(
    'live wall loads EVERY photo when the main picture arrives late (reset mid-load)',
    () async {
      Future<Uint8List> png(int w, int h, Color c) async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawRect(
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()..color = c,
        );
        final img = await rec.endRecording().toImage(w, h);
        return (await img.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      }

      const n = 300;
      final base = await png(64, 64, const Color(0xFF2060D0));
      final sheets = <int, Uint8List>{};
      var spriteCalls = 0;
      final a = _FakeAdapter({
        'GET /api/collab/s3/live': (_) => _json({
          'v': 1,
          'config': {
            'mode': 'square',
            'target': n,
            'cols': 20,
            'rows': 15,
            'baseW': 64,
            'baseH': 48,
            'baseId': 'b1',
            'total': n,
          },
          'placements': [
            for (var i = 0; i < n; i++) [i, 'p$i', 'G', '#777777'],
          ],
          'counts': {'placed': n, 'photos': n, 'contributors': 9},
          'overlay': {
            'strength': 0.4,
            'blur': true,
            'saturation': 1,
            'recolor': 1,
          },
        }),
        'GET /api/collab/s3/live/stream': (_) =>
            ResponseBody(const Stream.empty(), 200),
        // The main picture arrives only after the first sheets are on their way.
        'GET /api/collab-image': (_) async {
          await Future.delayed(const Duration(milliseconds: 120));
          return ResponseBody.fromBytes(
            base,
            200,
            headers: {
              'content-type': ['image/png'],
            },
          );
        },
        'GET /api/collab/s3/live/sprite': (o) async {
          spriteCalls++;
          final count = (o.queryParameters['ids'] as String).split(',').length;
          final w = int.parse('${o.queryParameters['w']}'),
              h = int.parse('${o.queryParameters['h']}');
          final rows = (count + 7) ~/ 8;
          await Future.delayed(const Duration(milliseconds: 60));
          final bytes = sheets[rows * 10000 + w] ??= await png(
            8 * w,
            rows * h,
            const Color(0xFF808080),
          );
          return ResponseBody.fromBytes(
            bytes,
            200,
            headers: {
              'content-type': ['image/png'],
            },
          );
        },
      });
      final c = LiveMosaicController(_api(a), 's3');
      await c.refresh();
      c.want([
        for (var i = 0; i < n; i++) 'p$i',
      ], 24); // 7 sheets: 3 in flight, 4 queued
      for (var i = 0; i < 150; i++) {
        await Future.delayed(const Duration(milliseconds: 20));
        if (c.base != null &&
            List.generate(n, (i) => c.spriteOf('p$i')).every((s) => s != null))
          break;
      }
      final loaded = List.generate(
        n,
        (i) => c.spriteOf('p$i'),
      ).where((s) => s != null).length;
      expect(c.base, isNotNull);
      expect(
        loaded,
        n,
        reason: 'every photo has its picture ($spriteCalls sheet requests)',
      );
      c.dispose();
    },
  );

  testWidgets(
    'event screen view asks for EVERY photo of a big wall (837 photos, > 600)',
    (t) async {
      t.view.physicalSize = const Size(
        844 * 3,
        390 * 3,
      ); // a phone in landscape
      t.view.devicePixelRatio = 3;
      const n = 837;
      late Uint8List tile;
      await t.runAsync(() async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawRect(
          const Rect.fromLTWH(0, 0, 8 * 40, 6 * 40),
          Paint()..color = const Color(0xFF808080),
        );
        final img = await rec.endRecording().toImage(8 * 40, 6 * 40);
        tile = (await img.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      });
      final asked = <String>{};
      final a = _FakeAdapter({
        'GET /api/collab/big/live': (_) => _json({
          'v': 1,
          'config': {
            'mode': 'square',
            'target': n,
            'cols': 28,
            'rows': 37,
            'baseW': 28,
            'baseH': 37,
            'baseId': null,
            'total': n,
          },
          'placements': [
            for (var i = 0; i < n; i++) [i, 'p$i', 'G', '#777777'],
          ],
          'counts': {'placed': n, 'photos': n, 'contributors': 40},
          'overlay': {
            'strength': 0.4,
            'blur': true,
            'saturation': 1,
            'recolor': 0,
          },
        }),
        'GET /api/collab/big/live/stream': (_) =>
            ResponseBody(const Stream.empty(), 200),
        'GET /api/collab/big/live/sprite': (o) {
          asked.addAll((o.queryParameters['ids'] as String).split(','));
          return ResponseBody.fromBytes(
            tile,
            200,
            headers: {
              'content-type': ['image/png'],
            },
          );
        },
      });
      final c = LiveMosaicController(_api(a), 'big');
      await t.runAsync(() => c.refresh());
      await t.pumpWidget(
        MaterialApp(home: LiveMosaicView(controller: c, interactive: false)),
      );
      for (var i = 0; i < 40 && asked.length < n; i++) {
        await t.runAsync(
          () => Future.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(asked.length, n, reason: 'every placed photo is requested');
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await t.pump(const Duration(minutes: 1));
    },
  );
}
