import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/app_theme.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/foundation.dart';
import 'package:ntubtob_portal/production_demo.dart';

void main() {
  Future<void> pumpHome(WidgetTester tester, {DateTime? now}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProductionDemoApp(
      flavor: const FlavorConfig(AppFlavor.development),
      clock: () => now ?? DateTime.utc(2026, 10, 27, 0, 30),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('home prioritizes tasks and next game on a phone',
      (tester) async {
    await pumpHome(tester);
    expect(find.byKey(const ValueKey('demo-persona-basic')), findsNothing);
    expect(
        find.byKey(const ValueKey('account-data-status-entry')), findsNothing);
    expect(find.byType(MemberActionHome).hitTestable(), findsOneWidget);
    expect(
        tester
            .getSemantics(find.byKey(const ValueKey('action-home-count')))
            .label,
        '已確認 2 場待回覆');
    expect(find.byKey(const ValueKey('home-next-game-day')), findsOneWidget);
    expect(find.byKey(const ValueKey('action-home-open-nearest')).hitTestable(),
        findsOneWidget);
    expect(find.byKey(const ValueKey('action-home-reply-game_903')),
        findsOneWidget);
    expect(find.textContaining('僅評估'), findsNothing);
    expect(
        find.descendant(
            of: find.byType(MemberActionHome),
            matching: find.textContaining('已載入')),
        findsNothing);
    expect(find.byType(NextAuthorizedGameCard).hitTestable(), findsOneWidget);
    expect(find.widgetWithText(AppStatusBadge, '未定🤔'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('home-next-game-day')),
            matching: find.textContaining('11/7')),
        findsOneWidget);
    expect(find.textContaining('undecided'), findsNothing);
    expect(find.textContaining('Friday'), findsNothing);
    expect(find.textContaining('Saturday'), findsNothing);
    expect(
      tester.getTopLeft(find.byType(MemberActionHome)).dy,
      lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('game-game_901'))).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('home shows date and time first for each doubleheader entry',
      (tester) async {
    await pumpHome(tester, now: DateTime.utc(2026, 12, 1));
    final first = find.byKey(const ValueKey('game-game_903'));
    final second = find.byKey(const ValueKey('game-game_904'));
    final day = find.byKey(const ValueKey('home-next-game-day'));
    expect(find.descendant(of: day, matching: find.text('下一個比賽日')),
        findsOneWidget);
    expect(
        find.descendant(of: day, matching: find.text('雙重賽')), findsOneWidget);
    String clock(int hour, int minute) {
      final local = DateTime.utc(2026, 12, 5, hour, minute).toLocal();
      return '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
    }

    for (final (game, start) in [
      (first, DateTime.utc(2026, 12, 5, 5, 30)),
      (second, DateTime.utc(2026, 12, 5, 8)),
    ]) {
      expect(find.descendant(of: day, matching: game), findsOneWidget);
      expect(
          find.descendant(
              of: game, matching: find.text(clock(start.hour, start.minute))),
          findsOneWidget);
    }
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(second).dy));
    expect(find.descendant(of: first, matching: find.text('尚未回覆❓')),
        findsOneWidget);
    expect(find.descendant(of: second, matching: find.text('不到❌')),
        findsOneWidget);
    expect(find.text('示意猛虎隊 vs 虛構校友隊'), findsOneWidget);
    for (final entry in [(first, 'game_903'), (second, 'game_904')]) {
      await tester.ensureVisible(entry.$1);
      await tester.tap(entry.$1);
      await tester.pumpAndSettle();
      expect(tester.widget<GameDetailPage>(find.byType(GameDetailPage)).gameId,
          entry.$2);
      Navigator.of(tester.element(find.byType(GameDetailPage))).pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('doubleheader demo keeps the other game unanswered after a reply',
      (tester) async {
    await pumpHome(tester);
    await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
    await tester.pumpAndSettle();
    final scenario = find.byKey(const ValueKey('demo-data-doubleheader'));
    await tester.ensureVisible(scenario);
    await tester.pumpAndSettle();
    await tester.tap(scenario);
    await tester.pumpAndSettle();

    final count = find.byKey(const ValueKey('action-home-count'));
    final first = find.byKey(const ValueKey('game-game_903'));
    final second = find.byKey(const ValueKey('game-game_904'));
    Finder status(Finder game, String label) =>
        find.descendant(of: game, matching: find.text(label));
    expect(tester.getSemantics(count).label, '已確認 2 場待回覆');
    expect(status(first, '尚未回覆❓'), findsOneWidget);
    expect(status(second, '尚未回覆❓'), findsOneWidget);
    final option = find.byKey(const ValueKey('home-option-game_904-attending'));
    ChoiceChip chip(Finder finder) => tester.widget<ChoiceChip>(finder);
    expect(chip(option).selected, isFalse);
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(find.byType(GameDetailPage), findsNothing);
    final sheet = find.byKey(const ValueKey('home-reply-sheet'));
    expect(find.descendant(of: sheet, matching: find.text('範例海豚隊 vs 虛構校友隊')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('home-reply-same-day-game_903')),
            matching: find.textContaining('示意猛虎隊 vs 虛構校友隊')),
        findsOneWidget);
    expect(
        chip(find.byKey(const ValueKey('home-reply-option-attending')))
            .selected,
        isTrue);
    await tester.tap(find.byKey(const ValueKey('home-reply-confirm')));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(count).label, '已確認 1 場待回覆');
    expect(status(first, '尚未回覆❓'), findsOneWidget);
    expect(status(second, '能到⭕'), findsOneWidget);
    expect(chip(option).selected, isTrue);
    expect(
        chip(find.byKey(const ValueKey('home-option-game_903-attending')))
            .selected,
        isFalse);
  });

  testWidgets('later home game opens reply dialog and updates the task count',
      (tester) async {
    await pumpHome(tester, now: DateTime.utc(2026, 11, 12));
    final game = find.byKey(const ValueKey('home-upcoming-game_903'));
    final status = find.descendant(of: game, matching: find.text('尚未回覆❓'));
    final count = find.byKey(const ValueKey('action-home-count'));
    expect(tester.getSemantics(count).label, '已確認 1 場待回覆');
    await tester.scrollUntilVisible(game, 300);
    await tester.pumpAndSettle();
    await tester.ensureVisible(status);
    await tester.pumpAndSettle();
    await tester.tap(status);
    await tester.pumpAndSettle();
    final dialog = find.byKey(const ValueKey('home-reply-sheet'));
    expect(dialog, findsOneWidget);
    expect(find.byType(GameDetailPage), findsNothing);
    expect(find.descendant(of: dialog, matching: find.text('場地未定')),
        findsOneWidget);
    final date =
        find.descendant(of: dialog, matching: find.textContaining('12月5日'));
    final matchup =
        find.descendant(of: dialog, matching: find.text('示意猛虎隊 vs 虛構校友隊'));
    expect(tester.getTopLeft(date).dy, lessThan(tester.getTopLeft(matchup).dy));
    expect(tester.widget<Text>(date).style!.fontSize!,
        greaterThan(tester.widget<Text>(matchup).style!.fontSize!));
    await tester.tap(find.byKey(const ValueKey('home-reply-option-attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(of: game, matching: find.text('能到⭕')), findsOneWidget);
    await tester.scrollUntilVisible(count, -300);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(count).label, '已確認 0 場待回覆');
  });

  testWidgets('my account opens existing account pages and returns home',
      (tester) async {
    await pumpHome(tester);
    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    expect(find.byType(MemberActionHome), findsNothing);
    await tester.tap(find.byKey(const ValueKey('account-data-status-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(AccountDataStatusPage), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-tab-games')));
    await tester.pumpAndSettle();
    expect(find.byType(MemberActionHome), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'phone bottom navigation shows consistent page titles and keeps the calendar month',
      (tester) async {
    await pumpHome(tester);
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.widgetWithText(AppPageTitle, '嗨，虛構一般使用者'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect(find.byType(ScheduleDiscoveryPage), findsOneWidget);
    expect(find.widgetWithText(AppPageTitle, '行事曆'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('schedule-next-period')));
    await tester.pumpAndSettle();
    final month = tester
        .widget<Text>(find.byKey(const ValueKey('schedule-period-label')))
        .data!;
    expect(find.byKey(const ValueKey('home-tab-events')), findsNothing);
    expect(find.text('活動行程'), findsNothing);
    expect(find.byKey(const ValueKey('home-tab-notifications')).hitTestable(),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();
    expect(find.textContaining('通知中心'), findsOneWidget);
    expect(find.widgetWithText(AppPageTitle, '通知中心'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppPageTitle, '我的'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-schedule')));
    await tester.pumpAndSettle();
    expect(find.text(month), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-tab-games')));
    await tester.pumpAndSettle();
    expect(find.byType(MemberActionHome), findsOneWidget);
    final event = find.byKey(const ValueKey('event-event_901'));
    await tester.scrollUntilVisible(event, 250);
    await tester.pumpAndSettle();
    expect(find.text('球隊活動'), findsOneWidget);
    expect(event, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collapsed demo settings preserve offline and empty scenarios',
      (tester) async {
    await pumpHome(tester);
    await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('demo-persona-basic')), findsOneWidget);
    await tester
        .ensureVisible(find.byKey(const ValueKey('demo-connectivity-offline')));
    await tester.tap(find.byKey(const ValueKey('demo-connectivity-offline')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('demo-data-empty')));
    await tester.tap(find.byKey(const ValueKey('demo-data-empty')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline-read-only')), findsOneWidget);
    expect(find.byKey(const ValueKey('games-empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
