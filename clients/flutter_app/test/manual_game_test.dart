import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/event_management.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/manual_game.dart';

import 'basic_app_test.dart' show QueueTransport, apiFor;
import 'event_management_test.dart' show FakeEvents, fakeEvent;

// 2026-12-25 12:00 in Taipei.
final _now = DateTime.utc(2026, 12, 25, 4);

class FakeGames implements ManualGameClient {
  final sent = <(ManualGameDraft, String)>[];
  final failures = <ManualGameException>[];
  var optionFailures = 0;
  var reloads = 0;
  var _keys = 0;

  @override
  String newKey() => 'fictional-key-${++_keys}';

  @override
  Future<ManualGameOptions> options() async {
    if (optionFailures-- > 0) {
      throw const ManualGameException('新增比賽暫時無法使用，請稍後再試');
    }
    return const ManualGameOptions(
        opponents: ['虛構甲隊', '虛構乙隊'], locations: ['虛構球場']);
  }

  @override
  Future<String> create(ManualGameDraft draft, String key) async {
    sent.add((draft, key));
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return 'game_9';
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _open(WidgetTester tester, FakeGames games,
    {FakeEvents? events}) async {
  await tester.binding.setSurfaceSize(const Size(500, 1300));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
      home: ManualGamePage(
          client: games,
          eventManagement: events,
          onCreated: () => games.reloads++,
          clock: () => _now)));
  await tester.pumpAndSettle();
}

/// Fills everything but the opponent.
Future<void> _fill(WidgetTester tester) async {
  await _tap(tester, _key('game-side-home'));
  await _tap(tester, _key('game-start'));
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await _tap(tester, find.widgetWithText(ActionChip, '虛構球場'));
}

void main() {
  for (final (level, visible) in [
    (AccessLevel.basic, false),
    (AccessLevel.officer, true),
    (AccessLevel.admin, true),
  ]) {
    testWidgets('新增比賽 in 我的 for ${level.name}: $visible', (tester) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      await tester.pumpWidget(MaterialApp(
        home: BasicGamesView(
          api: api,
          person: Person('person_8', 'Officer', const ['games:read'],
              accessLevel: level),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          manualGames: FakeGames(),
        ),
      ));
      await _tap(tester, _key('home-tab-account'));
      expect(
          _key('manual-game-entry'), visible ? findsOneWidget : findsNothing);
    });
  }

  test('the note follows the ten-day invitation window in Taipei', () {
    // Day 10 ends at 2027-01-04 16:00 UTC, midnight in Taipei.
    expect(invitationNote(DateTime.utc(2027, 1, 4, 15, 59), _now),
        startsWith('建立後'));
    expect(invitationNote(DateTime.utc(2027, 1, 4, 16), _now),
        startsWith('開賽前 10 天內'));
  });

  testWidgets('a friendly needs two taps and can continue into an event',
      (tester) async {
    final games = FakeGames();
    final events = FakeEvents(fakeEvent())
      ..gameFailures.add(const EventActionException('加入比賽暫時無法使用，請稍後再試'));
    await _open(tester, games, events: events);
    expect(find.textContaining('建好比賽後可以接著建活動'), findsOneWidget);
    await _fill(tester);
    await _tap(tester, find.text('建立比賽'));
    expect(find.text('確定建立'), findsNothing, reason: 'no opponent yet');

    await tester.enterText(_key('game-opponent'), '虛構友隊');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('建立比賽'));
    expect(games.sent, isEmpty);
    await _tap(tester, find.text('確定建立'));
    final (draft, _) = games.sent.single;
    expect(draft.toJson(), {
      'kind': 'friendly',
      'opponent': '虛構友隊',
      'side': 'home',
      'start_at': draft.startAt.toUtc().toIso8601String(),
      'duration_minutes': 150,
      'location': '虛構球場',
    });

    expect(find.text('比賽建好了。當天還有聚餐或其他行程嗎？'), findsOneWidget);
    await _tap(tester, _key('game-continue-event'));
    expect(events.created, isEmpty);
    await _tap(tester, _key('event-save'));
    final event = events.created.single;
    expect(event.title, '友誼賽 vs 虛構友隊');
    expect(event.type, 'game');
    expect(event.startAt.toUtc(), draft.startAt.toUtc());
    expect(event.endAt!.toUtc(), draft.endAt.toUtc());
    expect(event.eligibility, ['team_player']);
    expect(_key('managed-event-status'), findsOneWidget);

    // Only the failed step is repeated; the event is not created again.
    expect(find.textContaining('活動已經建好了，不用重建'), findsOneWidget);
    await _tap(tester, _key('managed-event-game-retry'));
    expect(events.addedGames, [('event_4', 'game_9'), ('event_4', 'game_9')]);
    expect(events.created, hasLength(1));
    expect(_key('managed-event-game-retry'), findsNothing);
    expect(find.text('比賽 vs 虛構友隊'), findsOneWidget);
  });

  testWidgets('a league extra picks a known team and never asks about events',
      (tester) async {
    final games = FakeGames();
    await _open(tester, games, events: FakeEvents(fakeEvent()));
    await _tap(tester, _key('game-kind-league_extra'));
    expect(_key('game-opponent'), findsNothing);
    expect(find.textContaining('接著建活動'), findsNothing);
    await _tap(tester, _key('game-league-opponent'));
    await tester.tap(find.text('虛構乙隊').last);
    await tester.pumpAndSettle();
    await _fill(tester);
    await _tap(tester, find.text('建立比賽'));
    await _tap(tester, find.text('確定建立'));
    expect(games.sent.single.$1.toJson(), containsPair('kind', 'league_extra'));
    expect(games.sent.single.$1.opponent, '虛構乙隊');
    expect(_key('game-continue-event'), findsNothing);
    expect(find.text('完成'), findsOneWidget);
  });

  testWidgets('an unknown outcome is retried unchanged with the same key',
      (tester) async {
    final games = FakeGames()
      ..failures.addAll(const [
        ManualGameException('不確定', unknownOutcome: true),
        ManualGameException('這個時間已經有一場比賽了，請先看一下賽程。'),
      ]);
    await _open(tester, games);
    await tester.enterText(_key('game-opponent'), '虛構友隊');
    await _fill(tester);
    Future<void> send() async {
      await _tap(tester, find.text('建立比賽'));
      await _tap(tester, find.text('確定建立'));
    }

    await send();
    // Locked: changing the side is ignored until the outcome is known.
    await tester.tap(_key('game-side-away'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await send();
    expect(games.sent[1].$2, games.sent[0].$2);
    expect(games.sent[1].$1.home, isTrue);

    expect(games.reloads, 0);
    // A clear refusal unlocks the form; other content gets its own key.
    await _tap(tester, _key('game-side-away'));
    await send();
    expect(games.sent[2].$1.home, isFalse);
    expect(games.sent[2].$2, isNot(games.sent[0].$2));
    expect(_key('game-created'), findsOneWidget);
    expect(games.reloads, 1);
  });

  testWidgets('an unavailable server shows why and can be retried',
      (tester) async {
    await _open(tester, FakeGames()..optionFailures = 1);
    expect(find.text('新增比賽暫時無法使用，請稍後再試'), findsOneWidget);
    await _tap(tester, find.text('重試'));
    expect(_key('game-opponent'), findsOneWidget);
  });

  test('session client sends the key and explains failures', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client = SessionManualGameClient(api.session, random: Random(1));
    final draft = ManualGameDraft(
        kind: ManualGameKind.friendly,
        opponent: '虛構友隊',
        home: false,
        startAt: DateTime.utc(2026, 12, 27, 1),
        durationMinutes: 150,
        location: '虛構球場');
    final key = client.newKey();
    expect(key.length, inInclusiveRange(16, 200));

    transport.responses.add(const ApiResponse(200, {
      'opponents': ['虛構甲隊'],
      'locations': ['虛構球場'],
    }));
    expect((await client.options()).opponents, ['虛構甲隊']);
    transport.responses.add(const ApiResponse(201, {
      'game': {'id': 'game_9'},
      'idempotent_replay': false,
    }));
    expect(await client.create(draft, key), 'game_9');
    final (method, path, headers, body) = transport.calls.last;
    expect((method, path), ('POST', '/officer/games'));
    expect(headers['Idempotency-Key'], key);
    expect(body!['start_at'], '2026-12-27T01:00:00.000Z');
    expect(body['side'], 'away');

    for (final (status, code, message, unknown) in [
      (409, 'state_conflict', '這個時間已經有一場比賽了', false),
      (422, 'invalid_argument', '內容不正確', false),
      (503, 'unavailable', '暫時無法使用', false),
      (500, 'internal', '不會重複建立', true),
    ]) {
      transport.responses.add(ApiResponse(status, {
        'error': {'code': code}
      }));
      await expectLater(
        client.create(draft, key),
        throwsA(isA<ManualGameException>()
            .having((e) => e.message, 'message', contains(message))
            .having((e) => e.unknownOutcome, 'unknown', unknown)),
      );
    }
  });
}
