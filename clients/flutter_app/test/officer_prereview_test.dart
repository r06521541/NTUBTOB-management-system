import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/app_theme.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/officer_prereview.dart';

class ReportTransport implements ApiTransport {
  final calls = <(String, String)>[];
  ApiResponse response = ApiResponse(200, {
    'game_id': 'game_44',
    'generated_at': '2026-08-18T12:00:00Z',
    'observation': {
      'history_games': 8,
      'history_limit': 12,
      'minimum_response_rate': 60,
    },
    'attending': [
      {
        'person_id': 'person_1',
        'display_name': '已出席',
        'reply': 'attending',
        'member_number': 18,
      }
    ],
    'not_attending': [
      {'person_id': 'person_3', 'display_name': '不出席', 'reply': 'not_attending'}
    ],
    'not_yet_replied': [
      {
        'person_id': 'person_2',
        'display_name': '尚未回覆',
        'observed_replies': 7,
        'observed_games': 8,
        'response_rate': 88,
        'participation_rate': 63,
        'nonparticipation_rate': 25,
      }
    ],
  });

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> headers = const {},
      Map<String, dynamic>? body}) async {
    calls.add((method, path));
    return response;
  }
}

Map<String, dynamic> reportError(String code, {bool retryable = false}) => {
      'error': {
        'code': code,
        'message': 'safe',
        'request_id': 'request',
        'retryable': retryable,
        'retry_after_seconds': null,
        'field_errors': [],
      }
    };

class FailingWriteStore extends MemoryStore {
  bool failNextWrite = false;

  @override
  Future<void> write(String key, String value) async {
    if (failNextWrite) {
      failNextWrite = false;
      throw const NetworkException();
    }
    await super.write(key, value);
  }
}

Future<BasicApi> reportApi(ReportTransport transport) async {
  final store = MemoryStore();
  final session = SessionController(transport, store, 'install', SecureIds());
  await session.accept(const SessionEnvelope(
    accessToken: 'access',
    refreshToken: 'refresh-token-with-at-least-32-characters',
    sessionId: 'session',
    expiresIn: 900,
  ));
  return BasicApi(session, store, 'install', SecureIds());
}

SingleGameReportUiModel reportWithId(String id) {
  final source = DeterministicFakeOfficerReportRepository.fictionalReport;
  return SingleGameReportUiModel(
    gameId: id,
    gameLabel: '賽事 $id',
    generatedAt: source.generatedAt,
    historyGames: source.historyGames,
    historyLimit: source.historyLimit,
    minimumResponseRate: source.minimumResponseRate,
    attending: source.attending,
    notAttending: source.notAttending,
    notYetReplied: source.notYetReplied,
  );
}

SingleGameReportUiModel emptyReport() => SingleGameReportUiModel(
      gameId: 'empty',
      gameLabel: '空白賽事',
      generatedAt: DateTime.utc(2026),
      historyGames: 0,
      historyLimit: 12,
      minimumResponseRate: 60,
      attending: const [],
      notAttending: const [],
      notYetReplied: const [],
    );

SingleGameReportUiModel lineupReport({
  String gameId = 'lineup-quality',
  int attending = 10,
  int unanswered = 1,
}) =>
    SingleGameReportUiModel(
      gameId: gameId,
      gameLabel: 'Lineup quality',
      generatedAt: DateTime.utc(2026),
      historyGames: 1,
      historyLimit: 12,
      minimumResponseRate: 60,
      attending: List.generate(
        attending,
        (index) => ReportParticipantUiModel(
          id: 'quality-$index',
          displayName: 'Quality $index',
          memberNumber: index + 1,
          reply: index == attending - 1
              ? AttendanceReply.leavingEarly
              : AttendanceReply.attending,
        ),
      ),
      notAttending: const [],
      notYetReplied: List.generate(
        unanswered,
        (index) => NotYetRepliedUiModel(
          id: 'unanswered-$index',
          displayName: 'Unanswered $index',
          observedReplies: 0,
          observedGames: 1,
          responseRate: 0,
          participationRate: 0,
          nonparticipationRate: 0,
        ),
      ),
    );

SingleGameReportUiModel largeBoundedReport() {
  final source = DeterministicFakeOfficerReportRepository.fictionalReport;
  return SingleGameReportUiModel(
    gameId: 'large',
    gameLabel: '大型報表',
    generatedAt: source.generatedAt,
    historyGames: source.historyGames,
    historyLimit: source.historyLimit,
    minimumResponseRate: source.minimumResponseRate,
    attending: List.generate(
      200,
      (index) => ReportParticipantUiModel(
        id: 'person-$index',
        displayName: '員' * 120,
      ),
    ),
    notAttending: const [],
    notYetReplied: const [],
  );
}

OfficerReportController controllerFor({
  OfficerReportPresentationPort? repository,
  InMemoryPrincipalOfficerReportCache? cache,
  LineupSummaryCopyPort? copyPort,
}) =>
    OfficerReportController(
      repository: repository ?? DeterministicFakeOfficerReportRepository(),
      cache: cache ?? InMemoryPrincipalOfficerReportCache(),
      lineupSummaryCopyPort: copyPort ?? RecordingLineupCopyPort(),
    );

Future<OfficerReportController> pumpLineupLab(
  WidgetTester tester,
  SingleGameReportUiModel report, {
  bool offline = false,
  bool fine = true,
  LineupSummaryCopyPort? copyPort,
}) async {
  tester.view.physicalSize = const Size(1600, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = controllerFor(copyPort: copyPort);
  await controller.applyFreshPrincipal(
    principalId: 'officer',
    reportReadGrant: const ManagementReportReadGrant.granted(),
  );
  controller
    ..report = report
    ..state = offline
        ? OfficerReportViewState.offlineCached
        : OfficerReportViewState.ready;
  await tester.pumpWidget(
    MaterialApp(home: OfficerReportPanel(controller: controller)),
  );
  await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
  await tester.pumpAndSettle();
  if (fine) {
    await tester.tap(find.text('細排'));
    await tester.pumpAndSettle();
  }
  return controller;
}

class RecordingLineupCopyPort implements LineupSummaryCopyPort {
  final summaries = <String>[];
  bool failNext = false;

  @override
  Future<void> copy(String summary) async {
    if (failNext) {
      failNext = false;
      throw StateError('fictional clipboard failure');
    }
    summaries.add(summary);
  }
}

void main() {
  testWidgets(
      'drag handle reorders real slots then DH and undo synchronize summary',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report);
    final draft = controller.lineupDraftFor(report);
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool[0]);
    draft.assignFieldPosition(LineupFieldPosition.catcher, draft.pool[1]);
    draft.assignFieldPosition(LineupFieldPosition.firstBase, draft.pool[2]);
    for (var slot = 1; slot <= 3; slot++) {
      draft.assignBattingSlot(slot, draft.pool[slot - 1]);
    }
    await tester.tap(find.text('粗排'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('細排'));
    await tester.pumpAndSettle();
    final from = tester.getCenter(find.byKey(const ValueKey('lineup-drag-1')));
    final target = tester.getRect(find.byKey(const ValueKey('lineup-slot-3')));
    final to = target.center + Offset(0, target.height / 4);
    await tester.timedDragFrom(from, to - from, const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(draft.battingOrder[3]?.id, 'quality-0');
    expect(draft.battingOrder[1]?.id, 'quality-1');
    await tester
        .ensureVisible(find.byKey(const ValueKey('lineup-position-DH')));
    await tester.tap(find.byKey(const ValueKey('lineup-position-DH')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('lineup-position-DH-player-quality-1')));
    await tester.pumpAndSettle();
    expect(draft.battingOrder[3], isNull);
    expect(draft.nonBattingPitcher?.id, 'quality-0');
    await tester
        .ensureVisible(find.byKey(const ValueKey('lineup-summary-text')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<SelectableText>(
                find.byKey(const ValueKey('lineup-summary-text')))
            .data,
        contains('投手：Quality 0 #1'));
    await tester.tap(find.byKey(const ValueKey('lineup-undo')));
    await tester.pumpAndSettle();
    expect(draft.nonBattingPitcher, isNull);
    expect(draft.battingOrder[3]?.id, 'quality-0');
    expect(
        draft.fieldAssignments[LineupFieldPosition.catcher]?.id, 'quality-1');
  });

  testWidgets('replied players open personal details and clear on lost report',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-replied-quality-0')));
    await tester.pumpAndSettle();
    expect(find.text('球員回覆概況'), findsOneWidget);
    await controller.applyFreshPrincipal(
        principalId: 'other',
        reportReadGrant: const ManagementReportReadGrant.denied());
    await tester.pumpAndSettle();
    expect(find.text('報表內容已更新或關閉，請返回重新開啟。'), findsOneWidget);
  });

  test('dragging batting slots preserves gaps and undo restores assignments',
      () {
    final draft =
        LineupDraft.fromReport(lineupReport(attending: 3, unanswered: 0));
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool[0]);
    draft.assignFieldPosition(LineupFieldPosition.catcher, draft.pool[1]);
    draft.assignBattingSlot(1, draft.pool[0]);
    draft.assignBattingSlot(3, draft.pool[1]);
    final before = LineupDraft.copy(draft);
    draft.moveBattingSlot(1, 4);
    expect(draft.battingOrder[4]?.id, 'quality-0');
    expect(draft.battingOrder[2]?.id, 'quality-1');
    expect(draft.hasUniqueBattingOrder, isTrue);
    draft.restoreFrom(before);
    expect(draft.battingOrder[1]?.id, 'quality-0');
    expect(draft.battingOrder[3]?.id, 'quality-1');
    expect(draft.battingOrder[4], isNull);
  });

  testWidgets('replacement and undo preserve original pitcher and batting',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report);
    final draft = controller.lineupDraftFor(report);
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);
    final pitcher = find.byKey(const ValueKey('lineup-position-P'));
    await tester.ensureVisible(pitcher);
    await tester.pumpAndSettle();
    await tester.tap(pitcher);
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('lineup-position-P-player-quality-1')));
    await tester.pumpAndSettle();
    expect(
        draft.fieldAssignments[LineupFieldPosition.pitcher]?.id, 'quality-1');
    expect(draft.battingOrder[1], isNull);
    await tester.tap(find.byKey(const ValueKey('lineup-undo')));
    await tester.pumpAndSettle();
    expect(
        draft.fieldAssignments[LineupFieldPosition.pitcher]?.id, 'quality-0');
    expect(draft.battingOrder[1]?.id, 'quality-0');
  });

  test('attendance insights use only loaded report counts and honest labels',
      () {
    final report = DeterministicFakeOfficerReportRepository.fictionalReport;
    final insights = AttendanceInsights(report);

    expect(insights.attending, 1);
    expect(insights.unavailable, 0);
    expect(insights.unanswered, 1);
    expect(insights.responsePercent, 50);
    expect(insights.availabilityPercent, 100);
    expect(insights.isSmallSample, isTrue);
    expect(insights.callout(offline: true), contains('可能不是最新'));
    expect(insights.callout(offline: false), contains('樣本很少'));
  });

  test('lineup draft starts fine empty and enforces Web assignment invariants',
      () {
    final report = SingleGameReportUiModel(
      gameId: 'lineup',
      gameLabel: 'Lineup',
      generatedAt: DateTime.utc(2026),
      historyGames: 1,
      historyLimit: 12,
      minimumResponseRate: 60,
      attending: List.generate(
        10,
        (index) => ReportParticipantUiModel(
          id: 'attending-$index',
          displayName: '出席 $index',
        ),
      ),
      notAttending: const [
        ReportParticipantUiModel(id: 'unavailable', displayName: '不出席'),
      ],
      notYetReplied: const [
        NotYetRepliedUiModel(
          id: 'unanswered',
          displayName: '未回覆',
          observedReplies: 0,
          observedGames: 1,
          responseRate: 0,
          participationRate: 0,
          nonparticipationRate: 0,
        ),
      ],
    );
    final draft = LineupDraft.fromReport(report);
    expect(draft.battingOrder, isEmpty);
    expect(draft.reserves, hasLength(10));
    expect(draft.missingStarterCount, 9);
    expect(draft.unansweredCount, 1);
    expect(draft.isReady, isFalse);
    expect(
        draft.pool.map((player) => player.id), isNot(contains('unavailable')));

    final ready = LineupDraft.fromReport(
      lineupReport(attending: 10, unanswered: 0),
    );
    expect(ready.isReady, isFalse);
    expect(ready.missingStarterCount, 9);
    expect(ready.reserves, hasLength(10));
    ready.assignFieldPosition(LineupFieldPosition.pitcher, ready.pool[0]);
    ready.assignFieldPosition(LineupFieldPosition.catcher, ready.pool[0]);
    expect(ready.fieldAssignments[LineupFieldPosition.pitcher], isNull);
    expect(
        ready.fieldAssignments[LineupFieldPosition.catcher]!.id, 'quality-0');
    expect(ready.hasUniqueFieldAssignments, isTrue);
    ready.assignBattingSlot(1, ready.pool[0]);
    ready.assignBattingSlot(2, ready.pool[0]);
    expect(ready.battingOrder[1], isNull);
    expect(ready.battingOrder[2]!.id, 'quality-0');
    expect(ready.hasUniqueBattingOrder, isTrue);
    ready.assignFieldPosition(LineupFieldPosition.catcher, null);
    expect(ready.battingOrder, isEmpty);
    ready.assignFieldPosition(LineupFieldPosition.pitcher, ready.pool[1]);
    ready.assignBattingSlot(1, ready.pool[1]);
    ready.assignFieldPosition(
        LineupFieldPosition.designatedHitter, ready.pool[2]);
    expect(ready.nonBattingPitcher!.id, 'quality-1');
    expect(ready.battingOrder, isEmpty);
    expect(ready.hasUniqueFieldAssignments, isTrue);
    expect(ready.hasUniqueBattingOrder, isTrue);

    final complete = LineupDraft.fromReport(
      lineupReport(attending: 10, unanswered: 0),
    );
    for (var index = 0; index < 9; index++) {
      complete.assignFieldPosition(
          LineupFieldPosition.values[index], complete.pool[index]);
      complete.assignBattingSlot(index + 1, complete.pool[index]);
    }
    expect(complete.battingOrder, hasLength(9));
    expect(complete.isReady, isTrue);
    expect(complete.hasUniqueFieldAssignments, isTrue);
    expect(complete.hasUniqueBattingOrder, isTrue);
  });

  test(
      'Web selection transitions move players, remove displaced batters and retain uncertain reserves',
      () {
    final base = lineupReport(attending: 3, unanswered: 0);
    const uncertain = ReportParticipantUiModel(
        id: 'uncertain', displayName: '待確認', reply: AttendanceReply.undecided);
    final report = SingleGameReportUiModel(
      gameId: base.gameId,
      gameLabel: base.gameLabel,
      generatedAt: base.generatedAt,
      historyGames: base.historyGames,
      historyLimit: base.historyLimit,
      minimumResponseRate: base.minimumResponseRate,
      attending: base.attending,
      notAttending: const [uncertain],
      notYetReplied: const [],
    );
    final draft = LineupDraft.fromReport(report);
    final a = draft.pool[0], b = draft.pool[1];
    expect(draft.reserves, contains(uncertain));
    expect(draft.coarsePool, isNot(contains(uncertain)));
    draft.assignCoarseRole(uncertain, CoarseLineupRole.pitcher);
    draft.assignFieldPosition(LineupFieldPosition.pitcher, uncertain);
    expect(draft.coarseRoles, isEmpty);
    expect(draft.fieldAssignments, isEmpty);
    draft.assignFieldPosition(LineupFieldPosition.catcher, a);
    draft.assignBattingSlot(1, a);
    draft.assignFieldPosition(LineupFieldPosition.firstBase, a);
    expect(draft.fieldAssignments[LineupFieldPosition.catcher], isNull);
    expect(draft.battingOrder[1], a);
    draft.assignFieldPosition(LineupFieldPosition.firstBase, b);
    expect(draft.battingOrder, isEmpty);
    expect(draft.reserves, contains(a));
    draft.assignBattingSlot(2, b);
    draft.assignBattingSlot(4, b);
    expect(draft.battingOrder.keys, [4]);
    draft.assignFieldPosition(LineupFieldPosition.firstBase, null);
    expect(draft.battingOrder, isEmpty);
  });

  testWidgets(
      'field menu separates assigned players and hides ineligible replies',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report);
    final draft = controller.lineupDraftFor(report);
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool.first);
    final target = find.byKey(const ValueKey('lineup-position-C'));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(find.text('未排'), findsOneWidget);
    expect(find.text('已排'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Quality 1'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Quality 0・投手'), findsOneWidget);
    final unassigned = tester
        .getTopLeft(
            find.byKey(const ValueKey('lineup-position-C-player-quality-1')))
        .dy;
    final assigned = tester
        .getTopLeft(
            find.byKey(const ValueKey('lineup-position-C-player-quality-0')))
        .dy;
    expect(unassigned, lessThan(assigned));
    await tester
        .tap(find.byKey(const ValueKey('lineup-position-C-player-quality-0')));
    await tester.pumpAndSettle();
    expect(draft.fieldAssignments[LineupFieldPosition.pitcher], isNull);
    expect(
        draft.fieldAssignments[LineupFieldPosition.catcher]?.id, 'quality-0');
  });

  testWidgets(
      'DH updates pitcher batting and early-leave summary without restoring old slots',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report);
    final draft = controller.lineupDraftFor(report);
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);
    draft.assignFieldPosition(LineupFieldPosition.catcher, draft.pool[2]);
    draft.assignBattingSlot(2, draft.pool[2]);
    final dh = find.byKey(const ValueKey('lineup-position-DH'));
    await tester.ensureVisible(dh);
    await tester.pumpAndSettle();
    await tester.tap(dh);
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('lineup-position-DH-player-quality-1')));
    await tester.pumpAndSettle();
    expect(draft.battingOrder[1], isNull);
    expect(draft.battingOrder[2]?.id, 'quality-2');
    expect(draft.battingCandidates.map((player) => player.id),
        isNot(contains('quality-0')));
    final summary = find.byKey(const ValueKey('lineup-summary-text'));
    await tester.ensureVisible(summary);
    await tester.pumpAndSettle();
    var text = tester.widget<SelectableText>(summary).data!;
    expect(text, contains('1棒：—'));
    expect(text, contains('2棒：Quality 2 #3（C・早走）'));
    expect(text, contains('尚未排入打序：Quality 1 #2（DH）'));
    expect(text, contains('投手：Quality 0 #1'));
    await tester.ensureVisible(dh);
    await tester.pumpAndSettle();
    await tester.tap(dh);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-position-clear')));
    await tester.pumpAndSettle();
    expect(draft.battingOrder[1], isNull);
    expect(draft.battingOrder[2]?.id, 'quality-2');
    expect(draft.battingCandidates.map((player) => player.id),
        contains('quality-0'));
    await tester.ensureVisible(summary);
    await tester.pumpAndSettle();
    text = tester.widget<SelectableText>(summary).data!;
    expect(text, isNot(contains('投手：Quality 0 #1')));
    expect(text, contains('尚未排入打序：Quality 0 #1（P）'));
  });

  testWidgets(
      'Lineup Lab starts fine empty with nine independently selectable slots',
      (tester) async {
    await pumpLineupLab(
      tester,
      lineupReport(attending: 8, unanswered: 2),
    );

    expect(find.byKey(const ValueKey('lineup-warning')), findsOneWidget);
    expect(
        tester
            .widget<Semantics>(
                find.byKey(const ValueKey('lineup-decision-counts')))
            .properties
            .label,
        '先發 0/9・缺 9 人・候補／未安排 8 人・尚未回覆 2 人');
    for (var slot = 1; slot <= 9; slot++) {
      expect(find.byKey(ValueKey('lineup-slot-$slot')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('lineup-empty-slot-9')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('lineup-batting-select-1')), findsOneWidget);
  });

  test('an unpositioned batter becomes the DH while no DH is set', () {
    final draft = LineupDraft.fromReport(
      lineupReport(attending: 4, unanswered: 0),
    );
    final [pitcher, catcher, bench, other] = draft.pool;
    draft.assignFieldPosition(LineupFieldPosition.pitcher, pitcher);
    draft.assignFieldPosition(LineupFieldPosition.catcher, catcher);

    expect(draft.canBatAsDesignatedHitter, isTrue);
    expect(draft.battingCandidates, containsAll([pitcher, catcher, bench]));
    draft.assignBattingSlot(3, bench);
    expect(draft.fieldAssignments[LineupFieldPosition.designatedHitter], bench);
    expect(draft.battingOrder[3], bench);
    expect(draft.nonBattingPitcher, pitcher);
    expect(draft.battingCandidates, isNot(contains(pitcher)));
    expect(draft.battingCandidates, isNot(contains(other)));
    draft.assignBattingSlot(4, other);
    expect(draft.battingOrder[4], isNull);

    final batting = LineupDraft.fromReport(
      lineupReport(attending: 3, unanswered: 0),
    );
    final [ace, _, spare] = batting.pool;
    batting.assignFieldPosition(LineupFieldPosition.pitcher, ace);
    batting.assignBattingSlot(1, ace);
    expect(batting.canBatAsDesignatedHitter, isTrue);
    expect(batting.battingCandidates, contains(spare));
    batting.assignBattingSlot(2, spare);
    expect(batting.battingOrder[2], spare);
    expect(
        batting.fieldAssignments[LineupFieldPosition.designatedHitter], spare);
    expect(batting.battingOrder[1], isNull);
    expect(batting.nonBattingPitcher, ace);
    expect(batting.canBatAsDesignatedHitter, isFalse);
  });

  test('coarse fine and all resets have isolated Web parity boundaries', () {
    final draft = LineupDraft.fromReport(
      lineupReport(attending: 3, unanswered: 0),
    );
    draft.assignCoarseRole(draft.pool[0], CoarseLineupRole.pitcher);
    draft.assignFieldPosition(LineupFieldPosition.catcher, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);

    draft.resetCoarse();
    expect(draft.coarseRoles, isEmpty);
    expect(draft.fieldAssignments, isNotEmpty);
    expect(draft.battingOrder[1]!.id, 'quality-0');

    draft.assignCoarseRole(draft.pool[1], CoarseLineupRole.infield);
    draft.resetFine();
    expect(draft.coarseRoles['quality-1'], CoarseLineupRole.infield);
    expect(draft.fieldAssignments, isEmpty);
    expect(draft.battingOrder, isEmpty);

    draft.assignFieldPosition(LineupFieldPosition.firstBase, draft.pool[1]);
    draft.assignBattingSlot(3, draft.pool[1]);
    draft.clearAll();
    expect(draft.coarseRoles, isEmpty);
    expect(draft.fieldAssignments, isEmpty);
    expect(draft.battingOrder, isEmpty);

    final late = ReportParticipantUiModel(
      id: 'late',
      displayName: 'Late',
      reply: AttendanceReply.arrivingLate,
    );
    final lateDraft = LineupDraft.fromReport(SingleGameReportUiModel(
      gameId: 'late',
      gameLabel: 'late',
      generatedAt: DateTime.utc(2026),
      historyGames: 1,
      historyLimit: 12,
      minimumResponseRate: 60,
      attending: [late],
      notAttending: const [],
      notYetReplied: const [],
    ));
    lateDraft.assignCoarseRole(late, CoarseLineupRole.outfield);
    lateDraft.assignFieldPosition(LineupFieldPosition.leftField, late);
    expect(lateDraft.coarseRoles['late'], CoarseLineupRole.outfield);
    expect(lateDraft.fieldAssignments, isEmpty);
  });

  testWidgets(
      'coarse reset is immediate and preserves fine field batting and coaches',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report, fine: false);
    final draft = controller.lineupDraftFor(report);
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);
    draft.fineCoaches.add(draft.pool[1].id);
    await tester
        .tap(find.byKey(const ValueKey('lineup-coarse-quality-0-pitcher')));
    await tester
        .tap(find.byKey(const ValueKey('lineup-coarse-coach-quality-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-reset-coarse')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(draft.coarseRoles, isEmpty);
    expect(draft.coarseCoaches, isEmpty);
    expect(
        draft.fieldAssignments[LineupFieldPosition.pitcher]?.id, 'quality-0');
    expect(draft.battingOrder[1]?.id, 'quality-0');
    expect(draft.fineCoaches, contains('quality-1'));
  });

  testWidgets(
      'fine reset preserves coarse and clear-all removes both immediately',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report, fine: false);
    final draft = controller.lineupDraftFor(report);
    draft.assignCoarseRole(draft.pool[0], CoarseLineupRole.catcher);
    draft.coarseCoaches.add(draft.pool[0].id);
    draft.fineCoaches.add(draft.pool[1].id);
    draft.assignFieldPosition(LineupFieldPosition.firstBase, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);
    await tester.tap(find.byKey(const ValueKey('lineup-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-reset-fine')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(draft.fieldAssignments, isEmpty);
    expect(draft.battingOrder, isEmpty);
    expect(draft.fineCoaches, isEmpty);
    expect(draft.coarseRoles, {'quality-0': CoarseLineupRole.catcher});
    expect(draft.coarseCoaches, {'quality-0'});
    expect(
        tester
            .widget<ChoiceChip>(
                find.byKey(const ValueKey('lineup-coarse-quality-0-catcher')))
            .selected,
        isTrue);
    draft.assignFieldPosition(LineupFieldPosition.firstBase, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);
    await tester.tap(find.byKey(const ValueKey('lineup-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-clear-all')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(draft.coarseRoles, isEmpty);
    expect(draft.coarseCoaches, isEmpty);
    expect(draft.fineCoaches, isEmpty);
    expect(draft.fieldAssignments, isEmpty);
    expect(draft.battingOrder, isEmpty);
  });

  testWidgets(
      'copy matches Web summaries, isolates mode feedback and recovers from failure',
      (tester) async {
    final copyPort = RecordingLineupCopyPort();
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller =
        await pumpLineupLab(tester, report, fine: false, copyPort: copyPort);
    final draft = controller.lineupDraftFor(report);
    await tester
        .tap(find.byKey(const ValueKey('lineup-coarse-quality-0-pitcher')));
    await tester
        .tap(find.byKey(const ValueKey('lineup-coarse-coach-quality-0')));
    await tester.pumpAndSettle();
    Future<void> tapVisible(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    copyPort.failNext = true;
    await tapVisible(find.byKey(const ValueKey('lineup-copy-summary')));
    expect(find.text('無法複製'), findsOneWidget);
    expect(copyPort.summaries, isEmpty);
    expect(draft.coarseRoles, isNotEmpty);
    await tapVisible(find.byKey(const ValueKey('lineup-copy-summary')));
    expect(find.text('已複製'), findsOneWidget);
    expect(copyPort.summaries.single,
        '教練：Quality 0\n投手：Quality 0\n捕手：—\n內野：—\n外野：—\n尚未分組：Quality 1、Quality 2（早走）');
    draft.assignFieldPosition(LineupFieldPosition.pitcher, draft.pool[0]);
    draft.assignBattingSlot(1, draft.pool[0]);
    await tapVisible(find.text('細排'));
    await tapVisible(find.byKey(const ValueKey('lineup-copy-summary')));
    final fine = copyPort.summaries.last;
    expect(fine, startsWith('先發打序：\n1棒：Quality 0 #1（P）'));
    expect(fine, contains('預備球員：Quality 1 #2、Quality 2 #3（早走）'));
    expect(fine, isNot(contains('教練：')));
    await tapVisible(find.text('粗排'));
    await tester
        .ensureVisible(find.byKey(const ValueKey('lineup-copy-summary')));
    await tester.pumpAndSettle();
    expect(find.text('已複製'), findsOneWidget);
    await tapVisible(find.byKey(const ValueKey('lineup-more-actions')));
    await tapVisible(find.byKey(const ValueKey('lineup-reset-coarse')));
    await tester
        .ensureVisible(find.byKey(const ValueKey('lineup-copy-summary')));
    await tester.pumpAndSettle();
    expect(find.text('複製粗排摘要'), findsOneWidget);
    expect(draft.battingOrder[1]?.id, 'quality-0');
  });

  testWidgets(
      'Lineup Lab coarse fine field DH annotations and copy use local ports',
      (tester) async {
    final copyPort = RecordingLineupCopyPort();
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(
      tester,
      report,
      fine: false,
      copyPort: copyPort,
    );

    expect(find.byKey(const ValueKey('lineup-coarse-coaches')), findsOneWidget);
    expect(find.text('Quality 2👋'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('lineup-coarse-coach-quality-0')),
    );
    await tester.tap(
      find.byKey(const ValueKey('lineup-coarse-quality-0-pitcher')),
    );
    await tester.pumpAndSettle();
    expect(copyPort.summaries, isEmpty);
    await tester.ensureVisible(
      find.byKey(const ValueKey('lineup-copy-summary')),
    );
    await tester.tap(find.byKey(const ValueKey('lineup-copy-summary')));
    await tester.pumpAndSettle();
    expect(copyPort.summaries.single, contains('教練：Quality 0'));
    expect(copyPort.summaries.single, contains('投手：Quality 0'));

    await tester.ensureVisible(find.text('細排'));
    await tester.tap(find.text('細排'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lineup-fine-coaches')), findsNothing);
    expect(controller.lineupDraftFor(report).fineCoaches, isEmpty);
    await tester
        .ensureVisible(find.byKey(const ValueKey('lineup-batting-select-1')));
    await tester.tap(find.byKey(const ValueKey('lineup-batting-select-1')));
    await tester.pumpAndSettle();
    expect(find.text('還沒有守位的球員排進棒次後會成為 DH，投手移出打序。'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Quality 1（排為 DH）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lineup-batting-clear-1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('lineup-position-P')),
    );
    await tester.tap(find.byKey(const ValueKey('lineup-position-P')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('lineup-position-P-player-quality-0')),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, 1600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('lineup-batting-select-1')),
    );
    await tester.tap(find.byKey(const ValueKey('lineup-batting-select-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lineup-batting-1-player-quality-0')),
        findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('lineup-batting-1-player-quality-0')),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-position-DH')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('lineup-position-DH-player-quality-1')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lineup-non-batting-pitcher')),
        findsOneWidget);
    final draft = controller.lineupDraftFor(report);
    expect(draft.battingOrder, isEmpty);
    expect(draft.nonBattingPitcher!.id, 'quality-0');

    await tester.drag(find.byType(ListView).last, const Offset(0, 1600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('lineup-batting-select-1')),
    );
    await tester.tap(find.byKey(const ValueKey('lineup-batting-select-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lineup-batting-1-player-quality-0')),
        findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('lineup-batting-1-player-quality-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-batting-select-2')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('lineup-batting-2-player-quality-1')),
    );
    await tester.pumpAndSettle();
    expect(draft.battingOrder[1], isNull);
    expect(draft.battingOrder[2]!.id, 'quality-1');

    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await tester.pumpAndSettle();
    await tester
        .ensureVisible(find.byKey(const ValueKey('lineup-position-DH')));
    await tester.tap(find.byKey(const ValueKey('lineup-position-DH')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-position-clear')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('lineup-position-dialog-DH')), findsNothing);
    expect(draft.battingOrder, isEmpty);
    expect(find.text('已清除 DH；投手可重新安排棒次，摘要已同步。'), findsOneWidget);
  });

  testWidgets(
      'Lineup Lab retains draft after system back and resets for another report',
      (tester) async {
    SingleGameReportUiModel report(String id, String prefix) =>
        SingleGameReportUiModel(
          gameId: id,
          gameLabel: id,
          generatedAt: DateTime.utc(2026),
          historyGames: 1,
          historyLimit: 12,
          minimumResponseRate: 60,
          attending: List.generate(
            10,
            (index) => ReportParticipantUiModel(
              id: '$prefix-$index',
              displayName: '$prefix $index',
            ),
          ),
          notAttending: const [],
          notYetReplied: const [],
        );
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'officer',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    controller
      ..report = report('first', 'first')
      ..state = OfficerReportViewState.ready;
    await tester.pumpWidget(
        MaterialApp(home: OfficerReportPanel(controller: controller)));
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')), 250);
    await tester.ensureVisible(
        find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')),
    );
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')), 250);
    expect(
      tester
          .widget<ChoiceChip>(
              find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')))
          .selected,
      isTrue,
    );

    await tester.pageBack();
    controller
      ..report = report('second', 'second')
      ..state = OfficerReportViewState.ready;
    await tester.pumpWidget(
        MaterialApp(home: OfficerReportPanel(controller: controller)));
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('lineup-coarse-second-0-pitcher')), 250);
    expect(find.byKey(const ValueKey('lineup-coarse-second-0-pitcher')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')),
        findsNothing);
    await tester.pageBack();
    await tester.pumpWidget(
      MaterialApp(home: OfficerReportPanel(controller: controller)),
    );
    await tester.tap(find.byKey(const ValueKey('lineup-lab-entry')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('lineup-coarse-second-0-pitcher')), 250);
    expect(find.byKey(const ValueKey('lineup-coarse-second-0-pitcher')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('lineup-coarse-first-0-pitcher')),
        findsNothing);
  });

  testWidgets(
      'phone lineup keeps field targets usable and assignments exclusive',
      (tester) async {
    final report = lineupReport(attending: 3, unanswered: 0);
    final controller = await pumpLineupLab(tester, report, fine: false);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('細排'));
    await tester.tap(find.text('細排'));
    await tester.pumpAndSettle();
    for (final position in LineupFieldPosition.values) {
      final size = tester
          .getSize(find.byKey(ValueKey('lineup-position-${position.label}')));
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
    }
    final pitcher = find.byKey(const ValueKey('lineup-position-P'));
    await tester.ensureVisible(pitcher);
    await tester.tap(pitcher);
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('lineup-position-P-player-quality-0')));
    await tester.pumpAndSettle();
    final catcher = find.byKey(const ValueKey('lineup-position-C'));
    await tester.ensureVisible(catcher);
    await tester.tap(catcher);
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('lineup-position-C-player-quality-0')));
    await tester.pumpAndSettle();
    final draft = controller.lineupDraftFor(report);
    expect(draft.fieldAssignments[LineupFieldPosition.pitcher], isNull);
    expect(
        draft.fieldAssignments[LineupFieldPosition.catcher]?.id, 'quality-0');
    expect(tester.takeException(), isNull);
  });

  test('canonical adapter uses exact read path and default bounded query',
      () async {
    final transport = ReportTransport();
    final repository = CanonicalOfficerReportRepository(
      await reportApi(transport),
      gameLabels: const {'game_44': '主隊 vs 客隊'},
    );
    final report = await repository.readSingleGame(
      principalId: 'officer',
      gameId: 'game_44',
    );
    expect(transport.calls, [
      (
        'GET',
        '/games/game_44/attendance-report?history_limit=12&minimum_response_rate=0'
      )
    ]);
    expect(report.attending.single.displayName, '已出席');
    expect(report.gameLabel, '主隊 vs 客隊');
    expect(report.attending.single.memberNumber, 18);
    expect(report.notAttending.single.memberNumber, isNull);
    expect(report.notAttending.single.reply, AttendanceReply.notAttending);
    expect(report.notAttending.single.displayName, '不出席');
    expect(report.notYetReplied.single.displayName, '尚未回覆');
    expect(report.notYetReplied.single.responseRate, 88);
    expect(report.historyGames, 8);
    expect(report.historyLimit, 12);
    expect(report.minimumResponseRate, 60);
    expect(report.generatedAt, DateTime.utc(2026, 8, 18, 12));
  });

  test('not-attending member number maps and survives durable cache', () async {
    for (final entry in <(String, Object?)>[
      ('number', 27),
      ('null', null),
      ('omitted', 'omitted'),
    ]) {
      final transport = ReportTransport();
      final person = <String, dynamic>{
        'person_id': 'person_3',
        'display_name': 'Not attending',
        'reply': 'not_attending',
      };
      if (entry.$2 != 'omitted') person['member_number'] = entry.$2;
      transport.response.body!['not_attending'] = [person];
      final report = await CanonicalOfficerReportRepository(
        await reportApi(transport),
      ).readSingleGame(principalId: 'officer', gameId: 'game_44');
      final mapped = report.notAttending.single;
      expect(mapped.reply, AttendanceReply.notAttending, reason: entry.$1);
      expect(mapped.memberNumber, entry.$2 == 27 ? 27 : isNull,
          reason: entry.$1);

      final cache = DurablePrincipalOfficerReportCache(
        MemoryStore(),
        'install-${entry.$1}',
      );
      await cache.write('officer', report);
      final restored = await cache.read('officer', 'game_44');
      expect(restored!.notAttending.single.reply, AttendanceReply.notAttending,
          reason: entry.$1);
      expect(restored.notAttending.single.memberNumber,
          entry.$2 == 27 ? 27 : isNull,
          reason: entry.$1);
    }
  });

  test('attendance report rejects malformed member numbers', () {
    for (final value in ['18', -1, 1000]) {
      expect(
        () => AttendanceReportPerson.fromJson({
          'person_id': 'person_1',
          'display_name': '球員',
          'reply': 'attending',
          'member_number': value,
        }),
        throwsA(isA<ContractException>()),
      );
    }
  });

  test('server-owned role and exact capability must both grant reports', () {
    for (final accessLevel in AccessLevel.values) {
      for (final hasCapability in [false, true]) {
        final person = Person(
          'p',
          'Reader',
          hasCapability
              ? const ['attendance:report:read']
              : const ['games:read'],
          accessLevel: accessLevel,
        );
        expect(
          person.canReadAttendanceReport,
          accessLevel != AccessLevel.basic && hasCapability,
          reason: '$accessLevel capability=$hasCapability',
        );
      }
    }
  });

  test('fresh lifecycle purges admin to officer but retains officer to admin',
      () async {
    final store = MemoryStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    const grant = ['attendance:report:read'];
    const admin = Person('p', 'Admin', grant, accessLevel: AccessLevel.admin);
    const officer =
        Person('p', 'Officer', grant, accessLevel: AccessLevel.officer);

    await cache.write(
        'p', DeterministicFakeOfficerReportRepository.fictionalReport);
    await reconcileFreshReportPrincipal(
        cache: cache, previous: admin, current: officer);
    expect(await cache.read('p', 'fictional-game'), isNull);

    await cache.write(
        'p', DeterministicFakeOfficerReportRepository.fictionalReport);
    await reconcileFreshReportPrincipal(
        cache: cache, previous: officer, current: admin);
    expect(await cache.read('p', 'fictional-game'), isNotNull);
    expect(
      const Person('p', 'Basic', grant).canReadAttendanceReport,
      isFalse,
    );
  });
  test('read grant alone controls discovery and route fail-closed', () async {
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'basic-principal',
      reportReadGrant: const ManagementReportReadGrant.denied(),
    );
    expect(controller.policy.bottomDestinations, hasLength(4));
    expect(controller.open(ManagementPresentationRoute.reportsHub), isFalse);
    expect(
      controller.open(ManagementPresentationRoute.singleGameReport),
      isFalse,
    );
    expect(controller.route, ManagementPresentationRoute.home);

    await controller.applyFreshPrincipal(
      principalId: 'read-principal',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    expect(controller.policy.bottomDestinations.length, lessThanOrEqualTo(5));
    expect(controller.open(ManagementPresentationRoute.reportsHub), isTrue);
    expect(
      controller.open(ManagementPresentationRoute.singleGameReport),
      isTrue,
    );
    expect(controller.mutationsEnabled, isFalse);
  });

  test(
    'deterministic fake exposes both cohorts and insight without network',
    () async {
      final repository = DeterministicFakeOfficerReportRepository();
      final first = await repository.readSingleGame(
        principalId: 'p',
        gameId: 'fictional-game',
      );
      final second = await repository.readSingleGame(
        principalId: 'p',
        gameId: 'fictional-game',
      );
      expect(first.attending.single.displayName, '已回覆隊員');
      expect(first.notYetReplied.single.displayName, '尚未回覆隊員');
      expect(first.notYetReplied.single.observedGames, 8);
      expect(second.gameId, first.gameId);
      expect(repository.reads, [
        ('p', 'fictional-game'),
        ('p', 'fictional-game'),
      ]);
    },
  );

  test(
    'fresh downgrade revokes route and clears current principal cache',
    () async {
      final cache = InMemoryPrincipalOfficerReportCache();
      final controller = controllerFor(cache: cache);
      await controller.applyFreshPrincipal(
        principalId: 'p',
        reportReadGrant: const ManagementReportReadGrant.granted(),
      );
      await controller.loadSingleGame(
        'fictional-game',
        online: true,
        syncedAt: DateTime.utc(2026, 8, 19),
      );
      expect(controller.route, ManagementPresentationRoute.singleGameReport);
      await controller.applyFreshPrincipal(
        principalId: 'p',
        reportReadGrant: const ManagementReportReadGrant.denied(),
      );
      expect(controller.route, ManagementPresentationRoute.home);
      expect(controller.report, isNull);
      expect(cache.clearedPrincipals, ['p']);
      expect(await cache.read('p', 'fictional-game'), isNull);
    },
  );

  test(
    'fresh identity change revokes route and clears old principal cache',
    () async {
      final cache = InMemoryPrincipalOfficerReportCache();
      final controller = controllerFor(cache: cache);
      await controller.applyFreshPrincipal(
        principalId: 'old',
        reportReadGrant: const ManagementReportReadGrant.granted(),
      );
      await controller.loadSingleGame('fictional-game', online: true);
      await controller.applyFreshPrincipal(
        principalId: 'new',
        reportReadGrant: const ManagementReportReadGrant.granted(),
      );
      expect(controller.route, ManagementPresentationRoute.home);
      expect(cache.clearedPrincipals, ['old']);
      expect(await cache.read('old', 'fictional-game'), isNull);
    },
  );

  test('offline cache is principal-scoped and always read-only', () async {
    final cache = InMemoryPrincipalOfficerReportCache();
    await cache.write(
      'p',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    final controller = controllerFor(cache: cache);
    await controller.applyFreshPrincipal(
      principalId: 'p',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await controller.loadSingleGame('fictional-game', online: false);
    expect(controller.state, OfficerReportViewState.offlineCached);
    expect(controller.mutationsEnabled, isFalse);
    expect(controller.report, isNotNull);
  });

  test(
    'controller maps retryable forbidden session and empty states',
    () async {
      for (final entry in <Object, OfficerReportViewState>{
        const RetryableOfficerReportException():
            OfficerReportViewState.retryableError,
        const ForbiddenOfficerReportException():
            OfficerReportViewState.forbidden,
        const ExpiredOfficerReportSessionException():
            OfficerReportViewState.sessionExpired,
        const ContractOfficerReportException():
            OfficerReportViewState.contractError,
      }.entries) {
        final controller = controllerFor(
          repository: DeterministicFakeOfficerReportRepository(
            failure: entry.key,
          ),
        );
        await controller.applyFreshPrincipal(
          principalId: 'p',
          reportReadGrant: const ManagementReportReadGrant.granted(),
        );
        await controller.loadSingleGame('fictional-game', online: true);
        expect(controller.state, entry.value);
      }

      final emptyController = controllerFor(
        repository: DeterministicFakeOfficerReportRepository(
          report: SingleGameReportUiModel(
            gameId: 'empty',
            gameLabel: '空白賽事',
            generatedAt: DateTime.utc(2026),
            historyGames: 0,
            historyLimit: 12,
            minimumResponseRate: 60,
            attending: const [],
            notAttending: const [],
            notYetReplied: const [],
          ),
        ),
      );
      await emptyController.applyFreshPrincipal(
        principalId: 'p',
        reportReadGrant: const ManagementReportReadGrant.granted(),
      );
      await emptyController.loadSingleGame('empty', online: true);
      expect(emptyController.state, OfficerReportViewState.empty);
    },
  );

  test('fresh server denial revokes report and purges principal cache',
      () async {
    final cache = InMemoryPrincipalOfficerReportCache();
    await cache.write(
      'p',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    final controller = controllerFor(
      cache: cache,
      repository: DeterministicFakeOfficerReportRepository(
        failure: const ForbiddenOfficerReportException(),
      ),
    );
    await controller.applyFreshPrincipal(
      principalId: 'p',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await controller.loadSingleGame('fictional-game', online: true);
    expect(controller.route, ManagementPresentationRoute.home);
    expect(controller.state, OfficerReportViewState.forbidden);
    expect(await cache.read('p', 'fictional-game'), isNull);
  });

  testWidgets('denied principal cannot discover management', (tester) async {
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'basic',
      reportReadGrant: const ManagementReportReadGrant.denied(),
    );
    await tester.pumpWidget(
      MaterialApp(home: OfficerReadOnlyShell(controller: controller)),
    );
    expect(find.text('管理'), findsNothing);
    expect(
      find.byKey(const ValueKey('single-game-report-entry')),
      findsNothing,
    );
  });

  testWidgets('direct canonical management route fails closed for Basic',
      (tester) async {
    for (final person in [
      const Person('basic', 'Basic', ['attendance:report:read']),
      const Person('officer', 'Officer', ['games:read'],
          accessLevel: AccessLevel.officer),
      const Person('admin', 'Admin', ['games:read'],
          accessLevel: AccessLevel.admin),
    ]) {
      final transport = ReportTransport();
      final api = await reportApi(transport);
      await tester.pumpWidget(MaterialApp(
        home: CanonicalManagementReportsPage(
          api: api,
          person: person,
          games: [Game('game_44', DateTime.utc(2026), 60, null, 'A', 'B')],
          online: true,
        ),
      ));
      expect(find.byKey(const ValueKey('management-route-forbidden')),
          findsOneWidget);
      expect(find.text('唯讀出席報表'), findsNothing);
      expect(transport.calls, isEmpty);
    }
  });

  testWidgets('canonical 404 and 422 settle into fail-closed UI states',
      (tester) async {
    for (final entry in [
      (404, 'resource_not_found'),
      (422, 'validation_failed')
    ]) {
      final transport = ReportTransport()
        ..response = ApiResponse(entry.$1, reportError(entry.$2));
      final controller = OfficerReportController(
        repository:
            CanonicalOfficerReportRepository(await reportApi(transport)),
        cache: InMemoryPrincipalOfficerReportCache(),
      );
      await controller.applyFreshPrincipal(
        principalId: 'officer',
        reportReadGrant: const ManagementReportReadGrant.granted(),
      );
      await controller.loadSingleGame('game_44', online: true);
      expect(
        controller.state,
        entry.$1 == 404
            ? OfficerReportViewState.forbidden
            : OfficerReportViewState.contractError,
      );
      await tester.pumpWidget(
        MaterialApp(home: OfficerReportPanel(controller: controller)),
      );
      expect(find.byKey(ValueKey('officer-report-${controller.state.name}')),
          findsOneWidget);
      expect(find.text('送出回覆'), findsNothing);
    }
  });

  test('durable cache survives reconstruction and isolates principals',
      () async {
    final store = MemoryStore();
    final first = DurablePrincipalOfficerReportCache(store, 'install-a');
    await first.write(
        'officer', DeterministicFakeOfficerReportRepository.fictionalReport);
    final restarted = DurablePrincipalOfficerReportCache(store, 'install-a');
    final restored = await restarted.read('officer', 'fictional-game');
    expect(restored, isNotNull);
    expect(restored!.attending.single.memberNumber, 18);
    final key = store.values.keys.single;
    final legacy = jsonDecode(store.values[key]!) as Map<String, dynamic>;
    final legacyReport =
        (legacy['reports'] as List<dynamic>).single as Map<String, dynamic>;
    for (final person in legacyReport['attending'] as List<dynamic>) {
      (person as Map<String, dynamic>).remove('member_number');
    }
    await store.write(key, jsonEncode(legacy));
    expect(
      (await restarted.read('officer', 'fictional-game'))!
          .attending
          .single
          .memberNumber,
      isNull,
    );
    expect(await restarted.read('basic', 'fictional-game'), isNull);
    expect(
      await DurablePrincipalOfficerReportCache(store, 'install-b')
          .read('officer', 'fictional-game'),
      isNull,
    );
  });

  test('durable cache corrupt/version mismatch clears and fails closed',
      () async {
    for (final raw in ['not-json', '{"version":2,"reports":[]}']) {
      final store = MemoryStore();
      final cache = DurablePrincipalOfficerReportCache(store, 'install');
      await store.write('officer-report-cache:v1:install:officer', raw);
      expect(await cache.read('officer', 'game'), isNull);
      expect(store.values, isEmpty);
    }
  });

  test('durable cache rejects out-of-contract member number', () async {
    final store = MemoryStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    await cache.write(
      'officer',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    final key = store.values.keys.single;
    final payload = jsonDecode(store.values[key]!) as Map<String, dynamic>;
    final reports = payload['reports'] as List<dynamic>;
    final report = reports.single as Map<String, dynamic>;
    final attending = report['attending'] as List<dynamic>;
    (attending.single as Map<String, dynamic>)['member_number'] = 1000;
    await store.write(key, jsonEncode(payload));

    expect(await cache.read('officer', 'fictional-game'), isNull);
    expect(store.values, isEmpty);
  });

  test('single blob failed write preserves prior durable report', () async {
    final store = FailingWriteStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    await cache.write(
        'officer', DeterministicFakeOfficerReportRepository.fictionalReport);
    final before = Map<String, String>.from(store.values);
    store.failNextWrite = true;
    expect(
      () => cache.write(
          'officer', DeterministicFakeOfficerReportRepository.fictionalReport),
      throwsA(isA<NetworkException>()),
    );
    expect(store.values, before);
  });

  test('durable cache is bounded and serializes low-sensitive fields only',
      () async {
    final store = MemoryStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    for (var index = 0; index < 21; index++) {
      await cache.write('officer', reportWithId('game-$index'));
    }
    expect(await cache.read('officer', 'game-0'), isNull);
    expect(await cache.read('officer', 'game-20'), isNotNull);
    final raw = store.values.values.single;
    expect(
        utf8.encode(raw).length,
        lessThanOrEqualTo(
            DurablePrincipalOfficerReportCache.maximumEncodedBytes));
    for (final prohibited in [
      'token',
      'nonce',
      'provider',
      'contact',
      'admin_note',
      'audit',
      'raw_error',
    ]) {
      expect(raw, isNot(contains(prohibited)));
    }
  });

  test('oversized write preserves prior valid single blob', () async {
    final store = MemoryStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    await cache.write(
        'officer', DeterministicFakeOfficerReportRepository.fictionalReport);
    final before = Map<String, String>.from(store.values);
    expect(
      () => cache.write('officer', largeBoundedReport()),
      throwsA(isA<FormatException>()),
    );
    expect(store.values, before);
  });

  test('oversized read deletes blob and fails closed', () async {
    final store = MemoryStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    await store.write(
      'officer-report-cache:v1:install:officer',
      'x' * (DurablePrincipalOfficerReportCache.maximumEncodedBytes + 1),
    );
    expect(await cache.read('officer', 'game'), isNull);
    expect(store.values, isEmpty);
  });

  test('offline reconstructed cache requires a fresh granted controller',
      () async {
    final store = MemoryStore();
    final cache = DurablePrincipalOfficerReportCache(store, 'install');
    await cache.write(
        'officer', DeterministicFakeOfficerReportRepository.fictionalReport);
    final denied = OfficerReportController(
      repository: DeterministicFakeOfficerReportRepository(),
      cache: DurablePrincipalOfficerReportCache(store, 'install'),
    );
    await denied.applyFreshPrincipal(
      principalId: 'officer',
      reportReadGrant: const ManagementReportReadGrant.denied(),
    );
    await denied.loadSingleGame('fictional-game', online: false);
    expect(denied.state, OfficerReportViewState.forbidden);
    expect(denied.report, isNull);

    final granted = OfficerReportController(
      repository: DeterministicFakeOfficerReportRepository(),
      cache: DurablePrincipalOfficerReportCache(store, 'install'),
    );
    await granted.applyFreshPrincipal(
      principalId: 'officer',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await granted.loadSingleGame('fictional-game', online: false);
    expect(granted.state, OfficerReportViewState.offlineCached);
    expect(granted.mutationsEnabled, isFalse);
  });

  test('durable cache is purged on downgrade identity change and session end',
      () async {
    final store = MemoryStore();
    Future<void> seed(String principal) =>
        DurablePrincipalOfficerReportCache(store, 'install').write(principal,
            DeterministicFakeOfficerReportRepository.fictionalReport);

    await seed('same');
    final downgrade = OfficerReportController(
      repository: DeterministicFakeOfficerReportRepository(),
      cache: DurablePrincipalOfficerReportCache(store, 'install'),
    );
    await downgrade.applyFreshPrincipal(
      principalId: 'same',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await downgrade.applyFreshPrincipal(
      principalId: 'same',
      reportReadGrant: const ManagementReportReadGrant.denied(),
    );
    expect(
        await DurablePrincipalOfficerReportCache(store, 'install')
            .read('same', 'fictional-game'),
        isNull);

    await seed('old');
    final identity = OfficerReportController(
      repository: DeterministicFakeOfficerReportRepository(),
      cache: DurablePrincipalOfficerReportCache(store, 'install'),
    );
    await identity.applyFreshPrincipal(
      principalId: 'old',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await identity.applyFreshPrincipal(
      principalId: 'new',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    expect(
        await DurablePrincipalOfficerReportCache(store, 'install')
            .read('old', 'fictional-game'),
        isNull);

    await seed('expired');
    final expired = OfficerReportController(
      repository: DeterministicFakeOfficerReportRepository(
          failure: const ExpiredOfficerReportSessionException()),
      cache: DurablePrincipalOfficerReportCache(store, 'install'),
    );
    await expired.applyFreshPrincipal(
      principalId: 'expired',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await expired.loadSingleGame('fictional-game', online: true);
    expect(
        await DurablePrincipalOfficerReportCache(store, 'install')
            .read('expired', 'fictional-game'),
        isNull);

    await seed('logout');
    await DurablePrincipalOfficerReportCache(store, 'install')
        .clearPrincipal('logout');
    expect(
        await DurablePrincipalOfficerReportCache(store, 'install')
            .read('logout', 'fictional-game'),
        isNull);
  });

  test('installation aggregate presence and purge are physically scoped',
      () async {
    final store = MemoryStore();
    final current = DurablePrincipalOfficerReportCache(store, 'install');
    final other = DurablePrincipalOfficerReportCache(store, 'other');
    await current.write(
      'current-principal',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    await other.write(
      'other-principal',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    expect(await current.observeAnyPresence(), isTrue);
    await current.clearInstallation();
    expect(await current.observeAnyPresence(), isFalse);
    expect(await other.observeAnyPresence(), isTrue);
  });

  testWidgets('granted shell navigates and renders read-only report cohorts', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1600, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'read',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await tester.pumpWidget(
      MaterialApp(home: OfficerReadOnlyShell(controller: controller)),
    );
    await tester.tap(find.text('管理'));
    await tester.pump();
    expect(find.text('單場出席報表'), findsOneWidget);
    await controller.loadSingleGame('fictional-game', online: true);
    await tester.pump();
    expect(find.text('已回覆'), findsOneWidget);
    expect(find.text('待追蹤'), findsWidgets);
    expect(find.text('本場待追蹤 1 人・符合篩選 1 人'), findsOneWidget);
    expect(find.text('88%'), findsOneWidget);
    expect(find.text('觀察近 8 / 12 場・至少回覆 1 場'), findsOneWidget);
    expect(find.textContaining('更新時間：'), findsOneWidget);
    expect(find.byKey(const ValueKey('debug-officer-report-projection')),
        findsNothing);
    expect(find.text('送出回覆'), findsNothing);
    await tester.tap(find.text('尚未回覆隊員'));
    await tester.pumpAndSettle();
    expect(find.text('球員回覆概況'), findsOneWidget);
    expect(find.text('歷史回覆概況'), findsOneWidget);
    expect(find.text('回覆率 88%'), findsOneWidget);
    await controller.applyFreshPrincipal(
        principalId: 'other',
        reportReadGrant: const ManagementReportReadGrant.denied());
    await tester.pumpAndSettle();
    expect(find.text('報表內容已更新或關閉，請返回重新開啟。'), findsOneWidget);
    expect(find.text('尚未回覆隊員'), findsNothing);
  });

  testWidgets('offline cached report has read-only semantics', (tester) async {
    final cache = InMemoryPrincipalOfficerReportCache();
    await cache.write(
      'read',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    final controller = controllerFor(cache: cache);
    await controller.applyFreshPrincipal(
      principalId: 'read',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await controller.loadSingleGame('fictional-game', online: false);
    await tester.pumpWidget(
      MaterialApp(home: OfficerReportPanel(controller: controller)),
    );
    final panel = find.byKey(
      const ValueKey('officer-report-offlineCached'),
    );
    expect(tester.getSemantics(panel).label, contains('離線中，顯示上次的報表'));
    expect(find.text('目前離線，只能查看'), findsOneWidget);
    expect(controller.mutationsEnabled, isFalse);
  });

  testWidgets('debug report projection exposes only canonical bounded states',
      (tester) async {
    final ready = controllerFor();
    await ready.applyFreshPrincipal(
      principalId: 'ready-principal',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await ready.loadSingleGame('fictional-game', online: true);

    final empty = controllerFor(
      repository: DeterministicFakeOfficerReportRepository(
        report: emptyReport(),
      ),
    );
    await empty.applyFreshPrincipal(
      principalId: 'empty-principal',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await empty.loadSingleGame('empty', online: true);

    final cache = InMemoryPrincipalOfficerReportCache();
    await cache.write(
      'offline-principal',
      DeterministicFakeOfficerReportRepository.fictionalReport,
    );
    final offline = controllerFor(cache: cache);
    await offline.applyFreshPrincipal(
      principalId: 'offline-principal',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await offline.loadSingleGame('fictional-game', online: false);

    for (final (controller, token) in [
      (ready, 'ready'),
      (empty, 'empty'),
      (offline, 'offline_cached_readonly'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
            home: OfficerReportPanel(
                controller: controller, diagnosticEnabled: true)),
      );
      final projection =
          find.byKey(const ValueKey('debug-officer-report-projection'));
      expect(projection, findsOneWidget);
      expect(
        tester.widget<Semantics>(projection).properties.label,
        '偵錯報表投影：$token；已啟用寫入控制：0',
      );
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    }
  });

  test('report diagnostic resolution fails closed', () {
    expect(
      DebugOfficerReportProjection.canonicalState(
        freshReady: false,
        freshEmpty: false,
        offlineCachedReadonly: false,
        enabledWriteControlCount: 0,
      ),
      isNull,
    );
    expect(
      DebugOfficerReportProjection.canonicalState(
        freshReady: true,
        freshEmpty: false,
        offlineCachedReadonly: true,
        enabledWriteControlCount: 0,
      ),
      isNull,
    );
    expect(
      DebugOfficerReportProjection.canonicalState(
        freshReady: true,
        freshEmpty: false,
        offlineCachedReadonly: false,
        enabledWriteControlCount: 1,
      ),
      isNull,
    );
  });

  testWidgets('direct state injection cannot claim report authority',
      (tester) async {
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'injected-principal',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    controller
      ..report = DeterministicFakeOfficerReportRepository.fictionalReport
      ..state = OfficerReportViewState.ready;
    await tester.pumpWidget(
      MaterialApp(home: OfficerReportPanel(controller: controller)),
    );
    expect(
      find.byKey(const ValueKey('debug-officer-report-projection')),
      findsNothing,
    );
  });

  testWidgets('debug gate and projection exclude sensitive report material',
      (tester) async {
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'sensitive-principal-id',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    await controller.loadSingleGame('fictional-game', online: true);

    await tester.pumpWidget(MaterialApp(
      home: OfficerReportPanel(
        controller: controller,
        diagnosticEnabled: false,
      ),
    ));
    expect(
      find.byKey(const ValueKey('debug-officer-report-projection')),
      findsNothing,
    );
    expect(
      DebugOfficerReportProjection.shouldRender(
        debugBuild: false,
        diagnosticEnabled: true,
      ),
      isFalse,
    );
    expect(
      DebugOfficerReportProjection.shouldRender(
        debugBuild: true,
        diagnosticEnabled: false,
      ),
      isFalse,
    );

    await tester.pumpWidget(
      MaterialApp(
          home: OfficerReportPanel(
              controller: controller, diagnosticEnabled: true)),
    );
    final projection =
        find.byKey(const ValueKey('debug-officer-report-projection'));
    final label = tester.widget<Semantics>(projection).properties.label!;
    for (final prohibited in [
      'sensitive-principal-id',
      'fictional-game',
      'fictional-replied',
      '已回覆隊員',
      'response_body',
      'officer-report-cache',
    ]) {
      expect(label, isNot(contains(prohibited)));
    }
  });

  testWidgets('all report states have distinguishable semantics', (
    tester,
  ) async {
    final controller = controllerFor();
    await controller.applyFreshPrincipal(
      principalId: 'read',
      reportReadGrant: const ManagementReportReadGrant.granted(),
    );
    controller.open(ManagementPresentationRoute.singleGameReport);
    for (final entry in <OfficerReportViewState, String>{
      OfficerReportViewState.loading: '報表載入中',
      OfficerReportViewState.empty: '此賽事目前沒有回覆資料',
      OfficerReportViewState.retryableError: '請重試',
      OfficerReportViewState.forbidden: '沒有報表讀取權限',
      OfficerReportViewState.sessionExpired: '登入已逾期',
      OfficerReportViewState.contractError: '報表讀取發生問題',
    }.entries) {
      controller.state = entry.key;
      await tester.pumpWidget(
        MaterialApp(home: OfficerReportPanel(controller: controller)),
      );
      expect(
        tester
            .getSemantics(
              find.byKey(ValueKey('officer-report-${entry.key.name}')),
            )
            .label,
        contains(entry.value),
      );
    }
  });

  testWidgets('replies card shows a proportional ratio bar per reply group',
      (tester) async {
    ({
      String id,
      String name,
      AttendanceReply? reply,
      VoidCallback? onTap
    }) person(String id, AttendanceReply reply) =>
        (id: id, name: id, reply: reply, onTap: null);
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: Scaffold(
        body: AttendanceRepliesCard(people: [
          person('a', AttendanceReply.attending),
          person('b', AttendanceReply.attending),
          person('c', AttendanceReply.attending),
          person('d', AttendanceReply.notAttending),
        ]),
      ),
    ));
    final bar = find.byKey(const ValueKey('attendance-reply-ratio'));
    expect(tester.getSize(bar).height, 8);
    final segments = tester
        .widgetList<Expanded>(
            find.descendant(of: bar, matching: find.byType(Expanded)))
        .map((segment) => segment.flex)
        .toList();
    expect(segments, [3, 1]);
    expect(
        tester
            .getSize(find
                .descendant(of: bar, matching: find.byType(ColoredBox))
                .first)
            .height,
        8);
    expect(find.text('能到⭕ · 3 人'), findsOneWidget);
    expect(find.text('不到❌ · 1 人'), findsOneWidget);
    expect(find.text('4 人'), findsOneWidget);
  });
}
