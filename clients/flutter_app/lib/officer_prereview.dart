import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'attendance_reply_emoji.dart';
import 'integration.dart';

/// Local presentation input derived by a future canonical adapter.
///
/// This is intentionally not a wire capability or DTO.
class ManagementReportReadGrant {
  const ManagementReportReadGrant._(this.isGranted);

  const ManagementReportReadGrant.granted() : this._(true);
  const ManagementReportReadGrant.denied() : this._(false);

  final bool isGranted;
}

enum ManagementPresentationRoute {
  home,
  schedule,
  notifications,
  account,
  reportsHub,
  singleGameReport,
}

class RealModePresentationPolicy {
  const RealModePresentationPolicy(this.reportReadGrant);

  final ManagementReportReadGrant reportReadGrant;

  List<ManagementPresentationRoute> get bottomDestinations => [
        ManagementPresentationRoute.home,
        ManagementPresentationRoute.schedule,
        ManagementPresentationRoute.notifications,
        ManagementPresentationRoute.account,
        if (reportReadGrant.isGranted) ManagementPresentationRoute.reportsHub,
      ];

  bool canReach(ManagementPresentationRoute route) => switch (route) {
        ManagementPresentationRoute.home ||
        ManagementPresentationRoute.schedule ||
        ManagementPresentationRoute.notifications ||
        ManagementPresentationRoute.account =>
          true,
        ManagementPresentationRoute.reportsHub ||
        ManagementPresentationRoute.singleGameReport =>
          reportReadGrant.isGranted,
      };
}

/// Flutter-local display model. It is not a server response or wire DTO.
class ReportParticipantUiModel {
  const ReportParticipantUiModel({
    required this.id,
    required this.displayName,
    this.reply,
    this.memberNumber,
  });

  final String id;
  final String displayName;
  final AttendanceReply? reply;
  final int? memberNumber;

  String get replyAnnotation => switch (reply) {
        AttendanceReply.arrivingLate => '晚到',
        AttendanceReply.leavingEarly => '早走',
        AttendanceReply.undecided => '未定',
        _ => '',
      };

  bool get fineEligible =>
      reply == AttendanceReply.attending ||
      reply == AttendanceReply.leavingEarly;
}

class NotYetRepliedUiModel extends ReportParticipantUiModel {
  const NotYetRepliedUiModel({
    required super.id,
    required super.displayName,
    required this.observedReplies,
    required this.observedGames,
    required this.responseRate,
    required this.participationRate,
    required this.nonparticipationRate,
  });

  final int observedReplies,
      observedGames,
      responseRate,
      participationRate,
      nonparticipationRate;
}

/// Flutter-local single-game report model. It defines no JSON field names.
class ReportHistoryEntry {
  const ReportHistoryEntry(
      this.date, this.gameLabel, this.location, this.reply);
  final DateTime date;
  final String gameLabel, location;
  final AttendanceReply? reply;
}

/// Optional in-memory preview data; never an API or permission capability.
abstract interface class OfficerDemoHistorySource {
  List<ReportHistoryEntry> demoHistoryFor(String personId);
}

class SingleGameReportUiModel {
  const SingleGameReportUiModel({
    required this.gameId,
    required this.gameLabel,
    required this.generatedAt,
    required this.historyGames,
    required this.historyLimit,
    required this.minimumResponseRate,
    required this.attending,
    required this.notAttending,
    required this.notYetReplied,
    this.demoHistories = const {},
  });

  final String gameId;
  final String gameLabel;
  final DateTime generatedAt;
  final int historyGames, historyLimit, minimumResponseRate;
  final List<ReportParticipantUiModel> attending, notAttending;
  final List<NotYetRepliedUiModel> notYetReplied;
  final Map<String, List<ReportHistoryEntry>> demoHistories;
}

class AttendanceInsights {
  const AttendanceInsights(this.report);

  final SingleGameReportUiModel report;

  int get attending => report.attending.length;
  int get unavailable => report.notAttending.length;
  int get unanswered => report.notYetReplied.length;
  int get total => attending + unavailable + unanswered;
  int get responded => attending + unavailable;
  int get responsePercent => total == 0 ? 0 : (responded * 100 ~/ total);
  int get availabilityPercent =>
      responded == 0 ? 0 : (attending * 100 ~/ responded);
  bool get isSmallSample => total < 5;

  String callout({required bool offline}) {
    if (total == 0) return '尚無回覆資料，暫時無法形成名單建議。';
    final source = offline ? '目前離線，可能不是最新；' : '';
    final sample = isSmallSample ? '樣本很少，' : '';
    if (unanswered > 0) {
      return '$source$sample尚有 $unanswered 人未回覆，先以目前已回覆名單規劃。';
    }
    return '$source$sample目前 $attending 人表示可出席；這僅是已載入回覆的整理。';
  }
}

class LineupDraft {
  factory LineupDraft.fromReport(SingleGameReportUiModel report) {
    final seen = <String>{};
    final pool = [
      ...report.attending,
      ...report.notAttending
          .where((player) => player.reply == AttendanceReply.undecided)
    ].where((player) => seen.add(player.id)).toList(growable: false);
    return LineupDraft._(pool, report.notYetReplied.length);
  }

  LineupDraft._(List<ReportParticipantUiModel> pool, this.unansweredCount)
      : _pool = List.of(pool);

  LineupDraft.copy(LineupDraft other)
      : _pool = List.of(other._pool),
        unansweredCount = other.unansweredCount {
    coarseRoles.addAll(other.coarseRoles);
    coarseCoaches.addAll(other.coarseCoaches);
    fineCoaches.addAll(other.fineCoaches);
    fieldAssignments.addAll(other.fieldAssignments);
    battingOrder.addAll(other.battingOrder);
  }

  final List<ReportParticipantUiModel> _pool;
  final int unansweredCount;
  final Map<String, CoarseLineupRole> coarseRoles = {};
  final Set<String> coarseCoaches = {};
  final Set<String> fineCoaches = {};
  final Map<LineupFieldPosition, ReportParticipantUiModel> fieldAssignments =
      {};
  final Map<int, ReportParticipantUiModel> battingOrder = {};

  List<ReportParticipantUiModel> get pool => List.unmodifiable(_pool);
  int get missingStarterCount => 9 - battingOrder.length;
  bool get isReady => battingOrder.length == 9 && unansweredCount == 0;
  bool get hasUniqueFieldAssignments {
    final ids = fieldAssignments.values.map((player) => player.id).toList();
    return ids.toSet().length == ids.length;
  }

  bool get hasUniqueBattingOrder {
    final ids = battingOrder.values.map((player) => player.id).toList();
    return ids.toSet().length == ids.length;
  }

  List<ReportParticipantUiModel> get coarsePool => _pool
      .where((player) =>
          player.reply != AttendanceReply.undecided &&
          player.reply != AttendanceReply.notAttending)
      .toList(growable: false);

  List<ReportParticipantUiModel> get fineEligiblePlayers =>
      _pool.where((player) => player.fineEligible).toList(growable: false);

  /// An unpositioned player may bat while there is no DH yet; batting them
  /// makes them the DH and moves a batting pitcher out of the order.
  bool get canBatAsDesignatedHitter =>
      !fieldAssignments.containsKey(LineupFieldPosition.designatedHitter);

  bool wouldBatAsDesignatedHitter(ReportParticipantUiModel player) =>
      canBatAsDesignatedHitter &&
      player.fineEligible &&
      !fieldAssignments.values.any((assigned) => assigned.id == player.id);

  List<ReportParticipantUiModel> get battingCandidates {
    final assigned = fieldAssignments.values.toSet();
    final pitcher = nonBattingPitcher;
    return fineEligiblePlayers
        .where((player) =>
            assigned.contains(player) || wouldBatAsDesignatedHitter(player))
        .where((player) => player.id != pitcher?.id)
        .toList(growable: false);
  }

  List<ReportParticipantUiModel> get reserves => _pool
      .where((player) => !fieldAssignments.values.contains(player))
      .toList(growable: false);

  int get fineUnassignedCount => _pool
      .where((player) => player.id != nonBattingPitcher?.id)
      .where((player) => !battingOrder.values.contains(player))
      .length;

  void assignBattingSlot(int slot, ReportParticipantUiModel? player) {
    if (slot < 1 || slot > 9) return;
    if (player == null) {
      battingOrder.remove(slot);
      return;
    }
    if (!battingCandidates.contains(player)) return;
    if (wouldBatAsDesignatedHitter(player)) {
      fieldAssignments[LineupFieldPosition.designatedHitter] = player;
      _enforceDhPitcherRule();
    }
    battingOrder.removeWhere((_, assigned) => assigned.id == player.id);
    battingOrder[slot] = player;
  }

  void restoreFrom(LineupDraft snapshot) {
    coarseRoles
      ..clear()
      ..addAll(snapshot.coarseRoles);
    coarseCoaches
      ..clear()
      ..addAll(snapshot.coarseCoaches);
    fineCoaches
      ..clear()
      ..addAll(snapshot.fineCoaches);
    fieldAssignments
      ..clear()
      ..addAll(snapshot.fieldAssignments);
    battingOrder
      ..clear()
      ..addAll(snapshot.battingOrder);
  }

  void moveBattingSlot(int from, int to) {
    if (from < 1 || from > 9 || to < 1 || to > 9 || from == to) return;
    final slots = [for (var slot = 1; slot <= 9; slot++) battingOrder[slot]];
    slots.insert(to - 1, slots.removeAt(from - 1));
    battingOrder.clear();
    for (var index = 0; index < slots.length; index++) {
      if (slots[index] != null) battingOrder[index + 1] = slots[index]!;
    }
  }

  void assignCoarseRole(
    ReportParticipantUiModel player,
    CoarseLineupRole role,
  ) {
    if (!coarsePool.contains(player)) return;
    if (coarseRoles[player.id] == role) {
      coarseRoles.remove(player.id);
    } else {
      coarseRoles[player.id] = role;
    }
  }

  void assignFieldPosition(
    LineupFieldPosition position,
    ReportParticipantUiModel? player,
  ) {
    if (player == null) {
      final removed = fieldAssignments.remove(position);
      if (removed != null) _removeFromBatting(removed);
      return;
    }
    if (!pool.contains(player) || !player.fineEligible) return;
    final replaced = fieldAssignments[position];
    if (replaced != null && replaced.id != player.id) {
      _removeFromBatting(replaced);
    }
    fieldAssignments.removeWhere((_, assigned) => assigned.id == player.id);
    fieldAssignments[position] = player;
    _enforceDhPitcherRule();
  }

  void _enforceDhPitcherRule() {
    if (!fieldAssignments.containsKey(LineupFieldPosition.designatedHitter)) {
      return;
    }
    final pitcher = fieldAssignments[LineupFieldPosition.pitcher];
    if (pitcher != null) _removeFromBatting(pitcher);
  }

  void _removeFromBatting(ReportParticipantUiModel player) =>
      battingOrder.removeWhere((_, assigned) => assigned.id == player.id);

  ReportParticipantUiModel? get nonBattingPitcher =>
      fieldAssignments.containsKey(LineupFieldPosition.designatedHitter)
          ? fieldAssignments[LineupFieldPosition.pitcher]
          : null;

  void resetCoarse() {
    coarseRoles.clear();
    coarseCoaches.clear();
  }

  void resetFine() {
    fieldAssignments.clear();
    battingOrder.clear();
    fineCoaches.clear();
  }

  void clearAll() {
    resetCoarse();
    resetFine();
  }
}

enum LineupLabMode { batting, reserves }

enum LineupPlanningMode { coarse, fine }

enum LineupResetScope { coarse, fine, all }

enum CoarseLineupRole { pitcher, catcher, infield, outfield }

enum LineupFieldPosition {
  pitcher('P'),
  catcher('C'),
  firstBase('1B'),
  secondBase('2B'),
  thirdBase('3B'),
  shortstop('SS'),
  leftField('LF'),
  centerField('CF'),
  rightField('RF'),
  designatedHitter('DH');

  const LineupFieldPosition(this.label);
  final String label;
}

abstract interface class LineupSummaryCopyPort {
  Future<void> copy(String summary);
}

class SystemLineupSummaryCopyPort implements LineupSummaryCopyPort {
  const SystemLineupSummaryCopyPort();

  @override
  Future<void> copy(String summary) =>
      Clipboard.setData(ClipboardData(text: summary));
}

abstract interface class OfficerReportPresentationPort {
  Future<SingleGameReportUiModel> readSingleGame({
    required String principalId,
    required String gameId,
  });
}

class CanonicalOfficerReportRepository
    implements OfficerReportPresentationPort {
  const CanonicalOfficerReportRepository(this.api,
      {this.gameLabels = const {}});

  final BasicApi api;
  final Map<String, String> gameLabels;

  @override
  Future<SingleGameReportUiModel> readSingleGame({
    required String principalId,
    required String gameId,
  }) async {
    try {
      final report = await api.attendanceReport(gameId);
      return SingleGameReportUiModel(
        gameId: report.gameId,
        gameLabel: gameLabels[report.gameId] ?? '單場出席報表',
        generatedAt: report.generatedAt,
        historyGames: report.observation.historyGames,
        historyLimit: report.observation.historyLimit,
        minimumResponseRate: report.observation.minimumResponseRate,
        demoHistories: api is OfficerDemoHistorySource
            ? {
                for (final id in [
                  ...report.attending.map((person) => person.personId),
                  ...report.notAttending.map((person) => person.personId),
                  ...report.notYetReplied.map((person) => person.personId),
                ])
                  id: (api as OfficerDemoHistorySource).demoHistoryFor(id),
              }
            : const {},
        attending: report.attending
            .map((person) => ReportParticipantUiModel(
                  id: person.personId,
                  displayName: person.displayName,
                  reply: person.reply,
                  memberNumber: person.memberNumber,
                ))
            .toList(growable: false),
        notAttending: report.notAttending
            .map((person) => ReportParticipantUiModel(
                  id: person.personId,
                  displayName: person.displayName,
                  reply: person.reply,
                  memberNumber: person.memberNumber,
                ))
            .toList(growable: false),
        notYetReplied: report.notYetReplied
            .map((person) => NotYetRepliedUiModel(
                  id: person.personId,
                  displayName: person.displayName,
                  observedReplies: person.observedReplies,
                  observedGames: person.observedGames,
                  responseRate: person.responseRate,
                  participationRate: person.participationRate,
                  nonparticipationRate: person.nonparticipationRate,
                ))
            .toList(growable: false),
      );
    } on NetworkException {
      throw const RetryableOfficerReportException();
    } on SessionExpiredException {
      throw const ExpiredOfficerReportSessionException();
    } on ApiError catch (error) {
      if (error.code == ApiErrorCode.forbidden ||
          error.code == ApiErrorCode.resourceNotFound) {
        throw const ForbiddenOfficerReportException();
      }
      if (error.code == ApiErrorCode.sessionExpired ||
          error.code == ApiErrorCode.unauthenticated) {
        throw const ExpiredOfficerReportSessionException();
      }
      if (error.retryable) throw const RetryableOfficerReportException();
      throw const ContractOfficerReportException();
    } on ContractException {
      throw const ContractOfficerReportException();
    }
  }
}

class RetryableOfficerReportException implements Exception {
  const RetryableOfficerReportException();
}

class ForbiddenOfficerReportException implements Exception {
  const ForbiddenOfficerReportException();
}

class ExpiredOfficerReportSessionException implements Exception {
  const ExpiredOfficerReportSessionException();
}

class ContractOfficerReportException implements Exception {
  const ContractOfficerReportException();
}

class DeterministicFakeOfficerReportRepository
    implements OfficerReportPresentationPort {
  DeterministicFakeOfficerReportRepository({
    SingleGameReportUiModel? report,
    this.failure,
  }) : report =
            report ?? DeterministicFakeOfficerReportRepository.fictionalReport;

  static final fictionalReport = SingleGameReportUiModel(
    gameId: 'fictional-game',
    gameLabel: '示範賽事',
    generatedAt: DateTime.utc(2026, 8, 19),
    historyGames: 8,
    historyLimit: 12,
    minimumResponseRate: 0,
    attending: [
      ReportParticipantUiModel(
        id: 'fictional-replied',
        displayName: '已回覆隊員',
        memberNumber: 18,
      ),
    ],
    notAttending: [],
    notYetReplied: [
      NotYetRepliedUiModel(
        id: 'fictional-not-yet-replied',
        displayName: '尚未回覆隊員',
        observedReplies: 7,
        observedGames: 8,
        responseRate: 88,
        participationRate: 63,
        nonparticipationRate: 25,
      ),
    ],
  );

  final SingleGameReportUiModel report;
  final Object? failure;
  final List<(String, String)> reads = [];

  @override
  Future<SingleGameReportUiModel> readSingleGame({
    required String principalId,
    required String gameId,
  }) async {
    reads.add((principalId, gameId));
    if (failure case final failure?) throw failure;
    return report;
  }
}

abstract interface class PrincipalOfficerReportCache {
  Future<SingleGameReportUiModel?> read(String principalId, String gameId);
  Future<void> write(String principalId, SingleGameReportUiModel report);
  Future<void> clearPrincipal(String principalId);
}

Future<void> reconcileFreshReportPrincipal({
  required PrincipalOfficerReportCache cache,
  required Person? previous,
  required Person current,
}) async {
  if (previous == null) return;
  final identityChanged = previous.id != current.id;
  final accessLevelDowngraded =
      current.accessLevel.index < previous.accessLevel.index;
  final grantRevoked =
      previous.canReadAttendanceReport && !current.canReadAttendanceReport;
  if (identityChanged || accessLevelDowngraded || grantRevoked) {
    await cache.clearPrincipal(previous.id);
  }
}

class InMemoryPrincipalOfficerReportCache
    implements PrincipalOfficerReportCache {
  final Map<String, SingleGameReportUiModel> _values = {};
  final List<String> clearedPrincipals = [];

  String _key(String principalId, String gameId) => '$principalId::$gameId';

  @override
  Future<SingleGameReportUiModel?> read(
    String principalId,
    String gameId,
  ) async =>
      _values[_key(principalId, gameId)];

  @override
  Future<void> write(String principalId, SingleGameReportUiModel report) async {
    _values[_key(principalId, report.gameId)] = report;
  }

  @override
  Future<void> clearPrincipal(String principalId) async {
    _values.removeWhere((key, _) => key.startsWith('$principalId::'));
    clearedPrincipals.add(principalId);
  }
}

class DurablePrincipalOfficerReportCache
    implements PrincipalOfficerReportCache {
  const DurablePrincipalOfficerReportCache(this.store, this.installationId);

  static const _version = 1;
  static const _maximumReports = 20;
  static const maximumEncodedBytes = 65536;
  static const _maximumIdCharacters = 256;
  static const _maximumLabelCharacters = 300;
  static const _maximumDisplayNameCharacters = 120;
  final DurableStore store;
  final String installationId;

  String _key(String principalId) =>
      'officer-report-cache:v1:$installationId:${Uri.encodeComponent(principalId)}';

  String get _installationPrefix => 'officer-report-cache:v1:$installationId:';

  Future<bool> observeAnyPresence() async =>
      await store.countKeysWithPrefix(_installationPrefix, maximum: 0) > 0;

  Future<void> clearInstallation() =>
      store.deleteKeysWithPrefix(_installationPrefix);

  @override
  Future<SingleGameReportUiModel?> read(
      String principalId, String gameId) async {
    final reports = await _readAll(principalId);
    for (final report in reports) {
      if (report.gameId == gameId) return report;
    }
    return null;
  }

  @override
  Future<void> write(String principalId, SingleGameReportUiModel report) async {
    _validate(report);
    final reports = await _readAll(principalId);
    reports.removeWhere((item) => item.gameId == report.gameId);
    reports.add(report);
    if (reports.length > _maximumReports) {
      reports.removeRange(0, reports.length - _maximumReports);
    }
    final encoded = jsonEncode({
      'version': _version,
      'reports': reports.map(_encode).toList(growable: false),
    });
    if (utf8.encode(encoded).length > maximumEncodedBytes) {
      throw const FormatException('report cache capacity exceeded');
    }
    await store.write(_key(principalId), encoded);
  }

  @override
  Future<void> clearPrincipal(String principalId) =>
      store.delete(_key(principalId));

  Future<List<SingleGameReportUiModel>> _readAll(String principalId) async {
    final key = _key(principalId);
    final raw = await store.read(key);
    if (raw == null) return [];
    try {
      if (utf8.encode(raw).length > maximumEncodedBytes) {
        throw const FormatException('oversized report cache');
      }
      final value = jsonDecode(raw) as Map<String, dynamic>;
      if (value['version'] != _version) {
        throw const FormatException('unknown cache version');
      }
      final values = value['reports'] as List<dynamic>;
      if (values.length > _maximumReports) {
        throw const FormatException('unbounded report cache');
      }
      return values
          .map((item) => _decode(item as Map<String, dynamic>))
          .toList(growable: true);
    } on Object {
      await store.delete(key);
      return [];
    }
  }

  static Map<String, dynamic> _encode(SingleGameReportUiModel report) => {
        'game_id': report.gameId,
        'game_label': report.gameLabel,
        'generated_at': report.generatedAt.toUtc().toIso8601String(),
        'history_games': report.historyGames,
        'history_limit': report.historyLimit,
        'minimum_response_rate': report.minimumResponseRate,
        'attending': report.attending.map(_encodeParticipant).toList(),
        'not_attending': report.notAttending.map(_encodeParticipant).toList(),
        'not_yet_replied': report.notYetReplied
            .map((person) => {
                  ..._encodeParticipant(person),
                  'observed_replies': person.observedReplies,
                  'observed_games': person.observedGames,
                  'response_rate': person.responseRate,
                  'participation_rate': person.participationRate,
                  'nonparticipation_rate': person.nonparticipationRate,
                })
            .toList(),
      };

  static Map<String, dynamic> _encodeParticipant(
          ReportParticipantUiModel person) =>
      {
        'id': person.id,
        'display_name': person.displayName,
        if (person.reply != null) 'reply': person.reply!.wire,
        if (person.memberNumber != null) 'member_number': person.memberNumber,
      };

  static SingleGameReportUiModel _decode(Map<String, dynamic> value) {
    final generatedAt = DateTime.parse(value['generated_at'] as String);
    if (!generatedAt.isUtc) throw const FormatException('non-UTC cache time');
    final report = SingleGameReportUiModel(
      gameId: value['game_id'] as String,
      gameLabel: value['game_label'] as String,
      generatedAt: generatedAt,
      historyGames: value['history_games'] as int,
      historyLimit: value['history_limit'] as int,
      minimumResponseRate: value['minimum_response_rate'] as int,
      attending: _decodeParticipants(value['attending']),
      notAttending: _decodeParticipants(value['not_attending']),
      notYetReplied: (value['not_yet_replied'] as List<dynamic>).map((item) {
        final person = item as Map<String, dynamic>;
        return NotYetRepliedUiModel(
          id: person['id'] as String,
          displayName: person['display_name'] as String,
          observedReplies: person['observed_replies'] as int,
          observedGames: person['observed_games'] as int,
          responseRate: person['response_rate'] as int,
          participationRate: person['participation_rate'] as int,
          nonparticipationRate: person['nonparticipation_rate'] as int,
        );
      }).toList(growable: false),
    );
    _validate(report);
    return report;
  }

  static void _validate(SingleGameReportUiModel report) {
    if (!_validText(report.gameId, _maximumIdCharacters) ||
        !_validText(report.gameLabel, _maximumLabelCharacters) ||
        report.historyGames < 0 ||
        !const {5, 8, 12, 20}.contains(report.historyLimit) ||
        report.minimumResponseRate < 0 ||
        report.minimumResponseRate > 100 ||
        report.minimumResponseRate % 10 != 0 ||
        report.attending.length +
                report.notAttending.length +
                report.notYetReplied.length >
            200 ||
        [...report.attending, ...report.notAttending].any((person) =>
            !_validText(person.id, _maximumIdCharacters) ||
            !_validText(person.displayName, _maximumDisplayNameCharacters) ||
            (person.memberNumber != null &&
                (person.memberNumber! < 0 || person.memberNumber! > 999))) ||
        report.notYetReplied.any((person) =>
            !_validText(person.id, _maximumIdCharacters) ||
            !_validText(person.displayName, _maximumDisplayNameCharacters) ||
            person.observedReplies < 1 ||
            person.observedGames < 1 ||
            !_validPercentage(person.responseRate) ||
            !_validPercentage(person.participationRate) ||
            !_validPercentage(person.nonparticipationRate))) {
      throw const FormatException('invalid cached report');
    }
  }

  static bool _validPercentage(int value) => value >= 0 && value <= 100;
  static bool _validText(String value, int maximumCharacters) =>
      value.isNotEmpty && value.runes.length <= maximumCharacters;

  static List<ReportParticipantUiModel> _decodeParticipants(Object? value) =>
      (value as List<dynamic>).map((item) {
        final person = item as Map<String, dynamic>;
        return ReportParticipantUiModel(
          id: person['id'] as String,
          displayName: person['display_name'] as String,
          reply: person['reply'] == null
              ? null
              : AttendanceReplyWire.parse(person['reply']),
          memberNumber: person['member_number'] as int?,
        );
      }).toList(growable: false);
}

enum OfficerReportViewState {
  loading,
  empty,
  ready,
  retryableError,
  forbidden,
  sessionExpired,
  contractError,
  offlineCached,
}

enum OfficerReportLoadProvenance { freshServer, offlineCache }

enum CanonicalOfficerReportState { ready, empty, offlineCachedReadonly }

class OfficerReportController extends ChangeNotifier {
  OfficerReportController({
    required this.repository,
    required this.cache,
    this.lineupSummaryCopyPort = const SystemLineupSummaryCopyPort(),
  });

  final OfficerReportPresentationPort repository;
  final PrincipalOfficerReportCache cache;
  final LineupSummaryCopyPort lineupSummaryCopyPort;

  String? _principalId;
  ManagementReportReadGrant _grant = const ManagementReportReadGrant.denied();
  ManagementPresentationRoute _route = ManagementPresentationRoute.home;
  OfficerReportViewState state = OfficerReportViewState.empty;
  SingleGameReportUiModel? report;
  DateTime? lastSyncedAt;
  OfficerReportLoadProvenance? _loadProvenance;
  LineupDraft? _lineupDraft;
  String? _lineupDraftGameId;

  String? get principalId => _principalId;
  ManagementPresentationRoute get route => _route;
  RealModePresentationPolicy get policy => RealModePresentationPolicy(_grant);
  bool get mutationsEnabled => false;

  LineupDraft lineupDraftFor(SingleGameReportUiModel report) {
    if (_lineupDraft == null || _lineupDraftGameId != report.gameId) {
      _lineupDraft = LineupDraft.fromReport(report);
      _lineupDraftGameId = report.gameId;
    }
    return _lineupDraft!;
  }

  Future<void> applyFreshPrincipal({
    required String principalId,
    required ManagementReportReadGrant reportReadGrant,
  }) async {
    final previousPrincipal = _principalId;
    final identityChanged =
        previousPrincipal != null && previousPrincipal != principalId;
    final downgraded = previousPrincipal == principalId &&
        _grant.isGranted &&
        !reportReadGrant.isGranted;
    if (identityChanged) await cache.clearPrincipal(previousPrincipal);
    if (downgraded) await cache.clearPrincipal(principalId);
    _principalId = principalId;
    _grant = reportReadGrant;
    if (identityChanged || downgraded || !reportReadGrant.isGranted) {
      _revokePresentation();
    }
    notifyListeners();
  }

  bool open(ManagementPresentationRoute requested) {
    if (!policy.canReach(requested)) {
      _revokePresentation();
      notifyListeners();
      return false;
    }
    _route = requested;
    notifyListeners();
    return true;
  }

  Future<void> loadSingleGame(
    String gameId, {
    required bool online,
    DateTime? syncedAt,
  }) async {
    final principal = _principalId;
    if (principal == null ||
        !policy.canReach(ManagementPresentationRoute.singleGameReport)) {
      _revokePresentation();
      state = OfficerReportViewState.forbidden;
      notifyListeners();
      return;
    }
    _route = ManagementPresentationRoute.singleGameReport;
    state = OfficerReportViewState.loading;
    _loadProvenance = null;
    notifyListeners();
    if (!online) {
      final cached = await cache.read(principal, gameId);
      report = cached;
      state = cached == null
          ? OfficerReportViewState.retryableError
          : OfficerReportViewState.offlineCached;
      _loadProvenance =
          cached == null ? null : OfficerReportLoadProvenance.offlineCache;
      notifyListeners();
      return;
    }
    try {
      final loaded = await repository.readSingleGame(
        principalId: principal,
        gameId: gameId,
      );
      report = loaded;
      lastSyncedAt = (syncedAt ?? DateTime.now()).toUtc();
      await cache.write(principal, loaded);
      state = loaded.attending.isEmpty &&
              loaded.notAttending.isEmpty &&
              loaded.notYetReplied.isEmpty &&
              loaded.historyGames == 0
          ? OfficerReportViewState.empty
          : OfficerReportViewState.ready;
      _loadProvenance = OfficerReportLoadProvenance.freshServer;
    } on ForbiddenOfficerReportException {
      await cache.clearPrincipal(principal);
      _revokePresentation();
      state = OfficerReportViewState.forbidden;
    } on ExpiredOfficerReportSessionException {
      await cache.clearPrincipal(principal);
      _revokePresentation();
      state = OfficerReportViewState.sessionExpired;
    } on RetryableOfficerReportException {
      state = OfficerReportViewState.retryableError;
    } on ContractOfficerReportException {
      state = OfficerReportViewState.contractError;
    }
    notifyListeners();
  }

  void _revokePresentation() {
    _route = ManagementPresentationRoute.home;
    report = null;
    _lineupDraft = null;
    _lineupDraftGameId = null;
    lastSyncedAt = null;
    _loadProvenance = null;
  }
}

class OfficerReadOnlyShell extends StatelessWidget {
  const OfficerReadOnlyShell({super.key, required this.controller});

  final OfficerReportController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final destinations = controller.policy.bottomDestinations;
          return Scaffold(
            appBar: AppBar(title: const Text('隊務報表')),
            body: switch (controller.route) {
              ManagementPresentationRoute.home =>
                const Center(child: Text('首頁')),
              ManagementPresentationRoute.schedule =>
                const Center(child: Text('賽程')),
              ManagementPresentationRoute.notifications =>
                const Center(child: Text('通知')),
              ManagementPresentationRoute.account =>
                const Center(child: Text('帳號')),
              ManagementPresentationRoute.reportsHub => _ReportHub(controller),
              ManagementPresentationRoute.singleGameReport =>
                OfficerReportPanel(
                  controller: controller,
                ),
            },
            bottomNavigationBar: NavigationBar(
              selectedIndex: switch (controller.route) {
                ManagementPresentationRoute.home => 0,
                ManagementPresentationRoute.schedule => 1,
                ManagementPresentationRoute.notifications => 2,
                ManagementPresentationRoute.account => 3,
                ManagementPresentationRoute.reportsHub ||
                ManagementPresentationRoute.singleGameReport =>
                  4,
              },
              onDestinationSelected: (index) =>
                  controller.open(destinations[index]),
              destinations: [
                for (final destination in destinations)
                  NavigationDestination(
                    icon: Icon(switch (destination) {
                      ManagementPresentationRoute.home => Icons.home_outlined,
                      ManagementPresentationRoute.schedule =>
                        Icons.event_outlined,
                      ManagementPresentationRoute.notifications =>
                        Icons.notifications_outlined,
                      ManagementPresentationRoute.account =>
                        Icons.person_outline,
                      ManagementPresentationRoute.reportsHub =>
                        Icons.assessment_outlined,
                      ManagementPresentationRoute.singleGameReport =>
                        throw StateError('detail is not a bottom destination'),
                    }),
                    label: switch (destination) {
                      ManagementPresentationRoute.home => '首頁',
                      ManagementPresentationRoute.schedule => '賽程',
                      ManagementPresentationRoute.notifications => '通知',
                      ManagementPresentationRoute.account => '帳號',
                      ManagementPresentationRoute.reportsHub => '管理',
                      ManagementPresentationRoute.singleGameReport =>
                        throw StateError('detail is not a bottom destination'),
                    },
                  ),
              ],
            ),
          );
        },
      );
}

class AttendanceOverviewPage extends StatefulWidget {
  const AttendanceOverviewPage({
    super.key,
    required this.api,
    required this.person,
    required this.online,
    required this.games,
    required this.onOpenGame,
    this.cache,
  });

  final BasicApi api;
  final Person person;
  final bool online;
  final List<Game> games;
  final Future<void> Function(Game) onOpenGame;
  final PrincipalOfficerReportCache? cache;

  @override
  State<AttendanceOverviewPage> createState() => _AttendanceOverviewPageState();
}

class _AttendanceOverviewPageState extends State<AttendanceOverviewPage> {
  final _reports = <String, Future<SingleGameReportUiModel?>>{};

  @override
  void didUpdateWidget(covariant AttendanceOverviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.person.id != widget.person.id ||
        oldWidget.online != widget.online ||
        oldWidget.person.canReadAttendanceReport !=
            widget.person.canReadAttendanceReport) {
      _reports.clear();
    }
  }

  Future<SingleGameReportUiModel?> _read(Game game) async {
    final api = widget.api;
    final generation = api.session.generation;
    final principal = widget.person.id;
    final report = widget.online
        ? await CanonicalOfficerReportRepository(api)
            .readSingleGame(principalId: principal, gameId: game.id)
        : await widget.cache?.read(principal, game.id);
    return mounted &&
            api.session.generation == generation &&
            widget.api == api &&
            widget.person.id == principal &&
            widget.person.canReadAttendanceReport
        ? report
        : null;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.person.canReadAttendanceReport ||
        widget.person.accessLevel == AccessLevel.basic) {
      return const SizedBox.shrink();
    }
    return ColoredBox(
      color: context.appTokens.canvas,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: widget.games.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: AppPageTitle(
                title: '出席報表',
                subtitle: widget.games.isEmpty
                    ? '目前沒有賽事。'
                    : widget.online
                        ? '比較各場回覆，點賽事看名單、追蹤與試排。'
                        : '離線顯示已載入的出席報表。',
              ),
            );
          }
          final game = widget.games[index - 1];
          return ReportGameCard(
            key: ValueKey('attendance-overview-${game.id}'),
            game: game,
            stats: FutureBuilder<SingleGameReportUiModel?>(
              future: _reports.putIfAbsent(game.id, () => _read(game)),
              builder: (context, snapshot) {
                final muted = Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.appTokens.muted);
                if (snapshot.connectionState != ConnectionState.done) {
                  return Text('載入出席狀態…', style: muted);
                }
                final report = snapshot.data;
                if (report == null) return Text('出席資料暫時無法查看', style: muted);
                return _OverviewStats(report: report);
              },
            ),
            onTap: () async {
              await widget.onOpenGame(game);
              if (mounted) setState(() => _reports.remove(game.id));
            },
          );
        },
      ),
    );
  }
}

class _OverviewStats extends StatelessWidget {
  const _OverviewStats({required this.report});

  final SingleGameReportUiModel report;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final counts = <AttendanceReply?, int>{};
    for (final person in [...report.attending, ...report.notAttending]) {
      counts.update(person.reply, (count) => count + 1, ifAbsent: () => 1);
    }
    final unanswered = report.notYetReplied.length;
    final label = Theme.of(context).textTheme.labelMedium;
    Widget count(AttendanceReply? reply, int value) => Semantics(
          label: reply == null
              ? '尚未回覆 $value 人'
              : '${_participantReplyLabel(reply)} $value 人',
          excludeSemantics: true,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '${attendanceReplyEmoji(reply)} '),
            TextSpan(
                text: '$value',
                style: appNumericStyle(size: 16, color: tokens.text)),
          ])),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ReplyRatioBar(counts: {...counts, null: unanswered}, height: 6),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: Wrap(spacing: 10, runSpacing: 4, children: [
            for (final reply in AttendanceReply.values)
              if ((counts[reply] ?? 0) > 0 ||
                  reply == AttendanceReply.attending ||
                  reply == AttendanceReply.notAttending)
                count(reply, counts[reply] ?? 0),
          ]),
        ),
        const SizedBox(width: 8),
        Semantics(
          label: '待追蹤 $unanswered 人',
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: unanswered > 0 ? tokens.dangerSoft : tokens.successSoft,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              unanswered > 0
                  ? '${attendanceReplyEmoji(null)} $unanswered 待追蹤'
                  : '無待追蹤',
              style: label?.copyWith(
                color: unanswered > 0 ? tokens.danger : tokens.success,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ]),
    ]);
  }
}

const _reportWeekdays = ['一', '二', '三', '四', '五', '六', '日'];

String _reportClock(DateTime local) =>
    '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';

String _reportDay(DateTime local) =>
    '${local.month}/${local.day} 週${_reportWeekdays[local.weekday - 1]}';

Color _replyTone(AppVisualTokens tokens, AttendanceReply? reply) =>
    switch (reply) {
      AttendanceReply.attending => tokens.success,
      AttendanceReply.notAttending => tokens.danger,
      AttendanceReply.arrivingLate ||
      AttendanceReply.leavingEarly =>
        tokens.warning,
      AttendanceReply.undecided => tokens.muted,
      null => tokens.border,
    };

/// Thin stacked bar of reply counts; `null` counts unanswered people.
class ReplyRatioBar extends StatelessWidget {
  const ReplyRatioBar({super.key, required this.counts, this.height = 8});

  final Map<AttendanceReply?, int> counts;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final present = [
      for (final reply in [...AttendanceReply.values, null])
        if ((counts[reply] ?? 0) > 0) reply
    ];
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: present.isEmpty
              ? ColoredBox(color: tokens.border)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final reply in present)
                      Expanded(
                        flex: counts[reply]!,
                        child: ColoredBox(color: _replyTone(tokens, reply)),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Game row shared by the officer report lists.
class ReportGameCard extends StatelessWidget {
  const ReportGameCard({
    super.key,
    required this.game,
    required this.onTap,
    this.stats,
  });

  final Game game;
  final VoidCallback onTap;
  final Widget? stats;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final start = game.startAt.toLocal();
    final location = game.location?.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              ReportDateBlock(start: start),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${game.homeTeam ?? '主隊'} vs ${game.awayTeam ?? '客隊'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        _reportClock(start),
                        if (location != null && location.isNotEmpty) location,
                      ].join('・'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(color: tokens.muted),
                    ),
                    if (stats != null) ...[
                      const SizedBox(height: 10),
                      stats!,
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, color: tokens.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

class ReportDateBlock extends StatelessWidget {
  const ReportDateBlock({super.key, required this.start});

  final DateTime start;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Container(
      width: 56,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: tokens.canvas,
        borderRadius: BorderRadius.circular(12),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${start.month}/${start.day}',
              style: appNumericStyle(
                  size: 22, color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 2),
          Text('週${_reportWeekdays[start.weekday - 1]}',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: tokens.muted)),
        ]),
      ),
    );
  }
}

class GameAttendanceTracking extends StatefulWidget {
  const GameAttendanceTracking({
    super.key,
    required this.api,
    required this.game,
    required this.person,
    required this.reply,
    this.cache,
  });

  final BasicApi api;
  final Game game;
  final Person person;
  final AttendanceReply? reply;
  final PrincipalOfficerReportCache? cache;

  @override
  State<GameAttendanceTracking> createState() => _GameAttendanceTrackingState();
}

class _GameAttendanceTrackingState extends State<GameAttendanceTracking> {
  late final OfficerReportController _controller;

  @override
  void initState() {
    super.initState();
    _controller = OfficerReportController(
      repository: CanonicalOfficerReportRepository(widget.api),
      cache: widget.cache ?? InMemoryPrincipalOfficerReportCache(),
    );
    _controller.applyFreshPrincipal(
      principalId: widget.person.id,
      reportReadGrant: widget.person.canReadAttendanceReport
          ? const ManagementReportReadGrant.granted()
          : const ManagementReportReadGrant.denied(),
    );
    _load();
  }

  void _load() => _controller.loadSingleGame(widget.game.id, online: true);

  @override
  void didUpdateWidget(covariant GameAttendanceTracking oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reply != widget.reply) _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final report = _controller.report;
          if (_controller.state == OfficerReportViewState.ready &&
              report != null) {
            return _ReportContents(
              report: report,
              offline: false,
              controller: _controller,
              showLineupEntry: false,
              trackingOnly: true,
            );
          }
          return AppSurfaceCard(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('待追蹤',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                  switch (_controller.state) {
                    OfficerReportViewState.loading => '載入中…',
                    OfficerReportViewState.empty => '目前沒有待回覆名單。',
                    _ => '暫時無法載入待回覆名單。',
                  },
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: context.appTokens.muted)),
              if (_controller.state == OfficerReportViewState.retryableError)
                TextButton(onPressed: _load, child: const Text('重試')),
            ]),
          );
        },
      );
}

class CanonicalManagementReportsPage extends StatefulWidget {
  const CanonicalManagementReportsPage({
    super.key,
    required this.api,
    required this.person,
    required this.games,
    required this.online,
    this.cache,
    this.initialGameId,
    this.initialLineupMode,
  });

  final BasicApi api;
  final Person person;
  final List<Game> games;
  final bool online;
  final PrincipalOfficerReportCache? cache;
  final String? initialGameId;
  final LineupPlanningMode? initialLineupMode;

  @override
  State<CanonicalManagementReportsPage> createState() =>
      _CanonicalManagementReportsPageState();
}

class _CanonicalManagementReportsPageState
    extends State<CanonicalManagementReportsPage> {
  late final OfficerReportController controller;

  @override
  void initState() {
    super.initState();
    controller = OfficerReportController(
      repository: CanonicalOfficerReportRepository(widget.api, gameLabels: {
        for (final game in widget.games)
          game.id: '${game.homeTeam ?? '主隊'} vs ${game.awayTeam ?? '客隊'}',
      }),
      cache: widget.cache ?? InMemoryPrincipalOfficerReportCache(),
    );
    controller.applyFreshPrincipal(
      principalId: widget.person.id,
      reportReadGrant: widget.person.canReadAttendanceReport
          ? const ManagementReportReadGrant.granted()
          : const ManagementReportReadGrant.denied(),
    );
    if (widget.initialGameId != null && widget.person.canReadAttendanceReport) {
      controller.loadSingleGame(widget.initialGameId!, online: widget.online);
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final mode = widget.initialLineupMode;
          final report = controller.report;
          final offline =
              controller.state == OfficerReportViewState.offlineCached;
          if (widget.person.canReadAttendanceReport &&
              mode != null &&
              report != null &&
              (offline || controller.state == OfficerReportViewState.ready)) {
            return _LineupLabPage(
              key: ValueKey(report.gameId),
              draft: controller.lineupDraftFor(report),
              offline: offline,
              copyPort: controller.lineupSummaryCopyPort,
              initialMode: mode,
            );
          }
          return _buildReport(context);
        },
      );

  Widget _buildReport(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('出席報表')),
        body: !widget.person.canReadAttendanceReport
            ? Semantics(
                key: const ValueKey('management-route-forbidden'),
                label: '沒有報表讀取權限',
                child: const Center(child: Text('沒有報表讀取權限')),
              )
            : ListenableBuilder(
                listenable: controller,
                builder: (context, _) => controller.route ==
                            ManagementPresentationRoute.singleGameReport ||
                        const {
                          OfficerReportViewState.forbidden,
                          OfficerReportViewState.sessionExpired,
                          OfficerReportViewState.contractError,
                        }.contains(controller.state)
                    ? OfficerReportPanel(
                        controller: controller,
                        showLineupEntry: widget.initialLineupMode == null,
                      )
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          const AppPageTitle(
                              title: '出席報表', subtitle: '選擇賽事，查看回覆與試排守位'),
                          const SizedBox(height: 16),
                          if (!widget.online) ...[
                            const AppNoticePanel(
                                icon: Icons.cloud_off,
                                title: '目前離線',
                                message: '只顯示此帳號已載入的報表，內容可能不是最新。'),
                            const SizedBox(height: 12),
                          ],
                          if (widget.games.isEmpty)
                            const AppStatusPanel(
                                icon: Icons.event_busy,
                                title: '目前沒有賽事',
                                message: '可查看的賽事出現後，就能在這裡開啟出席報表。'),
                          for (final game in widget.games)
                            ReportGameCard(
                              key: ValueKey('report-game-${game.id}'),
                              game: game,
                              onTap: () => controller.loadSingleGame(
                                game.id,
                                online: widget.online,
                              ),
                            ),
                        ],
                      ),
              ),
      );
}

class _ReportHub extends StatelessWidget {
  const _ReportHub(this.controller);

  final OfficerReportController controller;

  @override
  Widget build(BuildContext context) => ListTile(
        key: const ValueKey('single-game-report-entry'),
        leading: const Icon(Icons.fact_check_outlined),
        title: const Text('單場出席報表'),
        subtitle: const Text('唯讀'),
        onTap: () =>
            controller.open(ManagementPresentationRoute.singleGameReport),
      );
}

class OfficerReportPanel extends StatelessWidget {
  const OfficerReportPanel({
    super.key,
    required this.controller,
    this.diagnosticEnabled = false,
    this.showLineupEntry = true,
  });

  final OfficerReportController controller;
  final bool diagnosticEnabled;
  final bool showLineupEntry;

  @override
  Widget build(BuildContext context) {
    final semantics = switch (controller.state) {
      OfficerReportViewState.loading => '報表載入中',
      OfficerReportViewState.empty => '此賽事目前沒有回覆資料',
      OfficerReportViewState.ready => '單場出席報表',
      OfficerReportViewState.retryableError => '報表暫時無法載入，請重試',
      OfficerReportViewState.forbidden => '沒有報表讀取權限',
      OfficerReportViewState.sessionExpired => '登入已逾期，報表已關閉',
      OfficerReportViewState.contractError => '報表讀取發生問題，請稍後再試',
      OfficerReportViewState.offlineCached => '離線中，顯示上次的報表',
    };
    final diagnosticState =
        DebugOfficerReportProjection.fromController(controller);
    final showDiagnostic = diagnosticState != null &&
        DebugOfficerReportProjection.shouldRender(
          debugBuild: kDebugMode,
          diagnosticEnabled: diagnosticEnabled,
        );
    final content = switch (controller.state) {
      OfficerReportViewState.loading => const Center(
          child: CircularProgressIndicator(),
        ),
      OfficerReportViewState.ready ||
      OfficerReportViewState.offlineCached =>
        _ReportContents(
          report: controller.report!,
          offline: controller.state == OfficerReportViewState.offlineCached,
          controller: controller,
          showLineupEntry: showLineupEntry,
        ),
      _ => Center(child: Text(semantics)),
    };
    return Semantics(
      key: ValueKey('officer-report-${controller.state.name}'),
      label: semantics,
      liveRegion: true,
      child: showDiagnostic
          ? Column(
              children: [
                DebugOfficerReportProjection(state: diagnosticState),
                Expanded(child: content),
              ],
            )
          : content,
    );
  }
}

class DebugOfficerReportProjection extends StatelessWidget {
  const DebugOfficerReportProjection({super.key, required this.state});

  final CanonicalOfficerReportState state;

  static bool shouldRender({
    required bool debugBuild,
    required bool diagnosticEnabled,
  }) =>
      debugBuild && diagnosticEnabled;

  static CanonicalOfficerReportState? canonicalState({
    required bool freshReady,
    required bool freshEmpty,
    required bool offlineCachedReadonly,
    required int enabledWriteControlCount,
  }) {
    if (enabledWriteControlCount != 0) return null;
    final candidates = <CanonicalOfficerReportState>[
      if (freshReady) CanonicalOfficerReportState.ready,
      if (freshEmpty) CanonicalOfficerReportState.empty,
      if (offlineCachedReadonly)
        CanonicalOfficerReportState.offlineCachedReadonly,
    ];
    return candidates.length == 1 ? candidates.single : null;
  }

  static CanonicalOfficerReportState? fromController(
    OfficerReportController controller,
  ) {
    final report = controller.report;
    final reportIsEmpty = report != null &&
        report.attending.isEmpty &&
        report.notAttending.isEmpty &&
        report.notYetReplied.isEmpty &&
        report.historyGames == 0;
    return canonicalState(
      freshReady: controller.state == OfficerReportViewState.ready &&
          controller._loadProvenance ==
              OfficerReportLoadProvenance.freshServer &&
          report != null &&
          !reportIsEmpty,
      freshEmpty: controller.state == OfficerReportViewState.empty &&
          controller._loadProvenance ==
              OfficerReportLoadProvenance.freshServer &&
          reportIsEmpty,
      offlineCachedReadonly:
          controller.state == OfficerReportViewState.offlineCached &&
              controller._loadProvenance ==
                  OfficerReportLoadProvenance.offlineCache &&
              report != null,
      enabledWriteControlCount: controller.mutationsEnabled ? 1 : 0,
    );
  }

  String get _token => switch (state) {
        CanonicalOfficerReportState.ready => 'ready',
        CanonicalOfficerReportState.empty => 'empty',
        CanonicalOfficerReportState.offlineCachedReadonly =>
          'offline_cached_readonly',
      };

  @override
  Widget build(BuildContext context) => Semantics(
        key: const ValueKey('debug-officer-report-projection'),
        label: '偵錯報表投影：$_token；已啟用寫入控制：0',
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text('$_token；已啟用寫入控制：0'),
        ),
      );
}

class _ReportContents extends StatefulWidget {
  const _ReportContents({
    required this.report,
    required this.offline,
    required this.controller,
    required this.showLineupEntry,
    this.trackingOnly = false,
  });

  final SingleGameReportUiModel report;
  final bool offline;
  final OfficerReportController controller;
  final bool showLineupEntry;
  final bool trackingOnly;

  @override
  State<_ReportContents> createState() => _ReportContentsState();
}

class _ReportContentsState extends State<_ReportContents> {
  late LineupDraft _draft;
  int _historyLimit = 12, _minimumRate = 0;
  int _appliedHistory = 12, _appliedRate = 0;

  NotYetRepliedUiModel _observedPerson(NotYetRepliedUiModel person) {
    final history = widget.report.demoHistories[person.id];
    if (history == null) return person;
    final rows = history.take(_appliedHistory).toList();
    final replied = rows.where((row) => row.reply != null).length;
    final attending = rows
        .where((row) =>
            row.reply == AttendanceReply.attending ||
            row.reply == AttendanceReply.arrivingLate ||
            row.reply == AttendanceReply.leavingEarly)
        .length;
    int rate(int value) =>
        rows.isEmpty ? 0 : (value * 100 / rows.length).round();
    return NotYetRepliedUiModel(
        id: person.id,
        displayName: person.displayName,
        observedReplies: replied,
        observedGames: rows.length,
        responseRate: rate(replied),
        participationRate: rate(attending),
        nonparticipationRate: rate(replied - attending));
  }

  @override
  void initState() {
    super.initState();
    _draft = widget.controller.lineupDraftFor(widget.report);
  }

  @override
  void didUpdateWidget(covariant _ReportContents oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report.gameId != widget.report.gameId) {
      _draft = widget.controller.lineupDraftFor(widget.report);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final insights = AttendanceInsights(report);
    final unanswered = report.notYetReplied
        .map(_observedPerson)
        .where((person) =>
            report.demoHistories.isEmpty ||
            (_appliedRate == 0
                ? person.observedReplies > 0
                : person.responseRate >= _appliedRate))
        .toList()
      ..sort((a, b) => b.responseRate.compareTo(a.responseRate));
    return Material(
      color:
          widget.trackingOnly ? Colors.transparent : context.appTokens.canvas,
      child: ListView(
        padding:
            widget.trackingOnly ? EdgeInsets.zero : const EdgeInsets.all(16),
        shrinkWrap: widget.trackingOnly,
        physics:
            widget.trackingOnly ? const NeverScrollableScrollPhysics() : null,
        children: [
          if (!widget.trackingOnly) ...[
            _ReportHeader(report: report, insights: insights),
            const SizedBox(height: 12),
            if (widget.offline) ...[
              const AppNoticePanel(
                icon: Icons.cloud_off,
                title: '目前離線，只能查看',
                message: '這是上次載入的報表，內容可能不是最新。',
              ),
              const SizedBox(height: 12),
            ],
            if (widget.showLineupEntry) ...[
              _LineupEntryCard(
                key: const ValueKey('lineup-lab-entry'),
                onTap: report.attending.isEmpty
                    ? null
                    : () async {
                        final updated = await Navigator.of(context)
                            .push<LineupDraft>(MaterialPageRoute(
                          builder: (_) => _LineupLabPage(
                            draft: _draft,
                            offline: widget.offline,
                            copyPort: widget.controller.lineupSummaryCopyPort,
                          ),
                        ));
                        if (updated != null && mounted) {
                          setState(() => _draft = updated);
                        }
                      },
              ),
              const SizedBox(height: 12),
            ],
          ],
          _trackingCard(context, report, insights, unanswered),
          if (!widget.trackingOnly) ...[
            const SizedBox(height: 4),
            AttendanceRepliesCard(
              key: const ValueKey('attendance-insights'),
              people: [
                for (final person in [
                  ...report.attending,
                  ...report.notAttending
                ])
                  (
                    id: person.id,
                    name: person.displayName,
                    reply: person.reply,
                    onTap: () => _openPerson(context, person),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _trackingCard(
    BuildContext context,
    SingleGameReportUiModel report,
    AttendanceInsights insights,
    List<NotYetRepliedUiModel> unanswered,
  ) {
    final launcher = ReportReminderHost.maybeOf(context);
    if (launcher == null || widget.offline) {
      return _trackingCardWith(context, report, insights, unanswered, null);
    }
    return ValueListenableBuilder<ReminderLauncher?>(
      valueListenable: launcher,
      builder: (context, remind, _) =>
          _trackingCardWith(context, report, insights, unanswered, remind),
    );
  }

  Widget _trackingCardWith(
    BuildContext context,
    SingleGameReportUiModel report,
    AttendanceInsights insights,
    List<NotYetRepliedUiModel> unanswered,
    ReminderLauncher? remind,
  ) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.bodySmall?.copyWith(color: tokens.muted);
    return AppSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('待追蹤',
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ),
          insights.unanswered > 0
              ? AppStatusBadge(
                  label: '${insights.unanswered} 人待追蹤',
                  tone: AppStatusTone.danger)
              : const AppStatusBadge(
                  label: '無待追蹤', tone: AppStatusTone.success),
        ]),
        const SizedBox(height: 4),
        Text('本場待追蹤 ${insights.unanswered} 人・符合篩選 ${unanswered.length} 人',
            style: muted),
        const SizedBox(height: 12),
        if (report.demoHistories.isNotEmpty)
          _filterPanel(context)
        else
          Text(
              '觀察近 ${report.historyGames} / ${report.historyLimit} 場・${_rateLabel(report.minimumResponseRate)}',
              style: textTheme.bodyMedium),
        const SizedBox(height: 8),
        Text('待追蹤：本場還沒回覆，但近期至少回過 1 場。依回覆率由高到低排列，只計算系統裡有紀錄的賽事。', style: muted),
        if (unanswered.isEmpty)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('目前沒有符合條件的待追蹤球員。', style: textTheme.bodyMedium)),
        for (final (index, participant) in unanswered.indexed) ...[
          if (index > 0) Divider(height: 1, color: tokens.border),
          _TrackingRow(
            key: ValueKey('tracking-${participant.id}'),
            participant: participant,
            onTap: () => _openPerson(context, participant),
            onRemind: remind == null
                ? null
                : () => remind(
                      context,
                      ReminderRequest(
                        gameId: report.gameId,
                        gameLabel: report.gameLabel,
                        personId: participant.id,
                        displayName: participant.displayName,
                      ),
                    ),
          ),
        ],
      ]),
    );
  }

  Widget _filterPanel(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    Widget field(String label, Widget dropdown) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: textTheme.labelSmall?.copyWith(color: tokens.muted)),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: DropdownButtonHideUnderline(child: dropdown),
            ),
          ],
        );
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.canvas,
          borderRadius: BorderRadius.circular(12),
        ),
        child: ExpansionTile(
          key: const ValueKey('report-filter-settings'),
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          leading: Icon(Icons.tune, size: 20, color: tokens.muted),
          title: Text('歷史篩選條件', style: textTheme.titleSmall),
          subtitle: Text('觀察前 $_appliedHistory 場・${_rateLabel(_appliedRate)}',
              style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
          children: [
            Row(children: [
              Expanded(
                child: field(
                  '觀察場次',
                  DropdownButton<int>(
                      key: const ValueKey('report-history-filter'),
                      isExpanded: true,
                      value: _historyLimit,
                      items: [
                        for (final count in [5, 8, 12, 20])
                          DropdownMenuItem(
                              value: count, child: Text('前 $count 場'))
                      ],
                      onChanged: (value) =>
                          setState(() => _historyLimit = value!)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: field(
                  '最低回覆率',
                  DropdownButton<int>(
                      key: const ValueKey('report-rate-filter'),
                      isExpanded: true,
                      value: _minimumRate,
                      items: [
                        for (final rate in [
                          0,
                          10,
                          20,
                          30,
                          40,
                          50,
                          60,
                          70,
                          80,
                          90,
                          100
                        ])
                          DropdownMenuItem(
                              value: rate,
                              child: Text(rate == 0 ? '至少回覆 1 場' : '最低 $rate%'))
                      ],
                      onChanged: (value) =>
                          setState(() => _minimumRate = value!)),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                  key: const ValueKey('report-apply-filters'),
                  onPressed: () => setState(() {
                        _appliedHistory = _historyLimit;
                        _appliedRate = _minimumRate;
                      }),
                  child: const Text('套用')),
            ),
          ],
        ),
      ),
    );
  }

  void _openPerson(BuildContext context, ReportParticipantUiModel person) {
    final reportController = widget.controller;
    final reportSnapshot = widget.report;
    final history =
        reportSnapshot.demoHistories[person.id] ?? const <ReportHistoryEntry>[];
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('球員回覆概況')),
              body: ListenableBuilder(
                  listenable: reportController,
                  builder: (context, _) {
                    if (!identical(reportController.report, reportSnapshot)) {
                      return const Center(child: Text('報表內容已更新或關閉，請返回重新開啟。'));
                    }
                    final tokens = context.appTokens;
                    final textTheme = Theme.of(context).textTheme;
                    final sectionStyle = textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700);
                    final muted =
                        textTheme.bodySmall?.copyWith(color: tokens.muted);
                    return ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          _PersonHeader(
                            name: person.displayName,
                            subtitle: person.memberNumber == null
                                ? widget.report.gameLabel
                                : '#${person.memberNumber}・${widget.report.gameLabel}',
                            reply: person is NotYetRepliedUiModel
                                ? null
                                : person.reply,
                            replied: person is! NotYetRepliedUiModel,
                          ),
                          const SizedBox(height: 20),
                          if (history.isNotEmpty) ...[
                            Text('參賽回覆概況', style: sectionStyle),
                            const SizedBox(height: 2),
                            Text('只計算系統裡有紀錄、未取消的賽事。', style: muted),
                            const SizedBox(height: 8),
                            AppSurfaceCard(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 6),
                              child: Column(children: [
                                for (final (index, count)
                                    in [5, 8, 12, 20].indexed) ...[
                                  if (index > 0)
                                    Divider(height: 1, color: tokens.border),
                                  _HistoryWindowRow(
                                    count: count,
                                    summary: _historySummary(
                                        history.take(count).toList()),
                                  ),
                                ],
                              ]),
                            ),
                            const SizedBox(height: 20),
                            Text('最近回覆', style: sectionStyle),
                            const SizedBox(height: 8),
                            AppSurfaceCard(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 4),
                              child: Column(children: [
                                for (final (index, row) in history
                                    .where((row) => row.reply != null)
                                    .indexed) ...[
                                  if (index > 0)
                                    Divider(height: 1, color: tokens.border),
                                  _RecentReplyRow(row: row),
                                ],
                              ]),
                            ),
                          ] else if (person is NotYetRepliedUiModel)
                            AppSurfaceCard(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('歷史回覆概況', style: sectionStyle),
                                      const SizedBox(height: 12),
                                      Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            AppStatusBadge(
                                                label:
                                                    '回覆率 ${person.responseRate}%'),
                                            AppStatusBadge(
                                                label:
                                                    '參加 ${person.participationRate}%',
                                                tone: AppStatusTone.success),
                                            AppStatusBadge(
                                                label:
                                                    '不參加／未定 ${person.nonparticipationRate}%'),
                                          ]),
                                      const SizedBox(height: 12),
                                      Text(
                                          '已回覆 ${person.observedReplies} / ${person.observedGames} 場',
                                          style: textTheme.bodyMedium),
                                      Text('只計算這份報表裡的場次。', style: muted),
                                    ]))
                          else
                            const AppStatusPanel(
                                icon: Icons.history,
                                title: '尚未載入個人歷史紀錄',
                                message: '這份報表提供本場回覆；目前沒有可供顯示的個人歷次賽事資料。'),
                          if (widget.offline)
                            Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: Row(children: [
                                  Icon(Icons.cloud_off,
                                      size: 16, color: tokens.muted),
                                  const SizedBox(width: 6),
                                  Text('離線資料・可能不是最新回覆', style: muted),
                                ])),
                        ]);
                  }),
            )));
  }

  ({int attending, int other, int replied, int total}) _historySummary(
      List<ReportHistoryEntry> rows) {
    final replied = rows.where((row) => row.reply != null).length;
    final attending = rows
        .where((row) =>
            row.reply == AttendanceReply.attending ||
            row.reply == AttendanceReply.arrivingLate ||
            row.reply == AttendanceReply.leavingEarly)
        .length;
    return (
      attending: attending,
      other: replied - attending,
      replied: replied,
      total: rows.length,
    );
  }
}

int _percentOf(int value, int total) =>
    total == 0 ? 0 : (value * 100 / total).round();

class _ReportHeader extends StatelessWidget {
  const _ReportHeader({required this.report, required this.insights});

  final SingleGameReportUiModel report;
  final AttendanceInsights insights;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final updated = report.generatedAt.toLocal();
    Widget stat(String label, String value, {Color? color}) => Expanded(
          child: Semantics(
            label: '$label $value',
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value,
                    style: appNumericStyle(
                        size: 30, color: color ?? Colors.white)),
                const SizedBox(height: 2),
                Text(label,
                    style: textTheme.labelSmall
                        ?.copyWith(color: tokens.heroMuted)),
              ],
            ),
          ),
        );
    return Container(
      key: const ValueKey('report-header'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: BoxDecoration(
        color: tokens.hero,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.fact_check_outlined, size: 16, color: appBrandGold),
          const SizedBox(width: 6),
          Text('本場出席',
              style: textTheme.labelMedium
                  ?.copyWith(color: appBrandGold, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 6),
        Text(report.gameLabel,
            style: textTheme.titleLarge
                ?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text('更新時間：${_reportDay(updated)} ${_reportClock(updated)}',
            style: textTheme.bodySmall?.copyWith(color: tokens.heroMuted)),
        const SizedBox(height: 14),
        Divider(height: 1, color: tokens.heroBorder),
        const SizedBox(height: 12),
        Row(children: [
          stat('可出席', '${insights.attending}'),
          stat('不出席・未定', '${insights.unavailable}'),
          stat('待追蹤', '${insights.unanswered}',
              color: insights.unanswered > 0 ? appBrandGold : null),
          stat('回覆率', '${insights.responsePercent}%'),
        ]),
      ]),
    );
  }
}

class _LineupEntryCard extends StatelessWidget {
  const _LineupEntryCard({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final enabled = onTap != null;
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: enabled ? appBrandNavy : tokens.border,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.sports_baseball,
                  color: enabled ? appBrandGold : tokens.muted),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('守位試排',
                      style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: enabled ? null : tokens.muted)),
                  const SizedBox(height: 2),
                  Text(enabled ? '用能到的名單排粗排與細排・草稿不會送出' : '還沒有能到的球員，暫時不能試排',
                      style:
                          textTheme.bodySmall?.copyWith(color: tokens.muted)),
                ],
              ),
            ),
            if (enabled) Icon(Icons.chevron_right, color: tokens.muted),
          ]),
        ),
      ),
    );
  }
}

class _InitialAvatar extends StatelessWidget {
  const _InitialAvatar({required this.name, this.size = 36, this.hero = false});

  final String name;
  final double size;
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: hero ? appBrandNavy : tokens.canvas,
          shape: BoxShape.circle,
        ),
        child: Text(initial,
            style: TextStyle(
                fontSize: size * .42,
                fontWeight: FontWeight.w700,
                color: hero
                    ? appBrandGold
                    : Theme.of(context).colorScheme.primary)),
      ),
    );
  }
}

class _TrackingRow extends StatelessWidget {
  const _TrackingRow({
    super.key,
    required this.participant,
    required this.onTap,
    this.onRemind,
  });

  final NotYetRepliedUiModel participant;
  final VoidCallback onTap;
  final VoidCallback? onRemind;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            _InitialAvatar(name: participant.displayName),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(participant.displayName,
                      style: textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                      '已回覆 ${participant.observedReplies}/${participant.observedGames} 場・參加 ${participant.participationRate}%',
                      style:
                          textTheme.bodySmall?.copyWith(color: tokens.muted)),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: participant.responseRate / 100,
                      minHeight: 4,
                      backgroundColor: tokens.border,
                      color: primary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            if (onRemind != null) ...[
              Tooltip(
                message: '提醒${participant.displayName}回覆',
                child: OutlinedButton.icon(
                  key: ValueKey('tracking-remind-${participant.id}'),
                  onPressed: onRemind,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon:
                      const Icon(Icons.notifications_active_outlined, size: 18),
                  label: const Text('提醒'),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${participant.responseRate}%',
                  style: appNumericStyle(size: 22, color: primary)),
              const SizedBox(height: 2),
              Text('回覆率',
                  style: textTheme.labelSmall?.copyWith(color: tokens.muted)),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _PersonHeader extends StatelessWidget {
  const _PersonHeader({
    required this.name,
    required this.subtitle,
    required this.reply,
    required this.replied,
  });

  final String name;
  final String subtitle;
  final AttendanceReply? reply;
  final bool replied;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final tone = !replied
        ? AppStatusTone.danger
        : switch (reply) {
            AttendanceReply.attending => AppStatusTone.success,
            AttendanceReply.notAttending => AppStatusTone.danger,
            AttendanceReply.arrivingLate ||
            AttendanceReply.leavingEarly =>
              AppStatusTone.warning,
            _ => AppStatusTone.neutral,
          };
    return AppSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _InitialAvatar(name: name, size: 52, hero: true),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 14),
        Divider(height: 1, color: tokens.border),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Text('本場回覆',
                style: textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ),
          AppStatusBadge(
              label: replied ? _participantReplyLabel(reply) : '尚未回覆',
              tone: tone),
        ]),
      ]),
    );
  }
}

class _HistoryWindowRow extends StatelessWidget {
  const _HistoryWindowRow({required this.count, required this.summary});

  final int count;
  final ({int attending, int other, int replied, int total}) summary;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final attending = _percentOf(summary.attending, summary.total);
    final other = _percentOf(summary.other, summary.total);
    final missing = summary.total - summary.replied;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        SizedBox(
          width: 64,
          child: Text('前 $count 場',
              style:
                  textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: SizedBox(
                    height: 6,
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (summary.attending > 0)
                            Expanded(
                                flex: summary.attending,
                                child: ColoredBox(color: tokens.success)),
                          if (summary.other > 0)
                            Expanded(
                                flex: summary.other,
                                child: ColoredBox(color: tokens.warning)),
                          if (missing > 0 || summary.total == 0)
                            Expanded(
                                flex: math.max(1, missing),
                                child: ColoredBox(color: tokens.border)),
                        ]),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text('參加 $attending%・不參加／未定 $other%',
                  style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Semantics(
          label: '${summary.replied} / ${summary.total} 場有回覆',
          excludeSemantics: true,
          child: SizedBox(
              width: 48,
              child: Text('${summary.replied}/${summary.total}',
                  textAlign: TextAlign.end,
                  style: appNumericStyle(size: 18, color: tokens.text))),
        ),
      ]),
    );
  }
}

class _RecentReplyRow extends StatelessWidget {
  const _RecentReplyRow({required this.row});

  final ReportHistoryEntry row;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final date = row.date.toLocal();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        SizedBox(
          width: 48,
          child: Text('${date.month}/${date.day}',
              style: appNumericStyle(
                  size: 18, color: Theme.of(context).colorScheme.primary)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.gameLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
              Text(row.location,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        AppStatusBadge(
          label: _participantReplyLabel(row.reply),
          tone: switch (row.reply) {
            AttendanceReply.attending => AppStatusTone.success,
            AttendanceReply.notAttending => AppStatusTone.danger,
            AttendanceReply.arrivingLate ||
            AttendanceReply.leavingEarly =>
              AppStatusTone.warning,
            _ => AppStatusTone.neutral,
          },
        ),
      ]),
    );
  }
}

class AttendanceRepliesCard extends StatelessWidget {
  const AttendanceRepliesCard({super.key, required this.people});

  final List<
      ({
        String id,
        String name,
        AttendanceReply? reply,
        VoidCallback? onTap,
      })> people;

  @override
  Widget build(BuildContext context) {
    final groups = <AttendanceReply?, List<Widget>>{};
    for (final person in people) {
      final label = Text(person.name);
      final key = ValueKey('report-replied-${person.id}');
      groups.putIfAbsent(person.reply, () => []).add(person.onTap == null
          ? Chip(key: key, label: label)
          : ActionChip(key: key, label: label, onPressed: person.onTap));
    }
    final tokens = context.appTokens;
    Color toneOf(AttendanceReply? reply) => _replyTone(tokens, reply);
    final order = [...AttendanceReply.values, null];
    final present = [
      for (final reply in order)
        if (groups.containsKey(reply)) reply
    ];
    return AppSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('已回覆', style: Theme.of(context).textTheme.titleMedium),
          ),
          if (people.isNotEmpty)
            Text('${people.length} 人',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: tokens.muted)),
        ]),
        if (people.isEmpty) const Text('目前還沒有人回覆。'),
        if (people.isNotEmpty) ...[
          const SizedBox(height: 10),
          ReplyRatioBar(
            key: const ValueKey('attendance-reply-ratio'),
            counts: {
              for (final reply in present) reply: groups[reply]!.length,
            },
          ),
        ],
        for (final reply in order)
          if (groups[reply] case final chips?) ...[
            const SizedBox(height: 12),
            Row(children: [
              Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(color: toneOf(reply), shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text('${_participantReplyLabel(reply)} · ${chips.length} 人',
                  style: Theme.of(context).textTheme.titleSmall),
            ]),
            const SizedBox(height: 4),
            Wrap(spacing: 8, runSpacing: 4, children: chips),
          ],
      ]),
    );
  }
}

class _LineupLabPage extends StatefulWidget {
  const _LineupLabPage({
    super.key,
    required this.draft,
    required this.offline,
    required this.copyPort,
    this.initialMode = LineupPlanningMode.coarse,
  });
  final LineupDraft draft;
  final bool offline;
  final LineupSummaryCopyPort copyPort;
  final LineupPlanningMode initialMode;

  @override
  State<_LineupLabPage> createState() => _DecisionLineupLabPageState();
}

class _DecisionLineupLabPageState extends State<_LineupLabPage> {
  late LineupDraft _draft;
  LineupDraft? _undoDraft;

  void _change(VoidCallback action, String message) {
    final before = LineupDraft.copy(_draft);
    setState(() {
      _undoDraft = before;
      action();
    });
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1500),
        content: Text(message),
      ));
  }

  void _undo() {
    final snapshot = _undoDraft;
    if (snapshot == null) return;
    setState(() {
      _draft.restoreFrom(snapshot);
      _undoDraft = null;
    });
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
  }

  late LineupPlanningMode _planningMode;
  LineupLabMode _mode = LineupLabMode.batting;
  final Map<LineupPlanningMode, String> _copiedSummaries = {};
  final Set<LineupPlanningMode> _copyFailures = {};
  @override
  void initState() {
    super.initState();
    _draft = widget.draft;
    _planningMode = widget.initialMode;
  }

  @override
  Widget build(BuildContext context) => PopScope<LineupDraft>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_draft);
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('守位試排'),
            actions: [
              IconButton(
                  key: const ValueKey('lineup-undo'),
                  tooltip: '復原上一步',
                  onPressed: _undoDraft == null ? null : _undo,
                  icon: const Icon(Icons.undo))
            ],
            leading:
                BackButton(onPressed: () => Navigator.of(context).pop(_draft)),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(64),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Row(children: [
                  Expanded(
                      child: SegmentedButton<LineupPlanningMode>(
                    key: const ValueKey('lineup-planning-mode'),
                    segments: const [
                      ButtonSegment(
                          value: LineupPlanningMode.coarse, label: Text('粗排')),
                      ButtonSegment(
                          value: LineupPlanningMode.fine, label: Text('細排')),
                    ],
                    selected: {_planningMode},
                    onSelectionChanged: (selection) =>
                        setState(() => _planningMode = selection.single),
                  )),
                  PopupMenuButton<LineupResetScope>(
                    key: const ValueKey('lineup-more-actions'),
                    tooltip: '試排操作',
                    onSelected: _reset,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          key: ValueKey('lineup-reset-coarse'),
                          value: LineupResetScope.coarse,
                          child: Text('重設粗排')),
                      PopupMenuItem(
                          key: ValueKey('lineup-reset-fine'),
                          value: LineupResetScope.fine,
                          child: Text('重設細排')),
                      PopupMenuItem(
                          key: ValueKey('lineup-clear-all'),
                          value: LineupResetScope.all,
                          child: Text('清除全部試排')),
                    ],
                  ),
                ]),
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _decisionSummary(),
              const SizedBox(height: 10),
              _draftNote(),
              const SizedBox(height: 20),
              if (_planningMode == LineupPlanningMode.coarse) ..._coarsePanel(),
              if (_planningMode == LineupPlanningMode.fine) ...[
                _finePanel(),
              ],
              if (_planningMode == LineupPlanningMode.fine)
                const SizedBox(height: 16),
              _summaryPreview(),
            ],
          ),
        ),
      );

  Widget _sectionTitle(String title, String subtitle) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style:
                textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(subtitle,
            style:
                textTheme.bodySmall?.copyWith(color: context.appTokens.muted)),
      ]),
    );
  }

  Widget _draftNote() {
    final tokens = context.appTokens;
    final style =
        Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.muted);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.edit_note, size: 18, color: tokens.muted),
      const SizedBox(width: 6),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('本次規劃草稿・關閉後不保留，不會正式提交或分享。', style: style),
          if (widget.offline) Text('離線唯讀來源可能過期；這份草稿仍只留在本次開啟期間。', style: style),
        ]),
      ),
    ]);
  }

  Widget _countTile(String label, int value, {bool warn = false}) {
    final tokens = context.appTokens;
    return Semantics(
      label: '$label $value 人',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: warn && value > 0 ? tokens.warningSoft : tokens.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tokens.border),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$value',
              style: appNumericStyle(
                  size: 22,
                  color: warn && value > 0
                      ? tokens.warning
                      : Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 2),
          Text(label,
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: tokens.muted)),
        ]),
      ),
    );
  }

  List<Widget> _coarsePanel() {
    final tokens = context.appTokens;
    final unassigned = _draft.coarsePool
        .where((player) =>
            !_draft.coarseRoles.containsKey(player.id) &&
            !_draft.coarseCoaches.contains(player.id))
        .length;
    return [
      _sectionTitle('粗略分組', '每人安排一個守位分組；教練也可以上場打球。'),
      Row(children: [
        for (final role in CoarseLineupRole.values) ...[
          Expanded(
            child: _countTile(
                _coarseRoleLabel(role),
                _draft.coarseRoles.values
                    .where((value) => value == role)
                    .length),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(child: _countTile('未分組', unassigned, warn: true)),
      ]),
      _coachPanel(coarse: true),
      Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (index, player) in _draft.coarsePool.indexed) ...[
            if (index > 0) Divider(height: 1, color: tokens.border),
            Padding(
              key: ValueKey('lineup-coarse-${player.id}'),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  _InitialAvatar(name: player.displayName, size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${player.displayName}${player.replyAnnotation.isEmpty ? '' : attendanceReplyEmoji(player.reply)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 3,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        FilterChip(
                          key: ValueKey('lineup-coarse-coach-${player.id}'),
                          label: const Text('教練'),
                          visualDensity: VisualDensity.compact,
                          labelPadding:
                              const EdgeInsets.symmetric(horizontal: 2),
                          showCheckmark: false,
                          selected: _draft.coarseCoaches.contains(player.id),
                          onSelected: (selected) => _change(() {
                            if (selected) {
                              _draft.coarseCoaches.add(player.id);
                            } else {
                              _draft.coarseCoaches.remove(player.id);
                            }
                          }, '已更新粗排教練。'),
                        ),
                        for (final role in CoarseLineupRole.values)
                          Tooltip(
                            message: _coarseRoleLabel(role),
                            child: ChoiceChip(
                              key: ValueKey(
                                  'lineup-coarse-${player.id}-${role.name}'),
                              label:
                                  Text(_coarseRoleLabel(role).substring(0, 1)),
                              visualDensity: VisualDensity.compact,
                              labelPadding:
                                  const EdgeInsets.symmetric(horizontal: 2),
                              showCheckmark: false,
                              selected: _draft.coarseRoles[player.id] == role,
                              onSelected: (_) => _change(
                                  () => _draft.assignCoarseRole(player, role),
                                  '已更新粗排分組。'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ]),
      ),
    ];
  }

  Widget _coachPanel({required bool coarse}) {
    final coaches = coarse ? _draft.coarseCoaches : _draft.fineCoaches;
    if (coarse) {
      final tokens = context.appTokens;
      return Padding(
        key: const ValueKey('lineup-coarse-coaches'),
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Icon(Icons.sports, size: 16, color: tokens.muted),
          const SizedBox(width: 6),
          Text('已選 ${coaches.length} 位教練・可在下方隊員卡切換',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: tokens.muted)),
        ]),
      );
    }
    return Card(
      key: ValueKey(coarse ? 'lineup-coarse-coaches' : 'lineup-fine-coaches'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            const Text('教練'),
            for (final player in _draft.pool)
              FilterChip(
                key: ValueKey(
                    'lineup-${coarse ? 'coarse' : 'fine'}-coach-${player.id}'),
                label: Text(_annotatedName(player)),
                selected: coaches.contains(player.id),
                onSelected: (selected) => setState(() {
                  if (selected) {
                    coaches.add(player.id);
                  } else {
                    coaches.remove(player.id);
                  }
                }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _finePanel() => LayoutBuilder(builder: (context, constraints) {
        final batting =
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _sectionTitle('打序與候補', '點棒次更換球員，拖曳右側把手調整順序。'),
          SegmentedButton<LineupLabMode>(
            key: const ValueKey('lineup-mode-switch'),
            segments: [
              ButtonSegment(
                  value: LineupLabMode.batting,
                  label: Text('棒次 ${_draft.battingOrder.length}/9')),
              ButtonSegment(
                  value: LineupLabMode.reserves,
                  label: Text('候補／未安排 ${_draft.fineUnassignedCount}')),
            ],
            selected: {_mode},
            onSelectionChanged: (selection) =>
                setState(() => _mode = selection.single),
          ),
          const SizedBox(height: 12),
          if (_mode == LineupLabMode.batting) ...[
            ReorderableListView(
                buildDefaultDragHandles: false,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                onReorderItem: (oldIndex, newIndex) {
                  _change(
                      () => _draft.moveBattingSlot(oldIndex + 1, newIndex + 1),
                      '已移動棒次，其他棒次依序調整。');
                },
                children: _starterSlots()),
          ],
          if (_mode == LineupLabMode.reserves) ..._benchPlayers(),
        ]);
        final field =
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _fieldPanel(),
        ]);
        if (constraints.maxWidth >= 900) {
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 6, child: field),
            const SizedBox(width: 20),
            Expanded(flex: 4, child: batting),
          ]);
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [field, const SizedBox(height: 16), batting]);
      });

  Widget _fieldPanel() => AppSurfaceCard(
        key: const ValueKey('lineup-field'),
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: _sectionTitle('守備配置', '點守位安排、更換或清除。有 DH 時，投手不列入九棒。'),
          ),
          LayoutBuilder(builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = width < 450 ? 350.0 : 440.0;
            final cardWidth = (width * .30).clamp(70.0, 90.0);
            const cardHeight = 84.0;
            return SizedBox(
                height: height,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(children: [
                    const Positioned.fill(
                        child: CustomPaint(painter: _BaseballFieldPainter())),
                    for (final position in LineupFieldPosition.values)
                      Positioned(
                        left: width * _fieldPoint(position).dx - cardWidth / 2,
                        top: height * _fieldPoint(position).dy - cardHeight / 2,
                        width: cardWidth,
                        height: cardHeight,
                        child: _fieldJersey(position),
                      ),
                  ]),
                ));
          }),
          if (_draft.nonBattingPitcher != null)
            ListTile(
              key: const ValueKey('lineup-non-batting-pitcher'),
              leading: const Icon(Icons.sports_baseball_outlined),
              title: const Text('非打擊投手'),
              subtitle: Text(_annotatedName(_draft.nonBattingPitcher!)),
            ),
        ]),
      );

  Widget _fieldJersey(LineupFieldPosition position) {
    final player = _draft.fieldAssignments[position];
    final label = _fieldLabel(position);
    const labelShadow = [Shadow(color: Color(0x99000000), blurRadius: 3)];
    return Tooltip(
      message: label,
      child: TextButton(
        key: ValueKey('lineup-position-${position.label}'),
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 2),
        ),
        onPressed: () => _choosePosition(position),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CustomPaint(
            painter: _FieldJerseyPainter(
              player == null ? const Color(0xb3ffffff) : appBrandGold,
              fill: player == null ? const Color(0x33ffffff) : appBrandNavy,
            ),
            child: SizedBox(
              width: 86,
              height: 66,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(21, 14, 21, 4),
                child: player == null
                    ? Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(label,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  shadows: labelShadow)),
                        ),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                player.displayName,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                          if (player.memberNumber case final number?)
                            Flexible(
                              flex: 2,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('$number',
                                    style: appNumericStyle(
                                        size: 24, color: appBrandGold)),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          if (player != null)
            Text(label,
                style: const TextStyle(
                    fontSize: 11,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    shadows: labelShadow)),
        ]),
      ),
    );
  }

  Future<void> _choosePosition(LineupFieldPosition position) async {
    final selected = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _LineupPlayerPicker(
        key: ValueKey('lineup-position-dialog-${position.label}'),
        title: '安排${_fieldLabel(position)}',
        players: _draft.fineEligiblePlayers,
        clearKey: const ValueKey('lineup-position-clear'),
        clearLabel: '清除此守位',
        rowKey: (player) =>
            ValueKey('lineup-position-${position.label}-player-${player.id}'),
        annotation: (player) => switch (_positionFor(player)) {
          final assigned? => _fieldLabel(assigned),
          null => null,
        },
        emptyLabel: '目前沒有可安排先發的球員。晚到與未定的球員會保留在預備名單。',
      ),
    );
    if (!mounted || selected == null) return;
    _change(
        () => _draft.assignFieldPosition(position,
            selected == false ? null : selected as ReportParticipantUiModel),
        position == LineupFieldPosition.designatedHitter
            ? selected == false
                ? '已清除 DH；投手可重新安排棒次，摘要已同步。'
                : '已更新 DH；有 DH 時投手不列入打序，摘要已同步。'
            : '已更新守位；移位或清除造成的棒次變動已同步到摘要。');
  }

  Future<void> _chooseBattingSlot(int slot) async {
    final selected = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _LineupPlayerPicker(
        key: ValueKey('lineup-batting-dialog-$slot'),
        title: '安排第 $slot 棒',
        players: _draft.battingCandidates,
        clearKey: ValueKey('lineup-batting-clear-$slot'),
        clearLabel: '清除此棒次',
        rowKey: (player) =>
            ValueKey('lineup-batting-$slot-player-${player.id}'),
        annotation: (player) => _battingSlotFor(player) == null
            ? null
            : '第 ${_battingSlotFor(player)} 棒',
        hint: (player) =>
            _draft.wouldBatAsDesignatedHitter(player) ? '排為 DH' : null,
        note: _draft.canBatAsDesignatedHitter
            ? '還沒有守位的球員排進棒次後會成為 DH，投手移出打序。'
            : null,
        emptyLabel: '目前沒有已安排守位且符合細排資格的球員。',
      ),
    );
    if (!mounted || selected == null) return;
    final becomesDh = selected is ReportParticipantUiModel &&
        _draft.wouldBatAsDesignatedHitter(selected);
    final pitcher = _draft.fieldAssignments[LineupFieldPosition.pitcher];
    final pitcherSlot = pitcher == null ? null : _battingSlotFor(pitcher);
    _change(
        () => _draft.assignBattingSlot(slot,
            selected == false ? null : selected as ReportParticipantUiModel),
        becomesDh
            ? pitcherSlot != null && pitcherSlot != slot
                ? '已排入第 $slot 棒並安排為 DH；投手移出第 $pitcherSlot 棒。'
                : '已排入第 $slot 棒並安排為 DH；投手不列入打序。'
            : '已更新第 $slot 棒；球員原棒次與摘要已同步。');
  }

  LineupFieldPosition? _positionFor(ReportParticipantUiModel player) {
    for (final entry in _draft.fieldAssignments.entries) {
      if (entry.value.id == player.id) return entry.key;
    }
    return null;
  }

  int? _battingSlotFor(ReportParticipantUiModel player) {
    for (final entry in _draft.battingOrder.entries) {
      if (entry.value.id == player.id) return entry.key;
    }
    return null;
  }

  Widget _summaryPreview() {
    final copyMode = _planningMode;
    final summary = copyMode == LineupPlanningMode.coarse
        ? _coarseSummary()
        : _fineSummary();
    final tokens = context.appTokens;
    return AppSurfaceCard(
      key: const ValueKey('lineup-summary-preview'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('摘要預覽', '複製後可貼到群組，草稿本身不會送出。'),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: tokens.canvas,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(summary,
                key: const ValueKey('lineup-summary-text'),
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(height: 1.6)),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('lineup-copy-summary'),
              onPressed: () async {
                try {
                  await widget.copyPort.copy(summary);
                  if (mounted) {
                    setState(() {
                      _copiedSummaries[copyMode] = summary;
                      _copyFailures.remove(copyMode);
                    });
                  }
                } catch (_) {
                  if (mounted) {
                    setState(() {
                      _copiedSummaries.remove(copyMode);
                      _copyFailures.add(copyMode);
                    });
                  }
                }
              },
              icon: Icon(_copiedSummaries[copyMode] == summary
                  ? Icons.check
                  : Icons.copy_outlined),
              label: Text(_copyFailures.contains(copyMode)
                  ? '無法複製'
                  : _copiedSummaries[copyMode] == summary
                      ? '已複製'
                      : copyMode == LineupPlanningMode.coarse
                          ? '複製粗排摘要'
                          : '複製細排摘要'),
            ),
          ),
        ],
      ),
    );
  }

  String _coarseSummary() {
    String name(ReportParticipantUiModel player) =>
        '${player.displayName}${player.replyAnnotation.isEmpty ? '' : '（${player.replyAnnotation}）'}';
    final coaches = _draft.coarsePool
        .where((player) => _draft.coarseCoaches.contains(player.id))
        .map(name)
        .join('、');
    final lines = <String>['教練：${coaches.isEmpty ? '—' : coaches}'];
    for (final role in CoarseLineupRole.values) {
      final people = _summaryOrdered(_draft.coarsePool
              .where((player) => _draft.coarseRoles[player.id] == role))
          .map(name)
          .join('、');
      lines.add('${_coarseRoleLabel(role)}：${people.isEmpty ? '—' : people}');
    }
    final unassigned = _summaryOrdered(_draft.coarsePool.where((player) =>
        !_draft.coarseRoles.containsKey(player.id) &&
        !_draft.coarseCoaches.contains(player.id))).map(name).join('、');
    if (unassigned.isNotEmpty) lines.add('尚未分組：$unassigned');
    return lines.join('\n');
  }

  String _fineSummary() {
    final positionById = {
      for (final entry in _draft.fieldAssignments.entries)
        entry.value.id: entry.key.label
    };
    final lines = <String>['先發打序：'];
    for (var slot = 1; slot <= 9; slot++) {
      final player = _draft.battingOrder[slot];
      lines.add(
          '$slot棒：${player == null ? '—' : _positionedName(player, positionById[player.id]!)}');
    }
    final waiting = _draft.fieldAssignments.entries
        .where((entry) =>
            entry.value.id != _draft.nonBattingPitcher?.id &&
            !_draft.battingOrder.values.contains(entry.value))
        .map((entry) => _positionedName(entry.value, entry.key.label))
        .join('、');
    if (waiting.isNotEmpty) lines.add('尚未排入打序：$waiting');
    if (_draft.nonBattingPitcher != null) {
      lines.add('投手：${_annotatedName(_draft.nonBattingPitcher!)}');
    }
    final reserves = _summaryOrdered(_draft.reserves)
        .map((player) => player.reply == AttendanceReply.undecided
            ? '${player.displayName}${player.memberNumber == null ? '' : ' #${player.memberNumber}'}（未定）'
            : _annotatedName(player))
        .join('、');
    if (reserves.isNotEmpty) lines.add('預備球員：$reserves');
    return lines.join('\n');
  }

  List<ReportParticipantUiModel> _summaryOrdered(
      Iterable<ReportParticipantUiModel> players) {
    final indexed = players.indexed.toList()
      ..sort((left, right) {
        final rank = _summaryReplyRank(left.$2.reply)
            .compareTo(_summaryReplyRank(right.$2.reply));
        return rank == 0 ? left.$1.compareTo(right.$1) : rank;
      });
    return indexed.map((entry) => entry.$2).toList(growable: false);
  }

  String _positionedName(ReportParticipantUiModel player, String position) =>
      '${player.displayName}${player.memberNumber == null ? '' : ' #${player.memberNumber}'}'
      '（$position${player.replyAnnotation.isEmpty ? '' : '・${player.replyAnnotation}'}）';

  int _summaryReplyRank(AttendanceReply? reply) => switch (reply) {
        AttendanceReply.attending => 0,
        AttendanceReply.undecided => 1,
        AttendanceReply.arrivingLate => 2,
        AttendanceReply.leavingEarly => 3,
        _ => 4,
      };

  String _annotatedName(ReportParticipantUiModel player) =>
      '${player.displayName}${player.memberNumber == null ? '' : ' #${player.memberNumber}'}'
      '${player.replyAnnotation.isEmpty ? '' : '（${player.replyAnnotation}）'}';

  String _coarseRoleLabel(CoarseLineupRole role) => switch (role) {
        CoarseLineupRole.pitcher => '投手',
        CoarseLineupRole.catcher => '捕手',
        CoarseLineupRole.infield => '內野',
        CoarseLineupRole.outfield => '外野',
      };

  Widget _decisionSummary() {
    final ready = _draft.isReady;
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final counts =
        '先發 ${_draft.battingOrder.length}/9・缺 ${_draft.missingStarterCount} 人・'
        '候補／未安排 ${_draft.fineUnassignedCount} 人・尚未回覆 ${_draft.unansweredCount} 人';
    Widget stat(String label, String value, {bool alert = false}) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value,
                  style: appNumericStyle(
                      size: 28, color: alert ? appBrandGold : Colors.white)),
              const SizedBox(height: 2),
              Text(label,
                  style:
                      textTheme.labelSmall?.copyWith(color: tokens.heroMuted)),
            ],
          ),
        );
    return Container(
      key: ValueKey(ready ? 'lineup-ready' : 'lineup-warning'),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: BoxDecoration(
        color: tokens.hero,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(ready ? Icons.check_circle : Icons.pending_outlined,
                size: 18, color: ready ? tokens.successSoft : appBrandGold),
            const SizedBox(width: 6),
            Text(ready ? '名單已齊備' : '名單仍需確認',
                style: textTheme.titleSmall?.copyWith(
                    color: Colors.white, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 12),
          Semantics(
            key: const ValueKey('lineup-decision-counts'),
            label: counts,
            excludeSemantics: true,
            child: Row(children: [
              stat('先發', '${_draft.battingOrder.length}/9'),
              stat('缺', '${_draft.missingStarterCount}',
                  alert: _draft.missingStarterCount > 0),
              stat('候補／未安排', '${_draft.fineUnassignedCount}'),
              stat('尚未回覆', '${_draft.unansweredCount}',
                  alert: _draft.unansweredCount > 0),
            ]),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: tokens.heroBorder),
          const SizedBox(height: 10),
          Text(
            ready
                ? '九位先發已排定，且目前沒有尚未回覆者。'
                : _draft.missingStarterCount > 0
                    ? '先發尚缺 ${_draft.missingStarterCount} 人；此草稿不是正式提交。'
                    : '先發已滿，但仍有人尚未回覆；請保留判斷空間。',
            style: textTheme.bodySmall?.copyWith(color: tokens.heroMuted),
          ),
        ],
      ),
    );
  }

  List<Widget> _starterSlots() => [
        for (var index = 0; index < 9; index++)
          Semantics(
            key: ValueKey('lineup-slot-${index + 1}'),
            label:
                '第 ${index + 1} 棒${_draft.battingOrder[index + 1] == null ? '尚未安排' : ''}',
            child: Card(
              margin: const EdgeInsets.only(bottom: 6),
              key: _draft.battingOrder[index + 1] == null
                  ? ValueKey('lineup-empty-slot-${index + 1}')
                  : ValueKey(
                      'lineup-batting-${index + 1}-${_draft.battingOrder[index + 1]!.id}'),
              child: ListTile(
                key: ValueKey('lineup-batting-select-${index + 1}'),
                onTap: () => _chooseBattingSlot(index + 1),
                dense: true,
                visualDensity: VisualDensity.compact,
                minVerticalPadding: 4,
                horizontalTitleGap: 8,
                minLeadingWidth: 0,
                leading: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _draft.battingOrder[index + 1] == null
                        ? context.appTokens.canvas
                        : appBrandNavy,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('${index + 1}',
                      style: appNumericStyle(
                          size: 18,
                          color: _draft.battingOrder[index + 1] == null
                              ? context.appTokens.muted
                              : appBrandGold)),
                ),
                title: switch (_draft.battingOrder[index + 1]) {
                  final player? => Row(children: [
                      if (player.memberNumber case final number?) ...[
                        Text(
                          '#$number',
                          semanticsLabel: '背號 $number',
                          style: appNumericStyle(
                              size: 17,
                              color: Theme.of(context).colorScheme.primary),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          '${switch (_positionFor(player)) {
                            final position? => _fieldLabel(position),
                            null => '—'
                          }}・${player.displayName}'
                          '${player.replyAnnotation.isEmpty ? '' : '（${player.replyAnnotation}）'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ]),
                  null => Text('未安排',
                      style: TextStyle(color: context.appTokens.muted)),
                },
                trailing: ReorderableDragStartListener(
                    key: ValueKey('lineup-drag-${index + 1}'),
                    index: index,
                    child: Semantics(
                        label: '拖曳第 ${index + 1} 棒',
                        child: const Padding(
                            padding: EdgeInsets.all(12),
                            child: Icon(Icons.drag_handle)))),
              ),
            ),
          ),
      ];

  List<ReportParticipantUiModel> get _unbattedPositioned => _draft
      .battingCandidates
      .where((player) =>
          _positionFor(player) != null &&
          !_draft.battingOrder.values.contains(player))
      .toList(growable: false);

  List<Widget> _benchPlayers() => [
        if (_draft.reserves.isEmpty && _unbattedPositioned.isEmpty)
          const Card(
            key: ValueKey('lineup-bench-empty'),
            child: ListTile(title: Text('目前沒有候補或未安排球員')),
          ),
        for (final player in _unbattedPositioned)
          ListTile(
            key: ValueKey('lineup-unbatted-${player.id}'),
            dense: true,
            visualDensity: VisualDensity.compact,
            leading: Icon(Icons.pending_outlined,
                size: 20, color: context.appTokens.warning),
            title: Text(
                '${_fieldLabel(_positionFor(player)!)}・${_annotatedName(player)}（未排棒次）'),
          ),
        for (final player in _draft.reserves)
          ListTile(
            key: ValueKey('lineup-reserve-${player.id}'),
            dense: true,
            visualDensity: VisualDensity.compact,
            leading: _InitialAvatar(name: player.displayName, size: 28),
            title: Text(_annotatedName(player)),
          ),
      ];

  void _reset(LineupResetScope scope) {
    _change(() {
      switch (scope) {
        case LineupResetScope.coarse:
          _draft.resetCoarse();
          break;
        case LineupResetScope.fine:
          _draft.resetFine();
          _mode = LineupLabMode.batting;
          break;
        case LineupResetScope.all:
          _draft.clearAll();
          _mode = LineupLabMode.batting;
          break;
      }
    }, '已重設試排；可復原上一步。');
  }
}

class _FieldJerseyPainter extends CustomPainter {
  const _FieldJerseyPainter(this.color, {required this.fill});
  final Color color;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final outline = Path()
      ..moveTo(w * .36, 1)
      ..quadraticBezierTo(w * .5, h * .30, w * .64, 1)
      ..lineTo(w - 1, h * .26)
      ..lineTo(w * .89, h * .55)
      ..lineTo(w * .77, h * .46)
      ..lineTo(w * .77, h - 1)
      ..lineTo(w * .23, h - 1)
      ..lineTo(w * .23, h * .46)
      ..lineTo(w * .11, h * .55)
      ..lineTo(1, h * .26)
      ..close();
    canvas.drawPath(outline, Paint()..color = fill);
    canvas.drawPath(
        outline,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = .75);
  }

  @override
  bool shouldRepaint(_FieldJerseyPainter oldDelegate) =>
      color != oldDelegate.color || fill != oldDelegate.fill;
}

class _LineupPlayerPicker extends StatelessWidget {
  const _LineupPlayerPicker(
      {super.key,
      required this.title,
      required this.players,
      required this.clearKey,
      required this.clearLabel,
      required this.rowKey,
      required this.annotation,
      required this.emptyLabel,
      this.hint,
      this.note});
  final String title, clearLabel, emptyLabel;
  final String? note;
  final List<ReportParticipantUiModel> players;
  final Key clearKey;
  final Key Function(ReportParticipantUiModel) rowKey;
  final String? Function(ReportParticipantUiModel) annotation;
  final String? Function(ReportParticipantUiModel)? hint;
  @override
  Widget build(BuildContext context) {
    return SafeArea(
        child: ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .5),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Expanded(
                  child: Text(title,
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700))),
              IconButton(
                  tooltip: '關閉',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close)),
            ])),
        Flexible(
            child: ListView(shrinkWrap: true, children: [
          ListTile(
              key: clearKey,
              dense: true,
              leading: const Icon(Icons.clear),
              title: Text(clearLabel),
              onTap: () => Navigator.pop(context, false)),
          if (note != null && players.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(note!,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: context.appTokens.muted)),
            ),
          if (players.isEmpty)
            Padding(padding: const EdgeInsets.all(20), child: Text(emptyLabel)),
          for (final (title, assigned) in [('未排', false), ('已排', true)])
            if (players
                .any((player) => (annotation(player) != null) == assigned))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: context.appTokens.muted,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final player in players)
                          if ((annotation(player) != null) == assigned)
                            ActionChip(
                              key: rowKey(player),
                              label: Text(assigned
                                  ? '${player.displayName}・${annotation(player)}'
                                  : switch (hint?.call(player)) {
                                      final text? =>
                                        '${player.displayName}（$text）',
                                      null => player.displayName,
                                    }),
                              onPressed: () => Navigator.pop(context, player),
                            ),
                      ],
                    ),
                  ],
                ),
              ),
        ])),
      ]),
    ));
  }
}

String _participantReplyLabel(AttendanceReply? reply) {
  final label = switch (reply) {
    AttendanceReply.attending => '能到',
    AttendanceReply.arrivingLate => '晚到',
    AttendanceReply.leavingEarly => '早走',
    AttendanceReply.notAttending => '不到',
    AttendanceReply.undecided => '未定',
    null => '狀態待確認',
  };
  return '$label${attendanceReplyEmoji(reply)}';
}

Offset _fieldPoint(LineupFieldPosition position) => switch (position) {
      LineupFieldPosition.pitcher => const Offset(.5, .58),
      LineupFieldPosition.catcher => const Offset(.5, .88),
      LineupFieldPosition.firstBase => const Offset(.85, .60),
      LineupFieldPosition.secondBase => const Offset(.68, .34),
      LineupFieldPosition.thirdBase => const Offset(.15, .60),
      LineupFieldPosition.shortstop => const Offset(.32, .34),
      LineupFieldPosition.leftField => const Offset(.15, .13),
      LineupFieldPosition.centerField => const Offset(.5, .11),
      LineupFieldPosition.rightField => const Offset(.85, .13),
      LineupFieldPosition.designatedHitter => const Offset(.85, .88),
    };

String _rateLabel(int rate) => rate == 0 ? '至少回覆 1 場' : '最低回覆率 $rate%';

String _fieldLabel(LineupFieldPosition position) => switch (position) {
      LineupFieldPosition.pitcher => '投手',
      LineupFieldPosition.catcher => '捕手',
      LineupFieldPosition.firstBase => '一壘',
      LineupFieldPosition.secondBase => '二壘',
      LineupFieldPosition.thirdBase => '三壘',
      LineupFieldPosition.shortstop => '游擊',
      LineupFieldPosition.leftField => '左外',
      LineupFieldPosition.centerField => '中外',
      LineupFieldPosition.rightField => '右外',
      LineupFieldPosition.designatedHitter => 'DH',
    };

class _BaseballFieldPainter extends CustomPainter {
  const _BaseballFieldPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xff082e2b), Color(0xff164f3d)],
          ).createShader(Offset.zero & size));
    final grass = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height * .44)
      ..lineTo(size.width * .5, size.height * .94)
      ..lineTo(0, size.height * .44)
      ..close();
    canvas.drawPath(grass, Paint()..color = const Color(0xff215e46));
    final stripe = Paint()..color = const Color(0x0affffff);
    canvas.save();
    canvas.clipPath(grass);
    for (double x = 0; x < size.width; x += 48) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 24, size.height), stripe);
    }
    canvas.restore();
    Offset point(double x, double y) => Offset(size.width * x, size.height * y);
    // Use one pixel radius for both axes: the infield stays square even
    // when the phone field is taller than it is wide.
    final center = point(.5, .54);
    final radius = math.min(size.width * .24, size.height * .23);
    final home = center + Offset(0, radius);
    final first = center + Offset(radius, 0);
    final second = center - Offset(0, radius);
    final third = center - Offset(radius, 0);
    // A circular dirt edge extends past second base and meets both foul
    // lines beyond first/third, like a conventional infield grass line.
    final dirtRadius = radius * 1.5;
    final arcX =
        (radius + math.sqrt(2 * dirtRadius * dirtRadius - radius * radius)) / 2;
    final arcY = radius - arcX;
    final startAngle = math.atan2(arcY, -arcX);
    final endAngle = math.atan2(arcY, arcX);
    final outfieldDirt = Path()
      ..moveTo(home.dx, home.dy)
      ..lineTo(center.dx - arcX, center.dy + arcY)
      ..arcTo(Rect.fromCircle(center: center, radius: dirtRadius), startAngle,
          endAngle - startAngle, false)
      ..close();
    final dirt = Paint()..color = const Color(0xffb67b55);
    final basePaths = Paint()
      ..color = dirt.color
      ..strokeWidth = radius * .32
      ..strokeCap = StrokeCap.round;
    canvas.save();
    canvas.clipPath(
        Path()..addOval(Rect.fromCircle(center: center, radius: dirtRadius)));
    canvas.drawLine(home, home + Offset(radius * 2, -radius * 2), basePaths);
    canvas.drawLine(home, home + Offset(-radius * 2, -radius * 2), basePaths);
    canvas.restore();
    canvas.drawCircle(home, radius * .30, dirt);
    canvas.drawPath(outfieldDirt, dirt);
    canvas.drawCircle(center, 15, Paint()..color = const Color(0xffd2a27c));
    canvas.drawRect(Rect.fromCenter(center: center, width: 12, height: 3),
        Paint()..color = Colors.white);
    // First and third sit wholly on the fair side of their foul lines.
    for (final base in [
      first + Offset(-5 / math.sqrt2, -5 / math.sqrt2),
      second,
      third + Offset(5 / math.sqrt2, -5 / math.sqrt2),
    ]) {
      canvas.save();
      canvas.translate(base.dx, base.dy);
      canvas.rotate(math.pi / 4);
      canvas.drawRect(
          const Rect.fromLTWH(-5, -5, 10, 10), Paint()..color = Colors.white);
      canvas.restore();
    }
    final plate = Path()
      ..moveTo(home.dx - 7, home.dy - 12)
      ..lineTo(home.dx + 7, home.dy - 12)
      ..lineTo(home.dx + 7, home.dy - 7)
      ..lineTo(home.dx, home.dy)
      ..lineTo(home.dx - 7, home.dy - 7)
      ..close();
    canvas.drawPath(plate, Paint()..color = Colors.white);
    final foul = Paint()
      ..color = const Color(0x88ffffff)
      ..strokeWidth = 1.5;
    canvas.drawLine(
        home, home + const Offset(-1, -1) * (size.width * .5), foul);
    canvas.drawLine(home, home + const Offset(1, -1) * (size.width * .5), foul);
  }

  @override
  bool shouldRepaint(covariant _BaseballFieldPainter oldDelegate) => false;
}

/// One officer reminder: notify [personId] about [gameId].
class ReminderRequest {
  const ReminderRequest({
    required this.gameId,
    required this.gameLabel,
    required this.personId,
    required this.displayName,
  });
  final String gameId, gameLabel, personId, displayName;
}

typedef ReminderLauncher = void Function(
    BuildContext context, ReminderRequest request);

/// Holds the current reminder launcher; late writes after teardown are ignored.
class ReminderLauncherSlot extends ValueNotifier<ReminderLauncher?> {
  ReminderLauncherSlot() : super(null);
  bool _disposed = false;

  void offer(ReminderLauncher? launcher) {
    if (!_disposed) value = launcher;
  }

  void withdraw(ReminderLauncher launcher) {
    if (!_disposed && value == launcher) value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Sits above the app's Navigator so report pages on any route can offer a
/// "提醒" action. The signed-in home registers a launcher only while the
/// officer is online and allowed to publish notifications.
class ReportReminderHost extends StatefulWidget {
  const ReportReminderHost({super.key, required this.child});
  final Widget child;

  static ReminderLauncherSlot? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_ReportReminderScope>()
      ?.launcher;

  @override
  State<ReportReminderHost> createState() => _ReportReminderHostState();
}

class _ReportReminderHostState extends State<ReportReminderHost> {
  final _launcher = ReminderLauncherSlot();

  @override
  void dispose() {
    _launcher.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ReportReminderScope(launcher: _launcher, child: widget.child);
}

class _ReportReminderScope extends InheritedWidget {
  const _ReportReminderScope({required this.launcher, required super.child});
  final ReminderLauncherSlot launcher;
  @override
  bool updateShouldNotify(_ReportReminderScope oldWidget) =>
      launcher != oldWidget.launcher;
}
