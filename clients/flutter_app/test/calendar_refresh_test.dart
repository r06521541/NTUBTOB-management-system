import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/local_preferences.dart';

class _FakeLine implements LineLoginPort {
  @override
  Future<String> login(String nonce) async => 'obvious-fake-id-token';

  @override
  Future<void> logout() async {}
}

class _Server implements ApiTransport {
  var eventTitle = '虛構聚餐';
  var failing = false;
  var eventReads = 0;

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> headers = const {},
      Map<String, dynamic>? body}) async {
    if (!path.startsWith('/events')) return const ApiResponse(404, null);
    eventReads++;
    if (failing) throw const NetworkException();
    return ApiResponse(200, {
      'items': [
        {
          'id': 'event_1',
          'title': eventTitle,
          'type': 'meal',
          'status': 'published',
          'participation_category': 'team_player',
          'start_at': '2090-01-17T05:00:00Z',
          'end_at': null,
          'attendance': null,
          'activities': [],
        }
      ],
      'next_cursor': null,
    });
  }
}

Future<void> _comeBack(WidgetTester tester) async {
  for (final lifecycle in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(lifecycle);
  }
  await tester.pumpAndSettle();
}

Map<String, dynamic> _game(String id, String opponent) => {
      'id': id,
      'start_at': '2090-01-17T05:00:00Z',
      'duration_minutes': 150,
      'location': '虛構球場',
      'home_team': '臺大',
      'away_team': opponent,
    };

void main() {
  testWidgets('returning and switching tabs refresh once per interval',
      (tester) async {
    final server = _Server();
    final session =
        SessionController(server, MemoryStore(), 'install', SecureIds());
    await session.accept(const SessionEnvelope(
      accessToken: 'access',
      refreshToken: 'refresh-token-with-at-least-32-characters',
      sessionId: 's',
      expiresIn: 900,
    ));
    final api = BasicApi(session, MemoryStore(), 'install', SecureIds());
    var now = DateTime.utc(2090);
    var gameReads = 0;
    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: const Person('person_1', '虛構隊友', ['games:read', 'events:read'],
            accessLevel: AccessLevel.basic),
        games: const [],
        online: true,
        lastSyncedAt: now,
        memberActionClock: () => DateTime.utc(2090),
        refreshClock: () => now,
        onQuietRefresh: () async => gameReads++,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('虛構聚餐'), findsOneWidget);
    expect((gameReads, server.eventReads), (0, 1));

    now = now.add(const Duration(seconds: 5));
    await _comeBack(tester);
    expect((gameReads, server.eventReads), (0, 1));

    now = now.add(const Duration(seconds: 15));
    server.eventTitle = '虛構尾牙';
    await _comeBack(tester);
    expect((gameReads, server.eventReads), (1, 2));
    expect(find.text('虛構尾牙'), findsOneWidget);

    // A failed refresh keeps what was there.
    now = now.add(const Duration(minutes: 1));
    server.failing = true;
    await _comeBack(tester);
    expect(gameReads, 2);
    expect(find.text('虛構尾牙'), findsOneWidget);
    expect(find.byKey(const ValueKey('events-error')), findsNothing);
    server.failing = false;

    // The first visit reads the calendar's own events; later ones refresh.
    now = now.add(const Duration(minutes: 1));
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect((gameReads, server.eventReads), (3, 4));
    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect((gameReads, server.eventReads), (3, 4));
    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    now = now.add(const Duration(minutes: 1));
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect((gameReads, server.eventReads), (4, 5));
  });

  testWidgets('a quiet refresh drops cancelled games and survives failures',
      (tester) async {
    var games = [_game('game_1', '虛構甲隊'), _game('game_2', '虛構乙隊')];
    var status = 200;
    const json = {'content-type': 'application/json; charset=utf-8'};
    final client = MockClient((request) async {
      final path = request.url.path;
      http.Response ok(Object body, [int code = 200]) =>
          http.Response(jsonEncode(body), code, headers: json);
      if (path.endsWith('/auth/line/exchange')) {
        return ok({
          'access_token': 'fictional-access',
          'refresh_token': 'fictional-refresh-token-with-at-least-32-chars',
          'session_id': 'fictional-session',
          'expires_in': 900,
        }, 201);
      }
      if (path.endsWith('/me')) {
        return ok({
          'id': 'person_1',
          'display_name': '虛構隊友',
          'access_level': 'basic',
          'capabilities': ['games:read'],
        });
      }
      if (path.endsWith('/games')) {
        return status == 200
            ? ok({'items': games, 'next_cursor': null})
            : http.Response('{}', status, headers: json);
      }
      return http.Response('{}', status == 401 ? 401 : 404, headers: json);
    });
    addTearDown(client.close);
    final store = MemoryStore();
    await store.write('installation:v1', 'install');
    final preferences = LocalPreferences(store, 'install');
    await preferences.completeOnboarding();
    await preferences.markLineWelcomeSeen();
    await tester.pumpWidget(BasicBootstrapApp(
      config: AppConfig.parse(
        flavor: 'staging',
        mode: 'real',
        apiBaseUrl: 'https://example.invalid/api/v1',
        lineChannelId: '1234567890',
        googleClientId: 'fixture-ios.apps.googleusercontent.com',
        googleServerClientId: 'fixture-web.apps.googleusercontent.com',
      ),
      store: store,
      httpClient: client,
      lineLogin: _FakeLine(),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('line-login')));
    await tester.pumpAndSettle();

    BasicGamesView view() =>
        tester.widget<BasicGamesView>(find.byType(BasicGamesView));
    Future<void> refresh() async {
      await view().onQuietRefresh!();
      await tester.pumpAndSettle();
    }

    final shown = view().games;
    expect(shown, hasLength(2));
    await refresh();
    expect(view().games, same(shown), reason: 'nothing changed');

    status = 503;
    games = [_game('game_2', '虛構乙隊')];
    await refresh();
    expect(view().games, same(shown));
    expect(view().online, isTrue);

    status = 200;
    await refresh();
    expect(view().games.map((game) => game.id), ['game_2']);

    status = 401;
    await refresh();
    expect(find.byType(BasicGamesView), findsNothing);
  });
}
