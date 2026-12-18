import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/foundation.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/main.dart' as entrypoint;
import 'package:ntubtob_portal/notification_center.dart';
import 'package:ntubtob_portal/officer_prereview.dart';
import 'package:ntubtob_portal/production_demo.dart';
import 'package:ntubtob_portal/push_permission.dart';

void main() {
  AppConfig config(ClientMode mode) => AppConfig.parse(
        flavor: mode == ClientMode.fake ? 'development' : 'staging',
        mode: mode.name,
        apiBaseUrl: mode == ClientMode.real ? 'https://example.invalid' : '',
        lineChannelId: mode == ClientMode.real ? '123456' : '',
        googleClientId: mode == ClientMode.real
            ? 'fixture-ios.apps.googleusercontent.com'
            : '',
        googleServerClientId: mode == ClientMode.real
            ? 'fixture-web.apps.googleusercontent.com'
            : '',
      );

  Future<void> pumpDemo(
    WidgetTester tester, {
    ProductionDemoProbe? probe,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProductionDemoApp(
        flavor: const FlavorConfig(AppFlavor.development),
        probe: probe,
        clock: () => DateTime.utc(2026, 10, 27, 0, 30),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        400,
        scrollable: find.byType(Scrollable).last,
      );
    } else {
      await tester.ensureVisible(finder);
    }
    await tester.pumpAndSettle();
  }

  Future<void> revealCalendar(WidgetTester tester, Finder finder) async {
    final scrollable = find.descendant(
        of: find.byType(ScheduleDiscoveryPage),
        matching: find.byWidgetPredicate((widget) =>
            widget is Scrollable &&
            widget.axisDirection == AxisDirection.down));
    await tester.scrollUntilVisible(finder, 240, scrollable: scrollable.first);
    await tester.pumpAndSettle();
  }

  testWidgets('fake preview supports mouse dragging on phone viewport',
      (tester) async {
    await pumpDemo(tester);
    tester.view.physicalSize = const Size(390, 844);
    await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
    await tester.pumpAndSettle();
    final home = find.byType(ListView).first;
    final controller = tester.widget<ListView>(home).controller!;
    expect(controller.offset, 0);
    await tester.drag(home, const Offset(0, -400),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  test('fake composition selects production demo and real stays bootstrap', () {
    final fake = entrypoint.composeRoot(config(ClientMode.fake));
    final real = entrypoint.composeRoot(config(ClientMode.real));

    expect(fake, isA<ProductionDemoApp>());
    expect(fake, isA<DemoApp>());
    expect(real, isA<BasicBootstrapApp>());
  });

  testWidgets('boots visibly fictional production Basic surface', (
    tester,
  ) async {
    await pumpDemo(tester);

    expect(
      find.byKey(const ValueKey('production-demo-fictional-banner')),
      findsOneWidget,
    );
    expect(find.text('虛構展示資料・不使用帳號・不連線'), findsOneWidget);
    expect(find.byType(BasicGamesView), findsOneWidget);
    expect(find.byKey(const ValueKey('game-game_901')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('account-data-status-entry')),
      findsOneWidget,
    );
    expect(
        find.byKey(const ValueKey('support-app-info-entry')), findsOneWidget);
    expect(find.byKey(const ValueKey('management-report-entry')), findsNothing);
  });

  testWidgets(
    'scenario controls cover Officer offline empty and error states',
    (tester) async {
      await pumpDemo(tester);

      await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('management-report-entry')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('demo-connectivity-offline')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('offline-read-only')), findsOneWidget);
      await reveal(tester, find.byKey(const ValueKey('game-game_901')));
      expect(
        tester
            .widget<InkWell>(find.byKey(const ValueKey('game-game_901')))
            .onTap,
        isNull,
      );

      await tester.tap(find.byKey(const ValueKey('demo-data-empty')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('games-empty')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('demo-data-error')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('production-demo-error')),
        findsOneWidget,
      );
      expect(find.byType(AuthStatePanel), findsOneWidget);
    },
  );

  testWidgets('production detail reads deterministic adapters only', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);

    await reveal(tester, find.byKey(const ValueKey('game-game_901')));
    final initialAttendanceReads = probe.attendanceReads;
    await tester.tap(find.byKey(const ValueKey('game-game_901')));
    await tester.pumpAndSettle();

    expect(find.byType(GameDetailPage), findsOneWidget);
    expect(find.byKey(const ValueKey('game-detail-metadata')), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(5));
    expect(probe.gameReads, 1);
    expect(probe.attendanceReads, initialAttendanceReads + 1);
    expect(probe.unexpectedTransportCalls, 0);

    await tester.tap(find.byKey(const ValueKey('reply-undecided')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    expect(probe.replyMutations, 1);
    expect(probe.attendanceReads, initialAttendanceReads + 2);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('home event badge replies in place and card opens details',
      (tester) async {
    await pumpDemo(tester);
    final card = find.byKey(const ValueKey('event-event_901'));
    await reveal(tester, card);
    final badge =
        find.descendant(of: card, matching: find.textContaining('我的回覆：'));
    await tester.ensureVisible(badge);
    await tester.pumpAndSettle();
    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(EventDetailPage), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '不參加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text('我的回覆：不參加')),
        findsOneWidget);
    await tester
        .tap(find.descendant(of: card, matching: find.text('虛構秋季交流活動')));
    await tester.pumpAndSettle();
    expect(find.byType(EventDetailPage), findsOneWidget);
  });

  testWidgets(
    'production demo Event keeps three-state Activities and linked Game single-source',
    (tester) async {
      final probe = ProductionDemoProbe();
      await pumpDemo(tester, probe: probe);

      await reveal(tester, find.byKey(const ValueKey('event-event_901')));
      expect(find.byKey(const ValueKey('event-event_901')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('event-event_901')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('activity-activity_901-reply-attending')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('activity-activity_903-reply-attending')),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey('activity-activity_903-game-reply-arriving_late'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('event-apply-all')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('event-reply-attending')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認回覆'));
      await tester.pumpAndSettle();
      expect(find.text('出席回覆已儲存。'), findsOneWidget);
      expect(find.text('我的回覆：參加'), findsWidgets);
      expect(probe.eventReplyMutations, 1);
      expect(probe.activityReplyMutations, 0);
      expect(probe.replyMutations, 0);
      expect(probe.lastApplyToActivities, isTrue);
      expect(probe.lastEventReply, EventAttendanceReply.attending);
      expect(
        probe.appliedOrdinaryActivityIds,
        {'activity_901', 'activity_902'},
      );

      await tester.tap(
        find.byKey(const ValueKey('activity-activity_901-reply-maybe')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認回覆'));
      await tester.pumpAndSettle();
      expect(probe.activityReplyMutations, 1);
      expect(probe.lastActivityReply, EventAttendanceReply.maybe);

      await tester.tap(
        find.byKey(
          const ValueKey('activity-activity_903-game-reply-attending'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認回覆'));
      await tester.pumpAndSettle();
      expect(probe.replyMutations, 1);
      expect(probe.eventReplyMutations, 1);
      expect(probe.unexpectedTransportCalls, 0);
    },
  );

  for (final fixture in [
    (
      value: ProductionDemoEventMutationFixture.failure,
      expected: '回覆未儲存，請稍後重試。',
    ),
    (
      value: ProductionDemoEventMutationFixture.uncertain,
      expected: '還不確定有沒有送出，請重新整理看看，先不要改選其他選項。',
    ),
  ]) {
    testWidgets(
      'production Event ${fixture.value.name} remains fictional and fail closed',
      (tester) async {
        final probe = ProductionDemoProbe();
        probe.eventMutationFixture = fixture.value;
        await pumpDemo(tester, probe: probe);
        await reveal(tester, find.byKey(const ValueKey('event-event_901')));
        await tester.tap(find.byKey(const ValueKey('event-event_901')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('event-reply-maybe')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('確認回覆'));
        await tester.pumpAndSettle();

        expect(find.text(fixture.expected), findsOneWidget);
        expect(find.text('出席回覆已儲存。'), findsNothing);
        expect(probe.eventReplyMutations, 1);
        expect(probe.unexpectedTransportCalls, 0);
      },
    );
  }

  testWidgets('production demo composes bounded member action scenarios',
      (tester) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    final home = tester.widget<BasicGamesView>(find.byType(BasicGamesView));
    expect(home.memberActionClock!(), DateTime.utc(2026, 10, 27, 0, 30));
    expect(
        find.byKey(const ValueKey('action-home-actionable')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-next-game-day')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('demo-data-resolved')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('action-home-resolved')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('demo-data-action-error')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('action-home-retryableError')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('demo-data-populated')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('demo-connectivity-offline')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('action-home-partialUnknown')),
      findsOneWidget,
    );
    expect(find.textContaining('回覆尚待確認'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('demo-data-empty')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('action-home-empty')));
    expect(find.byKey(const ValueKey('action-home-empty')), findsOneWidget);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('calendar connects a multi-day event across week rows',
      (tester) async {
    await pumpDemo(tester);
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect(find.byType(ScheduleDiscoveryPage), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-month-grid')), findsOneWidget);
    expect(find.text('列表'), findsNothing);
    expect(find.text('週'), findsNothing);
    expect(find.text('今天'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-search')), findsNothing);
    expect(find.byKey(const ValueKey('schedule-jump-today')), findsNothing);
    expect(find.byKey(const ValueKey('schedule-jump-next')), findsNothing);
    await revealCalendar(
        tester, find.byKey(const ValueKey('schedule-game-game_901')));
    expect(
        find.byKey(const ValueKey('schedule-game-game_901')), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-event-event_901-2026-11-07')),
        findsOneWidget);

    final nextPeriod = find.byKey(const ValueKey('schedule-next-period'));
    await tester.ensureVisible(nextPeriod);
    await tester.pumpAndSettle();
    await tester.tap(nextPeriod);
    await tester.pumpAndSettle();
    for (final day in [12, 13, 14, 15]) {
      final weekStart = day < 14 ? '07' : '14';
      final bar =
          find.byKey(ValueKey('calendar-span-event_903-2026-12-$weekStart'));
      final span = tester.getRect(bar);
      expect(span.height, 2);
      final cell = find.byKey(ValueKey('schedule-day-2026-12-$day'));
      expect(
          tester.getCenter(cell).dx, inInclusiveRange(span.left, span.right));
      expect(span.bottom, lessThanOrEqualTo(tester.getRect(cell).bottom));
      expect(
          find.descendant(
              of: cell, matching: find.byIcon(Icons.event_note_outlined)),
          findsOneWidget);
    }
    for (final day in [12, 13, 14, 15]) {
      final date = '2026-12-$day';
      final dateButton = find.byKey(ValueKey('schedule-day-$date'));
      await tester.ensureVisible(dateButton);
      await tester.tap(dateButton);
      await tester.pumpAndSettle();
      final event = find.byKey(ValueKey('calendar-event-event_903-$date'));
      await revealCalendar(tester, event);
      expect(find.descendant(of: event, matching: find.text('虛構十二月冬季訓練')),
          findsOneWidget);
      expect(find.textContaining(day == 12 ? '開始・跨日活動' : '跨日活動・接續'),
          findsOneWidget);
      if (day == 15) expect(find.textContaining('結束'), findsOneWidget);
    }
    await tester
        .tap(find.byKey(const ValueKey('calendar-event-event_903-2026-12-15')));
    await tester.pumpAndSettle();
    expect(find.byType(EventDetailPage), findsOneWidget);
  });

  testWidgets('schedule discovery distinguishes empty and offline cached views',
      (tester) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);

    await tester.tap(find.byKey(const ValueKey('demo-data-empty')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('home-tab-schedule')));
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('schedule-month-grid')), findsOneWidget);
    await revealCalendar(
        tester, find.byKey(const ValueKey('schedule-day-no-games')));
    expect(find.byKey(const ValueKey('schedule-day-no-games')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-games')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('demo-data-populated')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('demo-connectivity-offline')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('home-tab-schedule')));
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect(find.text('目前離線'), findsOneWidget);
    final gameReads = probe.gameReads;
    final attendanceReads = probe.attendanceReads;
    final replyMutations = probe.replyMutations;
    final nov7 = find.byKey(const ValueKey('schedule-day-2026-11-07'));
    await tester.ensureVisible(nov7);
    await tester.pumpAndSettle();
    await tester.tap(nov7);
    await tester.pumpAndSettle();
    final cachedGame = find.byKey(const ValueKey('schedule-game-game_901'));
    await revealCalendar(tester, cachedGame);
    await tester.tap(cachedGame);
    await tester.pumpAndSettle();
    expect(find.byType(CachedGameDetailPage), findsOneWidget);
    expect(probe.gameReads, gameReads);
    expect(probe.attendanceReads, attendanceReads);
    expect(probe.replyMutations, replyMutations);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('production calendar shows game days and returns to today',
      (tester) async {
    await pumpDemo(tester);

    await reveal(tester, find.byKey(const ValueKey('home-tab-schedule')));
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('schedule-next-period')),
    );
    await tester.pumpAndSettle();

    expect(find.text('2026 年 12 月'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('schedule-day-2026-12-05')),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(ListView).first,
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('schedule-game-game_903')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('schedule-game-game_904')),
      findsOneWidget,
    );

    await tester.drag(
      find.byType(ListView).first,
      const Offset(0, 900),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('schedule-day-2026-12-06')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('schedule-day-2026-12-06')),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(ListView).first,
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('schedule-day-no-games')),
      findsOneWidget,
    );
    final todayButton = find.byKey(const ValueKey('schedule-today'));
    await tester.ensureVisible(todayButton);
    await tester.pumpAndSettle();
    await tester.tap(todayButton);
    await tester.pumpAndSettle();
    // "Today" is the demo clock (2026-10-27), not the wall clock.
    expect(find.text('2026 年 10 月'), findsOneWidget);
  });

  testWidgets('production account surface is reachable without transport', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-data-status-entry')));
    await tester.pumpAndSettle();

    expect(find.byType(AccountDataStatusPage), findsOneWidget);
    expect(
      find.byKey(const ValueKey('account-data-provenance')),
      findsOneWidget,
    );
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets(
      'production demo opens loaded notification detail without transport', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    await reveal(tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();

    expect(find.textContaining('未讀 3 則'), findsOneWidget);
    // Every unread item the badge counts is on the first page.
    for (final title in ['虛構賽事提醒', '虛構十一月活動邀請', '虛構十二月賽程公告']) {
      expect(find.text(title), findsOneWidget);
    }
    await tester.tap(find.text('虛構賽事提醒'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationDetailPage), findsOneWidget);
    expect(find.text('這是展示用的未讀通知。'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('未讀 2 則'), findsOneWidget);
    await tester.tap(find.text('全部已讀'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未讀 0 則'), findsOneWidget);
    final badges = tester.widgetList<Badge>(find.descendant(
        of: find.byKey(const ValueKey('home-tab-notifications')),
        matching: find.byType(Badge)));
    expect(badges, isNotEmpty);
    expect(badges.every((badge) => !badge.isLabelVisible), isTrue);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets(
      'future fixtures cover November December and independent event replies',
      (tester) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    final home = tester.widget<BasicGamesView>(find.byType(BasicGamesView));
    expect(home.games, hasLength(5));
    expect(
        home.games
            .every((game) => game.startAt.isAfter(DateTime.utc(2026, 10, 27))),
        isTrue);
    final events = await home.api.events();
    expect(events, hasLength(3));
    expect(
        events.every(
            (event) => event.startAt.isAfter(DateTime.utc(2026, 10, 27))),
        isTrue);
    await home.api.replyToEvent('event_902', EventAttendanceReply.attending,
        applyToActivities: false, online: true);
    expect((await home.api.event('event_902')).attendance!.ownReply,
        EventAttendanceReply.attending);
    expect((await home.api.event('event_901')).attendance!.ownReply, isNull);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets(
      'demo report filters historical replies and opens personal history',
      (tester) async {
    await pumpDemo(tester);
    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('management-report-entry')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('attendance-overview-game_901')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-rate-filter')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('report-filter-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-rate-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最低 100%').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-apply-filters')));
    await tester.pumpAndSettle();
    expect(find.text('目前沒有符合條件的待追蹤球員。'), findsOneWidget);
    expect(find.text('本場待追蹤 1 人・符合篩選 0 人'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-rate-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('至少回覆 1 場').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-history-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('前 5 場').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-apply-filters')));
    await tester.pumpAndSettle();
    expect(find.text('觀察前 5 場・至少回覆 1 場'), findsOneWidget);
    await tester.tap(find.text('鄭宇翔'));
    await tester.pumpAndSettle();
    expect(find.text('參賽回覆概況'), findsOneWidget);
    expect(find.text('前 20 場'), findsOneWidget);
    expect(find.text('最近回覆'), findsOneWidget);
  });

  testWidgets('demo hides past games and ended events using its clock',
      (tester) async {
    await tester.pumpWidget(ProductionDemoApp(
        flavor: const FlavorConfig(AppFlavor.development),
        clock: () => DateTime.utc(2027, 1, 1)));
    await tester.pumpAndSettle();
    final home = tester.widget<BasicGamesView>(find.byType(BasicGamesView));
    expect(home.games, isEmpty);
    expect(await home.api.events(), isEmpty);
  });

  for (final officer in [false, true]) {
    testWidgets('game detail links exact report only for officer=$officer',
        (tester) async {
      final probe = ProductionDemoProbe();
      await pumpDemo(tester, probe: probe);
      if (officer) {
        await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
      await tester.pumpAndSettle();
      // A short phone-like viewport puts the tracking section well below
      // the fold, where a lazy list would not have built it yet.
      await tester.binding.setSurfaceSize(const Size(400, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.tap(find.byKey(const ValueKey('game-game_901')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('game-officer-coarse')),
          officer ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('game-officer-fine')),
          officer ? findsOneWidget : findsNothing);
      if (officer) {
        // The tracking section is built and loaded before the shortcut is
        // tapped, so the jump lands once instead of growing underneath.
        expect(probe.reportReads, 1);
        final scrollable = tester.state<ScrollableState>(find
            .ancestor(
                of: find.byKey(const ValueKey('game-detail-header')),
                matching: find.byType(Scrollable))
            .first);
        final offsets = <double>[];
        void record() => offsets.add(scrollable.position.pixels);
        scrollable.position.addListener(record);
        await tester
            .tap(find.byKey(const ValueKey('game-officer-jump-tracking')));
        await tester.pumpAndSettle();
        scrollable.position.removeListener(record);
        for (var i = 1; i < offsets.length; i++) {
          expect(offsets[i], greaterThanOrEqualTo(offsets[i - 1]));
        }
        await tester.pumpAndSettle();
        expect(find.text('虛構校友隊 vs 範例友隊'), findsOneWidget);
        expect(find.text('待追蹤').hitTestable(), findsWidgets);
        expect(probe.reportReads, 1);
        final fine = find.byKey(const ValueKey('game-officer-fine'));
        await tester.ensureVisible(fine);
        await tester.pumpAndSettle();
        await tester.tap(fine);
        await tester.pumpAndSettle();
        expect(find.text('守備配置'), findsOneWidget);
      } else {
        expect(probe.reportReads, 0);
      }
      expect(probe.unexpectedTransportCalls, 0);
    });
  }

  testWidgets('officer overview compares multiple games and opens the report',
      (tester) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    final tab = find.byKey(const ValueKey('home-tab-reports'));
    expect(tab, findsNothing);
    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    await tester.tap(tab);
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('attendance-overview-game_901'));
    final second = find.byKey(const ValueKey('attendance-overview-game_902'));
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    expect(find.descendant(of: first, matching: find.textContaining('❓')),
        findsOneWidget);
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(find.byType(CanonicalManagementReportsPage), findsOneWidget);
    expect(find.byKey(const ValueKey('officer-report-ready')), findsOneWidget);
    expect(find.byKey(const ValueKey('lineup-lab-entry')), findsOneWidget);
    expect(find.text('虛構校友隊 vs 示意來賓隊'), findsOneWidget);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('production demo opens the shared support page without transport',
      (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('support-app-info-entry')));
    await tester.pumpAndSettle();

    expect(find.text('支援與 App 資訊'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-version-metadata')), findsOneWidget);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('production demo resolves an authorized game destination', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    await reveal(tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();

    expect(find.text('虛構場地異動'), findsNothing);
    await tester.tap(find.text('載入更多'));
    await tester.pumpAndSettle();
    final initialAttendanceReads = probe.attendanceReads;
    await tester.tap(find.text('虛構場地異動'));
    await tester.pumpAndSettle();

    expect(find.byType(GameDetailPage), findsOneWidget);
    expect(find.byKey(const ValueKey('game-detail-metadata')), findsOneWidget);
    expect(probe.gameReads, 1);
    expect(probe.attendanceReads, initialAttendanceReads + 1);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('Officer reaches online production report with fake data only', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);

    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('management-report-entry')));
    await tester.tap(find.byKey(const ValueKey('management-report-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(AttendanceOverviewPage), findsOneWidget);
    final overviewReads = probe.reportReads;

    await tester
        .tap(find.byKey(const ValueKey('attendance-overview-game_901')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('officer-report-ready')), findsOneWidget);
    expect(find.text('已回覆'), findsOneWidget);
    expect(find.text('劉品安'), findsOneWidget);
    expect(probe.reportReads, overviewReads + 1);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('notifications off: startup prompt, lasting banner, officer list',
      (tester) async {
    await pumpDemo(tester);
    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('push-permission-banner')), findsNothing);

    await reveal(tester, find.byKey(const ValueKey('demo-push-off')));
    await tester.tap(find.byKey(const ValueKey('demo-push-off')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('push-permission-prompt')), findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('push-permission-prompt-later')));
    await tester.pumpAndSettle();

    // Dismissing the prompt keeps the reminder on home.
    expect(
        find.byKey(const ValueKey('push-permission-banner')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('push-permission-enable')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('push-permission-banner')), findsNothing);
    expect(find.text('已開啟通知'), findsOneWidget);

    await reveal(
        tester, find.byKey(const ValueKey('push-permission-overview-entry')));
    await tester
        .tap(find.byKey(const ValueKey('push-permission-overview-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(PushPermissionOverviewPage), findsOneWidget);
    expect(find.text('3 人收不到推播'), findsOneWidget);
    expect(find.byKey(const ValueKey('push-permission-person_9101')),
        findsOneWidget);
  });

  testWidgets('Officer reminds one tracked player about this game', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('management-report-entry')));
    await tester.tap(find.byKey(const ValueKey('management-report-entry')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('attendance-overview-game_901')));
    await tester.pumpAndSettle();

    final remind = find.byWidgetPredicate((widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith('tracking-remind-'));
    await reveal(tester, remind.first);
    await tester.tap(remind.first);
    await tester.pumpAndSettle();

    expect(find.byType(OfficerNotificationPublishingPage), findsOneWidget);
    expect(find.byKey(const ValueKey('publishing-recipient')), findsOneWidget);
    expect(find.byKey(const ValueKey('publishing-person-id')), findsNothing);
    // A linked game fixes the title to date, time and opponent.
    expect(
        find.byKey(const ValueKey('publishing-fixed-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('publishing-title')), findsNothing);
    expect(
        find.byKey(const ValueKey('publishing-push-preview')), findsOneWidget);
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('publishing-preview')), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('publishing-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('publishing-preview-result')),
        findsOneWidget);
    await tester
        .ensureVisible(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.tap(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('publishing-confirm')), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('publishing-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('已預約成功'), findsOneWidget);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('a game reminder notification offers the reply inline', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    await reveal(tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();

    final inline =
        find.byKey(const ValueKey('notification-game-notification_905'));
    expect(inline, findsOneWidget);
    expect(
        find.descendant(
            of: inline, matching: find.byType(NextAuthorizedGameCard)),
        findsOneWidget);
    // A notification without a game destination gets no inline card.
    expect(find.byKey(const ValueKey('notification-game-notification_901')),
        findsNothing);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets(
      'Officer report opens the session-local Lineup Lab only from attendees',
      (tester) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('management-report-entry')));
    await tester.tap(find.byKey(const ValueKey('management-report-entry')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('attendance-overview-game_901')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('attendance-insights')), findsOneWidget);
    expect(find.text('晚到😅 · 1 人'), findsOneWidget);
    expect(find.text('本場待追蹤 1 人・符合篩選 1 人'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();
    expect(find.text('本次規劃草稿・關閉後不保留，不會正式提交或分享。'), findsOneWidget);
    expect(find.byKey(const ValueKey('lineup-warning')), findsOneWidget);
    expect(
        tester
            .widget<Semantics>(
                find.byKey(const ValueKey('lineup-decision-counts')))
            .properties
            .label,
        '先發 0/9・缺 9 人・候補／未安排 1 人・尚未回覆 1 人');
    await tester.tap(find.text('細排'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lineup-empty-slot-9')), findsOneWidget);
    expect(find.byKey(const ValueKey('lineup-empty-slot-1')), findsOneWidget);
    expect(find.text('謝明哲'), findsNothing);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('production Lineup Lab composes ten-player empty fine draft',
      (tester) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);
    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('management-report-entry')));
    await tester.tap(find.byKey(const ValueKey('management-report-entry')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('attendance-overview-game_902')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('lineup-warning')), findsOneWidget);
    expect(
        tester
            .widget<Semantics>(
                find.byKey(const ValueKey('lineup-decision-counts')))
            .properties
            .label,
        '先發 0/9・缺 9 人・候補／未安排 11 人・尚未回覆 0 人');
    await tester.tap(find.text('細排'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('候補／未安排 11'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('lineup-reserve-fictional-ready-9')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lineup-reserve-fictional-ready-9')),
        findsOneWidget);
    expect(probe.unexpectedTransportCalls, 0);
  });

  testWidgets('Officer offline report uses preloaded in-memory cache', (
    tester,
  ) async {
    final probe = ProductionDemoProbe();
    await pumpDemo(tester, probe: probe);

    await tester.tap(find.byKey(const ValueKey('demo-persona-officer')));
    await tester.tap(find.byKey(const ValueKey('demo-connectivity-offline')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('management-report-entry')));
    await tester.tap(find.byKey(const ValueKey('management-report-entry')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('attendance-overview-game_901')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('officer-report-offlineCached')),
      findsOneWidget,
    );
    expect(find.text('目前離線，只能查看'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();
    expect(find.textContaining('離線唯讀來源可能過期'), findsOneWidget);
    expect(find.byKey(const ValueKey('lineup-warning')), findsOneWidget);
    expect(probe.reportReads, 0);
    expect(probe.unexpectedTransportCalls, 0);
  });
}
