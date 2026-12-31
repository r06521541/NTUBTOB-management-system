import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/event_management.dart';
import 'package:ntubtob_portal/integration.dart';

import 'basic_app_test.dart' show QueueTransport, apiFor;

final _start = DateTime.utc(2090, 12, 25, 3);

ManagedEvent fakeEvent({
  String status = 'draft',
  int version = 1,
  List<ManagedActivity> activities = const [],
}) =>
    ManagedEvent(
      id: 'event_4',
      title: '虛構尾牙',
      type: 'meal',
      status: status,
      startAt: _start,
      version: version,
      eligibility: const ['team_player'],
      activities: activities,
    );

class FakeEvents implements EventManagementClient {
  FakeEvents(this.event);

  ManagedEvent event;
  final calls = <String>[];
  final created = <EventDraft>[];
  final sentRequestIds = <String>[];
  final sentConfirmations = <String>[];
  var failNextSend = false;
  var schedule = <Game>[];
  final addedGames = <(String, String)>[];
  final gameFailures = <EventActionException>[];
  final cancelled = <(String, List<String>)>[];
  final cancelFailures = <EventActionException>[];
  final deleteFailures = <EventActionException>[];
  var _ids = 0;

  @override
  String newRequestId() => 'request-${++_ids}';

  @override
  Future<List<ManagedEvent>> list() async {
    calls.add('list');
    return [event];
  }

  @override
  Future<ManagedEvent> get(String eventId) async {
    calls.add('get');
    return event;
  }

  @override
  Future<ManagedEvent> create(EventDraft draft) async {
    calls.add('create');
    created.add(draft);
    return event;
  }

  @override
  Future<ManagedEvent> update(ManagedEvent current, EventDraft draft) async {
    calls.add('update');
    return event;
  }

  @override
  Future<ManagedEvent> publish(String eventId) async {
    calls.add('publish');
    return event = fakeEvent(status: 'published', version: 2);
  }

  @override
  Future<ManagedEvent> cancel(String eventId,
      {required String requestId, List<String> gameIds = const []}) async {
    calls.add('cancel');
    cancelled.add((requestId, gameIds));
    if (cancelFailures.isNotEmpty) throw cancelFailures.removeAt(0);
    return event = fakeEvent(status: 'cancelled', version: 3);
  }

  @override
  Future<void> deleteDraft(String eventId) async {
    calls.add('delete');
    if (deleteFailures.isNotEmpty) throw deleteFailures.removeAt(0);
  }

  @override
  Future<ManagedEvent> addActivity(String eventId, ActivityDraft draft) async {
    calls.add('addActivity');
    return event;
  }

  @override
  Future<List<Game>> games() async => schedule;

  @override
  Future<ManagedEvent> addGame(String eventId, String gameId) async {
    addedGames.add((eventId, gameId));
    if (gameFailures.isNotEmpty) throw gameFailures.removeAt(0);
    return event = fakeEvent(status: event.status, activities: [
      ...event.activities,
      ManagedActivity(
          id: 'activity_9',
          title: '比賽 vs 虛構友隊',
          type: 'game',
          startAt: _start,
          linkedGameId: gameId),
    ]);
  }

  @override
  Future<ManagedEvent> updateActivity(
      String eventId, String activityId, ActivityDraft draft) async {
    calls.add('updateActivity');
    return event;
  }

  @override
  Future<ManagedEvent> changeActivity(
      String eventId, String activityId, String action) async {
    calls.add('changeActivity:$activityId:$action');
    return event = fakeEvent(status: event.status);
  }

  @override
  Future<EventNotificationPreview> previewNotification(String eventId) async {
    calls.add('preview');
    return const EventNotificationPreview(
      type: 'event_published',
      recipientCount: 12,
      revision:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      confirmationText: 'NOTIFY 12',
    );
  }

  @override
  Future<int> sendNotification(String eventId, EventNotificationPreview preview,
      String requestId) async {
    calls.add('send');
    sentRequestIds.add(requestId);
    sentConfirmations.add(preview.confirmationText);
    if (failNextSend) {
      failNextSend = false;
      throw const EventActionException('連線中斷，結果不明。請重新整理確認後再操作。',
          unknownOutcome: true);
    }
    return preview.recipientCount;
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final (level, visible) in [
    (AccessLevel.basic, false),
    (AccessLevel.officer, true),
    (AccessLevel.admin, true),
  ]) {
    testWidgets('活動管理 in 我的 for ${level.name}: $visible', (tester) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      await tester.pumpWidget(MaterialApp(
        home: BasicGamesView(
          api: api,
          person: Person('person_8', 'Officer', const ['games:read'],
              accessLevel: level),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          eventManagement: FakeEvents(fakeEvent()),
        ),
      ));
      await tester.tap(find.byKey(const ValueKey('home-tab-account')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('event-management-entry')),
          visible ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('a new event is saved as a draft with the chosen fields',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = FakeEvents(fakeEvent());
    await tester
        .pumpWidget(MaterialApp(home: EventManagementPage(client: client)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('managed-event_4')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('event-create')));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('event-save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('event-title')), '虛構尾牙');
    await tester.tap(find.byKey(const ValueKey('event-type-meal')));
    await tester.tap(find.byKey(const ValueKey('event-eligibility-affiliate')));
    await tester.tap(find.byKey(const ValueKey('event-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await _tapVisible(tester, save);
    expect(client.created, hasLength(1));
    final draft = client.created.single;
    expect(draft.title, '虛構尾牙');
    expect(draft.type, 'meal');
    expect(draft.eligibility, ['team_player', 'affiliate']);
    expect(draft.toJson()['start_at'], endsWith('Z'));
    await tester.pumpAndSettle();
    // Saving opens the new draft.
    expect(find.byKey(const ValueKey('managed-event-status')), findsOneWidget);
  });

  testWidgets('publishing and cancelling each need a second tap',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = FakeEvents(fakeEvent());
    await tester.pumpWidget(MaterialApp(
        home: ManagedEventPage(client: client, eventId: 'event_4')));
    await tester.pumpAndSettle();

    final publish = find.byKey(const ValueKey('managed-event-publish'));
    await _tapVisible(tester,
        find.descendant(of: publish, matching: find.byType(OutlinedButton)));
    expect(client.calls, isNot(contains('publish')));
    expect(find.text('再次確認，發布'), findsOneWidget);
    await _tapVisible(tester, find.text('再次確認，發布'));
    expect(client.calls, contains('publish'));
    expect(find.text('已發布'), findsOneWidget);

    await _tapVisible(tester, find.text('取消這個活動'));
    expect(client.calls, isNot(contains('cancel')));
    await _tapVisible(tester, find.text('再次確認，取消活動'));
    expect(client.calls, contains('cancel'));
    expect(find.text('已取消'), findsOneWidget);
    expect(find.byKey(const ValueKey('managed-event-cancel')), findsNothing);
  });

  testWidgets(
      'notifying teammates previews, needs two taps and retries with the same request',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = FakeEvents(fakeEvent(status: 'published', version: 2))
      ..failNextSend = true;
    await tester.pumpWidget(MaterialApp(
        home: ManagedEventPage(client: client, eventId: 'event_4')));
    await tester.pumpAndSettle();

    await _tapVisible(
        tester, find.byKey(const ValueKey('managed-event-notify-preview')));
    expect(find.text('「活動已發布」將通知 12 人'), findsOneWidget);
    await _tapVisible(tester, find.text('通知 12 位隊友'));
    expect(client.calls, isNot(contains('send')));
    await _tapVisible(tester, find.text('再次確認，送出通知'));
    // The first send's outcome is unknown; the retry reuses its request id.
    await _tapVisible(tester, find.text('通知 12 位隊友'));
    await _tapVisible(tester, find.text('再次確認，送出通知'));

    expect(client.sentRequestIds, hasLength(2));
    expect(client.sentRequestIds[0], client.sentRequestIds[1]);
    expect(client.sentConfirmations, ['NOTIFY 12', 'NOTIFY 12']);
    expect(find.text('已通知 12 位隊友'), findsOneWidget);
  });

  testWidgets('activities can be moved and deleted from their menu',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = FakeEvents(fakeEvent(activities: [
      ManagedActivity(
          id: 'activity_1', title: '集合', type: 'gathering', startAt: _start),
      ManagedActivity(
          id: 'activity_2', title: '晚餐', type: 'meal', startAt: _start),
    ]));
    await tester.pumpWidget(MaterialApp(
        home: ManagedEventPage(client: client, eventId: 'event_4')));
    await tester.pumpAndSettle();

    await _tapVisible(
        tester, find.byKey(const ValueKey('managed-activity_2-menu')));
    expect(find.text('上移'), findsOneWidget);
    expect(find.text('下移'), findsNothing);
    await tester.tap(find.text('刪除'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('changeActivity:activity_2:delete'));
    expect(find.text('這個活動沒有分行程。'), findsOneWidget);
  });

  testWidgets('a game is picked from the schedule and follows the game',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Game game(String id, DateTime start, {bool invited = true}) =>
        Game(id, start, 150, '虛構球場', '臺大', '虛構友隊', invited: invited);
    final client = FakeEvents(fakeEvent(status: 'published', activities: [
      ManagedActivity(
          id: 'activity_1',
          title: '比賽 vs 虛構甲隊',
          type: 'game',
          startAt: _start,
          linkedGameId: 'game_1'),
    ]))
      ..schedule = [
        game('game_1', _start),
        game('game_2', DateTime.utc(2000)),
        game('game_3', _start, invited: false),
      ]
      ..gameFailures
          .add(const EventActionException('不確定有沒有加入', unknownOutcome: true));
    await tester.pumpWidget(MaterialApp(
        home: ManagedEventPage(client: client, eventId: 'event_4')));
    await tester.pumpAndSettle();
    expect(find.textContaining('活動裡的比賽不會取消'), findsOneWidget);
    // It cannot be edited here, only moved or taken out.
    await _tapVisible(tester, find.text('比賽 vs 虛構甲隊'));
    expect(find.text('編輯行程'), findsNothing);
    await _tapVisible(
        tester, find.byKey(const ValueKey('managed-activity_1-menu')));
    expect(find.text('移出活動'), findsOneWidget);
    expect(find.text('刪除'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await _tapVisible(
        tester, find.byKey(const ValueKey('managed-activity-add')));
    expect(find.byKey(const ValueKey('activity-type-game')), findsNothing);
    await _tapVisible(tester, find.byKey(const ValueKey('activity-add-game')));
    // Neither the game already inside nor one that started.
    expect(find.byKey(const ValueKey('event-game-game_1')), findsNothing);
    expect(find.byKey(const ValueKey('event-game-game_2')), findsNothing);
    expect(find.textContaining('邀請發出後隊友才能回覆'), findsOneWidget);
    final pick = find.byKey(const ValueKey('event-game-game_3'));
    await _tapVisible(tester, pick);
    expect(pick, findsOneWidget, reason: 'a failure can be repeated');
    await _tapVisible(tester, pick);
    expect(client.addedGames, [('event_4', 'game_3'), ('event_4', 'game_3')]);
    expect(find.text('比賽 vs 虛構友隊'), findsOneWidget);
  });

  test('a game must lie entirely within the event', () {
    DateTime at(int hour, [int minute = 0]) =>
        DateTime.utc(2090, 1, 17, hour, minute);
    expect(eventCoversGame(at(5), at(8), at(5), at(8)), isTrue);
    expect(eventCoversGame(at(5), at(8), at(4, 59), at(7)), isFalse);
    expect(eventCoversGame(at(5), at(8), at(6), at(8, 1)), isFalse);
    // Without an end: the rest of that day in Taipei, which ends at 16:00 UTC.
    expect(eventCoversGame(at(5), null, at(15, 59), at(18)), isTrue);
    expect(eventCoversGame(at(5), null, at(16), at(18)), isFalse);
    expect(eventCoversGame(at(5), null, at(4), at(7)), isFalse);
  });

  testWidgets('only games within the event are offered', (tester) async {
    final client = FakeEvents(fakeEvent())
      ..schedule = [
        Game('game_1', DateTime.utc(2090, 1, 17, 5), 150, '虛構球場', '臺大', '虛構甲隊'),
        // Starts within the event but ends after it.
        Game(
            'game_2', DateTime.utc(2090, 1, 17, 11), 150, '虛構球場', '臺大', '虛構乙隊'),
      ];
    Future<void> open(DateTime start, DateTime? end) async {
      await tester.pumpWidget(MaterialApp(
        home: EventGamePickerPage(
          key: UniqueKey(),
          client: client,
          event: ManagedEvent(
              id: 'event_4',
              title: '虛構活動',
              type: 'game',
              status: 'draft',
              startAt: start,
              endAt: end,
              version: 1,
              eligibility: const ['team_player'],
              activities: const []),
        ),
      ));
      await tester.pumpAndSettle();
    }

    final inside = find.byKey(const ValueKey('event-game-game_1'));
    final outside = find.byKey(const ValueKey('event-game-game_2'));
    await open(DateTime.utc(2090, 1, 17, 5), DateTime.utc(2090, 1, 17, 12));
    expect(inside, findsOneWidget);
    expect(outside, findsNothing);
    await open(DateTime.utc(2090, 1, 17, 5), null);
    expect(outside, findsOneWidget);

    await open(DateTime.utc(2090, 2, 1), DateTime.utc(2090, 2, 2));
    expect(find.textContaining('請先回活動頁'), findsOneWidget);
    client.schedule = [];
    await open(DateTime.utc(2090, 2, 1), DateTime.utc(2090, 2, 2));
    expect(find.text('賽程上沒有其他還沒開打的比賽。'), findsOneWidget);
  });

  testWidgets('an event made for a game must cover it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gameStart = DateTime.utc(2090, 1, 17, 5);
    final gameEnd = DateTime.utc(2090, 1, 17, 7, 30);
    Future<bool> canSave(DateTime start, DateTime? end) async {
      await tester.pumpWidget(MaterialApp(
        home: EventEditorPage(
          key: UniqueKey(),
          client: FakeEvents(fakeEvent()),
          initial: EventDraft(
              title: '虛構友誼賽',
              type: 'game',
              startAt: start,
              endAt: end,
              eligibility: const ['team_player']),
          mustCover: (start: gameStart, end: gameEnd),
        ),
      ));
      await tester.pumpAndSettle();
      final ok = tester
              .widget<FilledButton>(find.byKey(const ValueKey('event-save')))
              .onPressed !=
          null;
      expect(find.byKey(const ValueKey('event-game-outside')),
          ok ? findsNothing : findsOneWidget);
      return ok;
    }

    const minute = Duration(minutes: 1);
    expect(await canSave(gameStart, gameEnd), isTrue);
    expect(await canSave(gameStart, null), isTrue);
    expect(await canSave(gameStart.add(minute), gameEnd), isFalse);
    expect(await canSave(gameStart, gameEnd.subtract(minute)), isFalse);
  });

  test('a cancelled game may start before the next 16:30 notice', () {
    // 16:30 in Taipei is 08:30 UTC.
    final before = DateTime.utc(2026, 12, 25, 8, 29);
    final after = DateTime.utc(2026, 12, 25, 8, 30);
    final evening = DateTime.utc(2026, 12, 25, 11);
    final nextMorning = DateTime.utc(2026, 12, 26, 1);
    final nextEvening = DateTime.utc(2026, 12, 26, 11);
    expect(cancelledWithoutNotice(evening, before), isFalse);
    expect(cancelledWithoutNotice(evening, after), isTrue);
    expect(cancelledWithoutNotice(nextMorning, after), isTrue);
    expect(cancelledWithoutNotice(nextEvening, after), isFalse);
    // Just after midnight in Taipei, still the day before in UTC.
    final midnight = DateTime.utc(2026, 12, 25, 16, 1);
    expect(cancelledWithoutNotice(nextMorning, midnight), isTrue);
    expect(cancelledWithoutNotice(nextEvening, midnight), isFalse);
  });

  testWidgets('friendlies are only cancelled with the event when ticked',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ManagedActivity game(int id, {bool friendly = true}) => ManagedActivity(
        id: 'activity_$id',
        title: '比賽 vs 虛構$id隊',
        type: 'game',
        startAt: _start,
        linkedGameId: 'game_$id',
        cancellableFriendly: friendly);
    final client = FakeEvents(fakeEvent(
        status: 'published',
        activities: [game(1), game(2), game(3, friendly: false)]))
      ..cancelFailures.addAll(const [
        EventActionException('結果不明', unknownOutcome: true),
        EventActionException('狀態變了'),
      ]);
    await tester.pumpWidget(MaterialApp(
        home: ManagedEventPage(client: client, eventId: 'event_4')));
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('cancel-game-game_1'));
    final second = find.byKey(const ValueKey('cancel-game-game_2'));
    bool ticked(Finder finder) =>
        tester.widget<CheckboxListTile>(finder).value!;
    expect(find.byKey(const ValueKey('cancel-game-game_3')), findsNothing);
    expect((ticked(first), ticked(second)), (false, false));

    await _tapVisible(tester, first);
    await _tapVisible(tester, find.text('取消活動和 1 場友誼賽'));
    // Another choice asks for both taps again.
    await _tapVisible(tester, second);
    expect(find.textContaining('再次確認，一併取消'), findsNothing);
    await _tapVisible(tester, second);
    Future<void> send() async {
      await _tapVisible(tester, find.text('取消活動和 1 場友誼賽'));
      await _tapVisible(tester, find.text('再次確認，一併取消 1 場友誼賽'));
    }

    await send();
    expect(ticked(first), isTrue);
    await send();
    expect(client.cancelled[1].$1, client.cancelled[0].$1);
    expect(client.cancelled[1].$2, ['game_1']);

    // A clear refusal cancelled nothing; the games are chosen again.
    expect(ticked(first), isFalse);
    await _tapVisible(tester, find.text('取消這個活動'));
    await _tapVisible(tester, find.text('再次確認，取消活動'));
    expect(client.cancelled[2].$1, isNot(client.cancelled[0].$1));
    expect(client.cancelled[2].$2, isEmpty);
    expect(find.text('已取消'), findsOneWidget);
  });

  testWidgets('only a draft can be deleted, with two taps', (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = FakeEvents(fakeEvent())
      ..deleteFailures
          .add(const EventActionException('不確定', unknownOutcome: true));
    await tester
        .pumpWidget(MaterialApp(home: EventManagementPage(client: client)));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byKey(const ValueKey('managed-event_4')));

    await _tapVisible(tester, find.text('刪除這個草稿'));
    expect(client.calls, isNot(contains('delete')));
    await _tapVisible(tester, find.text('再次確認，刪除草稿'));
    expect(find.byType(ManagedEventPage), findsOneWidget);
    await _tapVisible(tester, find.text('刪除這個草稿'));
    await _tapVisible(tester, find.text('再次確認，刪除草稿'));
    expect(client.calls.where((call) => call == 'delete'), hasLength(2));
    // Back on the list, which was read again.
    expect(find.byType(ManagedEventPage), findsNothing);
    expect(client.calls.last, 'list');

    client.event = fakeEvent(status: 'published');
    await _tapVisible(tester, find.byKey(const ValueKey('managed-event_4')));
    expect(find.byKey(const ValueKey('managed-event-delete')), findsNothing);
  });

  test('session client deletes drafts and explains refusals', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client =
        SessionEventManagementClient(api.session, loadGames: api.games);
    transport.responses.add(const ApiResponse(204, null));
    await client.deleteDraft('event_4');
    final (method, path, _, body) = transport.calls.last;
    expect((method, path, body), ('DELETE', '/officer/events/event_4', null));
    for (final (status, message) in [(409, '已經發布'), (405, '暫時無法使用')]) {
      transport.responses.add(ApiResponse(status, const {
        'error': {'code': 'any'}
      }));
      await expectLater(
          client.deleteDraft('event_4'),
          throwsA(isA<EventActionException>()
              .having((e) => e.message, 'message', contains(message))));
    }
  });

  test('cancelling names games only when some were chosen', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client =
        SessionEventManagementClient(api.session, loadGames: api.games);
    for (final (games, body, message) in [
      (<String>[], {'request_id': 'app-fixed'}, '重新整理後再試'),
      (
        ['game_9'],
        {
          'request_id': 'app-fixed',
          'cancel_game_ids': ['game_9'],
        },
        '都沒有取消'
      ),
    ]) {
      transport.responses.add(const ApiResponse(409, {
        'error': {'code': 'state_conflict'}
      }));
      await expectLater(
          client.cancel('event_4', requestId: 'app-fixed', gameIds: games),
          throwsA(isA<EventActionException>()
              .having((e) => e.message, 'message', contains(message))));
      expect(transport.calls.last.$4, body);
    }
    final activity = {
      'activity_id': 'activity_1',
      'title': '比賽 vs 虛構友隊',
      'activity_type': 'game',
      'start_at': '2026-12-25T03:00:00Z',
      'end_at': null,
      'linked_game_id': 'game_9',
    };
    expect(ManagedActivity.fromJson(activity).cancellableFriendly, isFalse);
    expect(
        ManagedActivity.fromJson({...activity, 'cancellable_friendly': true})
            .cancellableFriendly,
        isTrue);
  });

  test('session client adds games and explains failures', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client =
        SessionEventManagementClient(api.session, loadGames: api.games);
    transport.responses.add(const ApiResponse(201, {
      'event': {
        'event_id': 'event_4',
        'title': '虛構友誼賽',
        'event_type': 'game',
        'status': 'draft',
        'start_at': '2026-12-25T03:00:00Z',
        'end_at': null,
        'published_at': null,
        'version': 2,
        'eligibility': ['team_player'],
        'activities': [
          {
            'activity_id': 'activity_1',
            'title': '比賽 vs 虛構友隊',
            'activity_type': 'game',
            'start_at': '2026-12-25T03:00:00Z',
            'end_at': null,
            'linked_game_id': 'game_9',
          }
        ],
      }
    }));
    final event = await client.addGame('event_4', 'game_9');
    expect(event.hasGame('game_9'), isTrue);
    final (method, path, _, sent) = transport.calls.last;
    expect((method, path), ('POST', '/officer/events/event_4/games'));
    expect(sent!.keys, unorderedEquals(['game_id', 'request_id']));
    for (final (status, message) in [
      (404, '加入比賽暫時無法使用'),
      (409, '可能已開打或取消'),
      (403, '只有幹部'),
    ]) {
      transport.responses.add(ApiResponse(status, const {
        'error': {'code': 'any'}
      }));
      await expectLater(
          client.addGame('event_4', 'game_9'),
          throwsA(isA<EventActionException>()
              .having((e) => e.message, 'message', contains(message))));
    }
  });

  test('session client sends officer event bodies with request ids', () async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    final client = SessionEventManagementClient(api.session,
        loadGames: api.games, random: Random(1));
    final body = {
      'event': {
        'event_id': 'event_4',
        'title': '虛構尾牙',
        'event_type': 'meal',
        'status': 'published',
        'start_at': '2026-12-25T03:00:00Z',
        'end_at': null,
        'published_at': '2026-12-20T03:00:00Z',
        'version': 2,
        'eligibility': ['team_player'],
        'activities': [],
      }
    };
    transport.responses.add(ApiResponse(200, body));
    final event = await client.publish('event_4');
    expect(event.isPublished, isTrue);
    var (method, path, _, sent) = transport.calls.last;
    expect((method, path), ('POST', '/officer/events/event_4/publish'));
    expect(sent!['request_id'], startsWith('app-'));

    transport.responses.add(const ApiResponse(200, {
      'recipient_count': 12,
      'replayed': false,
    }));
    await client.sendNotification(
        'event_4',
        const EventNotificationPreview(
          type: 'event_published',
          recipientCount: 12,
          revision:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          confirmationText: 'NOTIFY 12',
        ),
        'app-fixed');
    (method, path, _, sent) = transport.calls.last;
    expect(path, '/officer/events/event_4/notification');
    expect(sent!['typed_confirmation'], 'NOTIFY 12');
    expect(sent['request_id'], 'app-fixed');

    transport.responses.add(const ApiResponse(409, {
      'error': {'code': 'state_conflict'}
    }));
    await expectLater(
      client.cancel('event_4', requestId: 'app-fixed'),
      throwsA(isA<EventActionException>()
          .having((error) => error.message, 'message', contains('重新整理'))),
    );
  });
}
