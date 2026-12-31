import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_theme.dart';
import 'account_deletion.dart';
import 'attendance_pause.dart';
import 'basic_app.dart';
import 'foundation.dart';
import 'integration.dart';
import 'membership_admin.dart';
import 'local_preferences.dart';
import 'officer_prereview.dart';
import 'notification_center.dart';
import 'pending_review.dart';
import 'push_permission.dart';

enum ProductionDemoPersona { basic, officer }

enum ProductionDemoConnectivity { online, offline }

enum ProductionDemoDataState {
  populated,
  doubleheader,
  resolved,
  actionError,
  empty,
  error
}

enum ProductionDemoEventMutationFixture { success, failure, uncertain }

class ProductionDemoProbe {
  int unexpectedTransportCalls = 0;
  int gameReads = 0;
  int attendanceReads = 0;
  int reportReads = 0;
  int replyMutations = 0;
  int eventReads = 0;
  int eventReplyMutations = 0;
  int activityReplyMutations = 0;
  int deletionReads = 0;
  int deletionRequests = 0;
  bool deletionOutcomeUncertain = false;
  bool? lastApplyToActivities;
  EventAttendanceReply? lastEventReply;
  EventAttendanceReply? lastActivityReply;
  final Set<String> appliedOrdinaryActivityIds = {};
  ProductionDemoEventMutationFixture eventMutationFixture =
      ProductionDemoEventMutationFixture.success;
}

class ProductionDemoApp extends DemoApp {
  const ProductionDemoApp(
      {super.key, required super.flavor, this.probe, this.clock});
  final DateTime Function()? clock;

  final ProductionDemoProbe? probe;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '虛構產品展示・${flavor.displayLabel}',
        builder: (context, child) =>
            ReportReminderHost(child: child ?? const SizedBox.shrink()),
        scrollBehavior: const MaterialScrollBehavior().copyWith(dragDevices: {
          ...const MaterialScrollBehavior().dragDevices,
          PointerDeviceKind.mouse,
        }),
        locale: const Locale('zh', 'TW'),
        supportedLocales: const [Locale('zh', 'TW')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        home: ProductionDemoShell(probe: probe, clock: clock),
      );
}

class ProductionDemoShell extends StatefulWidget {
  const ProductionDemoShell({super.key, this.probe, this.clock});
  final DateTime Function()? clock;

  final ProductionDemoProbe? probe;

  @override
  State<ProductionDemoShell> createState() => _ProductionDemoShellState();
}

class _ProductionDemoShellState extends State<ProductionDemoShell> {
  final _membership = _DemoMembershipState();
  final _attendancePause = _DemoAttendancePause();
  bool _controlsExpanded = false;
  static final _lastSyncedAt = DateTime.utc(2026, 10, 27, 0, 30);
  static final _games = <Game>[
    Game(
      'game_901',
      DateTime.utc(2026, 11, 7, 6, 30),
      120,
      '虛構大學棒球場',
      '虛構校友隊',
      '範例友隊',
    ),
    Game(
      'game_902',
      DateTime.utc(2026, 11, 14, 7),
      90,
      '虛構河濱球場',
      '虛構校友隊',
      '示意來賓隊',
    ),
    Game(
      'game_903',
      DateTime.utc(2026, 12, 5, 5, 30),
      120,
      null,
      '示意猛虎隊',
      '虛構校友隊',
    ),
    Game(
      'game_904',
      DateTime.utc(2026, 12, 5, 8),
      90,
      '虛構市立球場',
      '範例海豚隊',
      '虛構校友隊',
    ),
    Game(
      'game_905',
      DateTime.utc(2026, 12, 7, 6),
      120,
      '虛構週界球場',
      '示意星期一隊',
      '虛構校友隊',
    ),
  ];
  static const _basicPerson = Person('fictional-basic', '虛構一般使用者', [
    'games:read',
    'events:read',
    'attendance:reply:self',
    'notifications:read',
  ]);
  static const _officerPerson = Person(
      'fictional-officer',
      '虛構幹部',
      [
        'games:read',
        'events:read',
        'attendance:reply:self',
        'attendance:report:read',
        'notifications:read',
        'notifications:publish',
      ],
      accessLevel: AccessLevel.officer);

  late final ProductionDemoProbe _probe;
  late final _ProductionDemoApi _api;
  late final _ProductionDemoReportCache _reportCache;
  late final NotificationCache _notificationCache;
  late final _ProductionDemoNotificationClient _notificationClient;
  late final LocalPreferences _preferences;
  final _notificationControllers = <String, NotificationCenterController>{};
  final _deletionReceipts = <String, AccountDeletionReceipt>{};
  ProductionDemoPersona _persona = ProductionDemoPersona.basic;
  ProductionDemoConnectivity _connectivity = ProductionDemoConnectivity.online;
  ProductionDemoDataState _dataState = ProductionDemoDataState.populated;
  int _scenarioRevision = 0;
  // Granted by default so the other scenarios keep their usual home.
  PushPermissionStatus _pushPermission = PushPermissionStatus.granted;

  Future<void> _enableDemoPush(BuildContext context) async {
    if (_pushPermission == PushPermissionStatus.denied) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('示範模式不會開啟系統設定。')));
      return;
    }
    // Stands in for the system prompt the person accepts.
    setState(() => _pushPermission = PushPermissionStatus.granted);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已開啟通知')));
  }

  @override
  void initState() {
    super.initState();
    _probe = widget.probe ?? ProductionDemoProbe();
    _api = _ProductionDemoApi(_probe, _games);
    _reportCache = _ProductionDemoReportCache(_fictionalReportUiModel);
    _notificationCache = NotificationCache(MemoryStore(), 'fictional-demo');
    _notificationClient = _ProductionDemoNotificationClient();
    _preferences = LocalPreferences(MemoryStore(), 'fictional-demo');
    _seedNotifications();
  }

  Future<void> _seedNotifications() async {
    final notifications = _notificationClient.values;
    await _notificationCache.save(
      _basicPerson,
      notifications,
      _lastSyncedAt,
      unreadCount: notifications.where((item) => !item.isRead).length,
    );
    await _notificationCache.save(
      _officerPerson,
      notifications,
      _lastSyncedAt,
      unreadCount: notifications.where((item) => !item.isRead).length,
    );
  }

  NotificationCenterController _notificationController(Person person) =>
      _notificationControllers.putIfAbsent(
        person.id,
        () => NotificationCenterController(
          client: _notificationClient,
          cache: _notificationCache,
          principal: person,
          clock: () => _lastSyncedAt,
        )..load(online: _connectivity == ProductionDemoConnectivity.online),
      );

  AccountDeletionPort _deletionClient(Person person) =>
      _DemoAccountDeletionClient(
        personId: person.id,
        receipts: _deletionReceipts,
        probe: _probe,
        isOnline: () => _connectivity == ProductionDemoConnectivity.online,
        isCurrent: () =>
            person.id ==
            (_persona == ProductionDemoPersona.basic
                ? _basicPerson.id
                : _officerPerson.id),
      );

  @override
  Widget build(BuildContext context) {
    final person =
        _persona == ProductionDemoPersona.basic ? _basicPerson : _officerPerson;
    final online = _connectivity == ProductionDemoConnectivity.online;
    _api.actionScenario = _dataState;
    final doubleheader = _dataState == ProductionDemoDataState.doubleheader;
    _api.clock = doubleheader
        ? () => DateTime.utc(2026, 12, 1)
        : widget.clock ?? DateTime.now;
    final games = _dataState == ProductionDemoDataState.empty
        ? <Game>[]
        : _games
            .where((game) => doubleheader
                ? _doubleheaderGameIds.contains(game.id)
                : game.startAt.isAfter(_api.clock()))
            .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('NTUBTOB'),
        actions: [
          TextButton.icon(
            key: const ValueKey('demo-controls-toggle'),
            onPressed: () =>
                setState(() => _controlsExpanded = !_controlsExpanded),
            icon: Icon(_controlsExpanded ? Icons.expand_less : Icons.tune),
            label: const Text('展示設定'),
          ),
        ],
      ),
      body: Column(
        children: [
          Semantics(
            key: const ValueKey('production-demo-fictional-banner'),
            label: '虛構展示資料，不使用帳號、不連線',
            child: Container(
              width: double.infinity,
              color: context.appTokens.warningSoft,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                '虛構展示資料・不使用帳號・不連線',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appTokens.warning,
                    ),
              ),
            ),
          ),
          if (_controlsExpanded) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  const Text('角色：'),
                  ChoiceChip(
                    key: const ValueKey('demo-persona-basic'),
                    label: const Text('一般使用者'),
                    selected: _persona == ProductionDemoPersona.basic,
                    onSelected: (_) =>
                        setState(() => _persona = ProductionDemoPersona.basic),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    key: const ValueKey('demo-persona-officer'),
                    label: const Text('幹部'),
                    selected: _persona == ProductionDemoPersona.officer,
                    onSelected: (_) => setState(
                        () => _persona = ProductionDemoPersona.officer),
                  ),
                  const SizedBox(width: 12),
                  const Text('連線：'),
                  ChoiceChip(
                    key: const ValueKey('demo-connectivity-online'),
                    label: const Text('線上'),
                    selected:
                        _connectivity == ProductionDemoConnectivity.online,
                    onSelected: (_) => setState(
                      () => _connectivity = ProductionDemoConnectivity.online,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    key: const ValueKey('demo-connectivity-offline'),
                    label: const Text('離線'),
                    selected:
                        _connectivity == ProductionDemoConnectivity.offline,
                    onSelected: (_) => setState(
                      () => _connectivity = ProductionDemoConnectivity.offline,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text('資料：'),
                  ChoiceChip(
                    key: const ValueKey('demo-data-populated'),
                    label: const Text('有資料'),
                    selected: _dataState == ProductionDemoDataState.populated,
                    onSelected: (_) => setState(
                      () => _dataState = ProductionDemoDataState.populated,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    key: const ValueKey('demo-data-empty'),
                    label: const Text('空資料'),
                    selected: _dataState == ProductionDemoDataState.empty,
                    onSelected: (_) => setState(
                      () => _dataState = ProductionDemoDataState.empty,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    key: const ValueKey('demo-data-resolved'),
                    label: const Text('待辦已處理'),
                    selected: _dataState == ProductionDemoDataState.resolved,
                    onSelected: (_) => setState(
                      () => _dataState = ProductionDemoDataState.resolved,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    key: const ValueKey('demo-data-action-error'),
                    label: const Text('待辦錯誤'),
                    selected: _dataState == ProductionDemoDataState.actionError,
                    onSelected: (_) => setState(
                      () => _dataState = ProductionDemoDataState.actionError,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ChoiceChip(
                    key: const ValueKey('demo-data-error'),
                    label: const Text('錯誤'),
                    selected: _dataState == ProductionDemoDataState.error,
                    onSelected: (_) => setState(
                      () => _dataState = ProductionDemoDataState.error,
                    ),
                  ),
                ],
              ),
            ),
            Wrap(children: [
              TextButton(
                key: const ValueKey('demo-data-doubleheader'),
                onPressed: () => setState(() {
                  _api._gameReplies.removeWhere(
                      (id, _) => _doubleheaderGameIds.contains(id));
                  _dataState = ProductionDemoDataState.doubleheader;
                  _scenarioRevision++;
                  _controlsExpanded = false;
                }),
                child: const Text('雙重賽待回覆'),
              ),
              TextButton(
                key: const ValueKey('demo-account-deletion'),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) =>
                      AccountDeletionPage(client: _deletionClient(person)),
                )),
                child: const Text('帳號刪除申請情境'),
              ),
              TextButton(
                key: const ValueKey('demo-pending-review'),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => PendingReviewPage(
                      client: PendingReviewClient(_DemoReviewTransport(),
                          'fictional-review', SecureIds(Random(149)))),
                )),
                child: const Text('待審核情境'),
              ),
              TextButton(
                key: const ValueKey('demo-settings'),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => LocalPreferencesPage(
                    preferences: _preferences,
                    permissions: const NotificationPermissionActions(
                        UnsupportedNotificationPermissionPort()),
                    onThemeChanged: (_) {},
                  ),
                )),
                child: const Text('設定情境'),
              ),
              TextButton(
                key: const ValueKey('demo-sign-in'),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (routeContext) {
                    void notice() =>
                        ScaffoldMessenger.of(routeContext).showSnackBar(
                            const SnackBar(content: Text('示範模式不會真的登入。')));
                    return Scaffold(
                      backgroundColor: appBrandNavy,
                      appBar: AppBar(
                        backgroundColor: appBrandNavy,
                        foregroundColor: Colors.white,
                        surfaceTintColor: Colors.transparent,
                      ),
                      body: SignInScreen(
                        status: const AuthStatePanel(
                            state: AuthViewState.loggedOut, compact: true),
                        actions: LoginActionButton(
                          state: AuthViewState.loggedOut,
                          onLogin: notice,
                          onGoogleLogin: notice,
                          onAppleLogin: notice,
                        ),
                      ),
                    );
                  },
                )),
                child: const Text('登入畫面情境'),
              ),
              TextButton(
                key: const ValueKey('demo-push-off'),
                onPressed: () async {
                  setState(() {
                    _pushPermission = PushPermissionStatus.notDetermined;
                    _controlsExpanded = false;
                  });
                  if (await showPushPermissionPrompt(
                          context, PushPermissionStatus.notDetermined) &&
                      context.mounted) {
                    await _enableDemoPush(context);
                  }
                },
                child: const Text('通知未開啟情境'),
              ),
              TextButton(
                key: const ValueKey('demo-onboarding'),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (routeContext) => OnboardingPage(
                      onComplete: () async => Navigator.of(routeContext).pop()),
                )),
                child: const Text('新手引導情境'),
              ),
            ]),
            const Divider(height: 1),
          ],
          Expanded(
            child: _dataState == ProductionDemoDataState.error
                ? const AuthStatePanel(
                    key: ValueKey('production-demo-error'),
                    state: AuthViewState.recoverableError,
                  )
                : BasicGamesView(
                    key: ValueKey(
                      'production-demo-games-${_persona.name}-'
                      '${_connectivity.name}-${_dataState.name}-$_scenarioRevision',
                    ),
                    api: _api,
                    person: person,
                    games: games,
                    online: online,
                    lastSyncedAt: _lastSyncedAt,
                    memberActionClock: _api.clock,
                    principalProvenance: online
                        ? PrincipalProvenance.freshServer
                        : PrincipalProvenance.offlineCache,
                    reportCache: _reportCache,
                    notificationController: _notificationController(person),
                    publishingClient: const _DemoPublishingClient(),
                    pushPermission: _pushPermission,
                    onEnablePush: () => _enableDemoPush(context),
                    pushPermissionClient: const _DemoPushPermissionClient(),
                    recipientDirectory: const _DemoRecipientDirectory(),
                    membershipAdmin: _DemoMembershipAdmin(
                        _membership, person.accessLevel != AccessLevel.basic),
                    attendancePause: _attendancePause,
                    onRefresh: () async => true,
                    deletionClient: _deletionClient(person),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DemoAccountDeletionClient implements AccountDeletionPort {
  @override
  Listenable? get changes => null;

  _DemoAccountDeletionClient({
    required this.personId,
    required this.receipts,
    required this.probe,
    required this.isOnline,
    required this.isCurrent,
  });

  final String personId;
  final Map<String, AccountDeletionReceipt> receipts;
  final ProductionDemoProbe probe;
  final bool Function() isOnline;
  final bool Function() isCurrent;

  @override
  bool get online => isOnline();

  @override
  void requireCurrent() {
    if (!isCurrent()) throw const SessionSupersededException();
  }

  void _check() {
    requireCurrent();
    if (!online) throw const OfflineReadOnlyException();
  }

  @override
  Future<AccountDeletionReceipt?> read() async {
    _check();
    probe.deletionReads++;
    return receipts[personId];
  }

  @override
  Future<AccountDeletionReceipt> request({required bool confirmed}) async {
    _check();
    if (!confirmed) throw ArgumentError('explicit confirmation required');
    probe.deletionRequests++;
    final receipt = receipts.putIfAbsent(
        personId,
        () => AccountDeletionReceipt(
              personId == 'fictional-basic'
                  ? '00000000-0000-4000-8000-000000000001'
                  : '00000000-0000-4000-8000-000000000002',
              DateTime.utc(2035, 1, 1),
            ));
    if (probe.deletionOutcomeUncertain) {
      throw const AccountDeletionOutcomeUncertain();
    }
    return receipt;
  }
}

class _DemoReviewTransport implements ApiTransport {
  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> headers = const {},
      Map<String, dynamic>? body}) async {
    return const ApiResponse(200, {
      'status': 'pending',
      'messages': [
        {
          'id': 'message_1',
          'sender': 'admin',
          'body': '請補充球隊屆別。',
          'created_at': '2026-08-22T01:00:00Z',
          'redacted': false
        }
      ]
    });
  }
}

class _RejectingProductionDemoTransport implements ApiTransport {
  _RejectingProductionDemoTransport(this.probe);

  final ProductionDemoProbe probe;

  @override
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Map<String, dynamic>? body,
  }) async {
    probe.unexpectedTransportCalls++;
    throw StateError('production demo transport must remain unused');
  }
}

/// Publishes nothing: previews one fictional recipient and confirms locally.
/// Fictional membership data shared across demo rebuilds so changes stick.
class _DemoMembershipState {
  final people = <MembershipPerson>[
    const MembershipPerson(
      personId: 'person_9101',
      name: '謝明哲',
      displayName: '明哲',
      status: 'active',
      accessLevel: 'officer',
      member: true,
      attendancePaused: false,
      qualifications: [
        MembershipQualification(qualification: 'team_player', state: 'active'),
      ],
    ),
    const MembershipPerson(
      personId: 'person_9102',
      name: '劉品安',
      displayName: '品安',
      status: 'active',
      accessLevel: 'basic',
      member: true,
      attendancePaused: false,
      qualifications: [
        MembershipQualification(qualification: 'team_player', state: 'active'),
        MembershipQualification(qualification: 'staff', state: 'active'),
      ],
    ),
    MembershipPerson(
      personId: 'person_9201',
      name: '林客座',
      displayName: '阿林',
      status: 'active',
      accessLevel: 'basic',
      member: false,
      attendancePaused: false,
      qualifications: [
        MembershipQualification(
          qualification: 'guest_player',
          state: 'active',
          validFrom: DateTime.utc(2026, 8, 31, 16),
          validUntil: DateTime.utc(2027, 2, 28, 16),
          version: 1,
        ),
      ],
    ),
    const MembershipPerson(
      personId: 'person_9202',
      name: '陳朋友',
      displayName: '小陳',
      status: 'active',
      accessLevel: 'basic',
      member: false,
      attendancePaused: false,
      qualifications: [],
    ),
    const MembershipPerson(
      personId: 'person_9103',
      name: '王示範',
      displayName: '示範',
      status: 'inactive',
      accessLevel: 'basic',
      member: true,
      attendancePaused: false,
      qualifications: [
        MembershipQualification(qualification: 'team_player', state: 'revoked'),
      ],
    ),
  ];
  final conversations = <String, List<PendingReviewMessage>>{};
  final pending = <PendingIdentity>[
    const PendingIdentity(
        identityId: 'identity_9301',
        provider: 'line',
        nickname: '虛構新申請者',
        stale: false),
  ];
}

class _DemoAttendancePause implements AttendancePauseClient {
  bool _paused = false;

  @override
  Future<bool> load() async => _paused;

  @override
  Future<bool> choose(bool paused) async => _paused = paused;
}

class _DemoMembershipAdmin implements MembershipAdminClient {
  const _DemoMembershipAdmin(this.state, this.admin);
  final _DemoMembershipState state;
  final bool admin;

  @override
  Future<bool> isAdmin() async => admin;

  @override
  Future<MembershipDirectory> load() async => MembershipDirectory(
        people: List.of(state.people),
        pendingIdentities: List.of(state.pending),
        memberTargets: const [
          MemberTarget(9101, '謝明哲'),
          MemberTarget(9102, '劉品安'),
          MemberTarget(9103, '王示範'),
        ],
        identityWritesEnabled: true,
      );

  void _replace(
      String personId,
      List<MembershipQualification> Function(List<MembershipQualification>)
          change,
      {bool? paused}) {
    final index =
        state.people.indexWhere((person) => person.personId == personId);
    final person = state.people[index];
    state.people[index] = MembershipPerson(
      personId: person.personId,
      name: person.name,
      displayName: person.displayName,
      status: person.status,
      accessLevel: person.accessLevel,
      member: person.member,
      attendancePaused: paused ?? person.attendancePaused ?? false,
      qualifications: change(List.of(person.qualifications)),
    );
  }

  @override
  Future<void> changeAttendancePause(String personId, bool paused) async =>
      _replace(personId, (items) => items, paused: paused);

  static DateTime _taipeiMidnight(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day).subtract(
        const Duration(hours: 8),
      );

  @override
  Future<void> changeQualification(String personId,
      {required String action,
      required String qualification,
      required String reason,
      DateTime? validFrom,
      DateTime? validUntil}) async {
    _replace(personId, (items) {
      items.removeWhere((item) => item.qualification == qualification);
      return [
        ...items,
        MembershipQualification(
            qualification: qualification,
            state: action == 'grant' ? 'active' : 'revoked'),
      ];
    });
  }

  @override
  Future<void> changeGuest(String personId,
      {required String action,
      required int expectedVersion,
      required String reason,
      DateTime? validFrom,
      DateTime? validUntil}) async {
    _replace(personId, (items) {
      final old = items
          .where((item) => item.qualification == 'guest_player')
          .firstOrNull;
      items.removeWhere((item) => item.qualification == 'guest_player');
      final from =
          validFrom == null ? old?.validFrom : _taipeiMidnight(validFrom);
      final until = validUntil == null
          ? old?.validUntil
          : _taipeiMidnight(validUntil).add(const Duration(days: 1));
      return [
        ...items,
        MembershipQualification(
          qualification: 'guest_player',
          state: action == 'revoke'
              ? 'revoked'
              : (from != null && from.isAfter(DateTime.now().toUtc())
                  ? 'scheduled'
                  : 'active'),
          validFrom: from,
          validUntil: until,
          version: expectedVersion + 1,
        ),
      ];
    });
  }

  @override
  Future<void> approveIdentity(String identityId,
      {required String kind,
      required String reason,
      int? memberId,
      String? displayName,
      List<String> qualifications = const []}) async {
    state.pending.removeWhere((item) => item.identityId == identityId);
  }

  @override
  Future<List<PendingReviewMessage>> reviewMessages(String identityId) async =>
      List.of(state.conversations[identityId] ??
          [
            PendingReviewMessage('message_1', 'applicant',
                '幹部好，我是新加入的隊友，麻煩幫我確認 🙏', DateTime.utc(2026, 12, 20, 3), false),
          ]);

  @override
  Future<List<PendingReviewMessage>> replyToApplicant(
      String identityId, String body) async {
    final messages = await reviewMessages(identityId);
    messages.add(PendingReviewMessage('message_${messages.length + 1}', 'admin',
        body, DateTime.now().toUtc(), false));
    state.conversations[identityId] = messages;
    return List.of(messages);
  }
}

class _DemoRecipientDirectory implements NotificationRecipientDirectory {
  const _DemoRecipientDirectory();

  @override
  Future<List<NotificationRecipient>> load() async => const [
        NotificationRecipient(
            personId: 'person_9105',
            displayName: '鄭宇翔',
            observedReplies: 12,
            observedGames: 12,
            responseRate: 100),
        NotificationRecipient(
            personId: 'person_9102',
            displayName: '劉品安',
            observedReplies: 10,
            observedGames: 12,
            responseRate: 83),
        NotificationRecipient(
            personId: 'person_9101',
            displayName: '謝明哲',
            observedReplies: 6,
            observedGames: 12,
            responseRate: 50),
        NotificationRecipient(
            personId: 'person_9103',
            displayName: '王示範',
            observedReplies: 0,
            observedGames: 12,
            responseRate: 0),
      ];
}

class _DemoPushPermissionClient implements PushPermissionOverviewClient {
  const _DemoPushPermissionClient();

  @override
  Future<PushPermissionOverview> load() async => const PushPermissionOverview([
        PushPermissionPlayer(
            personId: 'person_9101',
            displayName: '謝明哲',
            status: PushReachability.denied),
        PushPermissionPlayer(
            personId: 'person_9102',
            displayName: '劉品安',
            status: PushReachability.notDetermined),
        PushPermissionPlayer(
            personId: 'person_9103',
            displayName: '王示範',
            status: PushReachability.unreported),
        PushPermissionPlayer(
            personId: 'person_9104',
            displayName: '林虛構',
            status: PushReachability.unsupported),
        PushPermissionPlayer(
            personId: 'person_9105',
            displayName: '鄭宇翔',
            status: PushReachability.granted),
      ]);
}

class _DemoPublishingClient implements NotificationPublishingClient {
  const _DemoPublishingClient();

  @override
  Future<Map<String, dynamic>> preview(Map<String, dynamic> draft) async => {
        'draft': draft,
        'recipient_count': 1,
        'revision': List.filled(64, 'd').join(),
        'confirmation_text': 'PUBLISH 1',
      };

  @override
  Future<Map<String, dynamic>> confirm(
    Map<String, dynamic> draft,
    Map<String, dynamic> preview,
    String key,
  ) async =>
      {'notification_id': 'notification_demo', 'status': 'published'};
}

class _ProductionDemoNotificationClient
    implements NotificationClient, PagedNotificationClient {
  List<MobileNotification> values = [
    MobileNotification.fromJson({
      'id': 'notification_905',
      'type': 'officer_personal',
      'title': '提醒回覆：示意猛虎隊 vs 虛構校友隊',
      'body': '12/5 的比賽還沒收到你的出席回覆，在這裡就能直接回覆。',
      'created_at': '2026-10-27T01:00:00Z',
      'visible_until': '2027-01-25T01:00:00Z',
      // Read, so the unread badge and first page stay as before.
      'read_at': '2026-10-27T01:05:00Z',
      'destination': {'type': 'game', 'game_id': 'game_903'},
      'publisher_name': '虛構幹部',
    }),
    MobileNotification.fromJson({
      'id': 'notification_901',
      'type': 'game_reminder',
      'title': '虛構賽事提醒',
      'body': '這是展示用的未讀通知。',
      'created_at': '2026-10-27T00:30:00Z',
      'visible_until': '2027-01-25T00:30:00Z',
      'read_at': null,
      'destination': {
        'type': 'notification',
        'notification_id': 'notification_901',
      },
    }),
    for (final (id, title, body) in [
      ('notification_903', '虛構十一月活動邀請', '11/21 有球隊交流活動，請到活動頁回覆。'),
      ('notification_904', '虛構十二月賽程公告', '12/5 安排兩場交流賽，可到賽程頁查看。'),
    ])
      MobileNotification.fromJson({
        'id': id,
        'type': 'officer_team_broadcast',
        'title': title,
        'body': body,
        'created_at': '2026-10-27T00:00:00Z',
        'visible_until': '2027-01-25T00:00:00Z',
        'read_at': null,
        'destination': {'type': 'notification', 'notification_id': id},
        'publisher_name': '虛構幹部',
      }),
    MobileNotification.fromJson({
      'id': 'notification_902',
      'type': 'game_change',
      'title': '虛構場地異動',
      'body': '這是展示用的已讀通知。',
      'created_at': '2026-10-26T00:30:00Z',
      'visible_until': '2027-01-24T00:30:00Z',
      'read_at': '2026-10-26T01:00:00Z',
      'destination': {'type': 'game', 'game_id': 'game_901'},
    }),
  ];

  @override
  Future<MobileNotification> notification(String id) async =>
      values.firstWhere((item) => item.id == id);

  @override
  Future<List<MobileNotification>> notifications(
          {bool unreadOnly = false}) async =>
      unreadOnly ? values.where((item) => !item.isRead).toList() : values;

  @override
  Future<NotificationPage> page(
      {String? cursor, bool unreadOnly = false}) async {
    final filtered =
        unreadOnly ? values.where((item) => !item.isRead).toList() : values;
    final index = cursor == null ? 0 : int.parse(cursor);
    if (index >= filtered.length) return const NotificationPage([], null);
    // Fictional pages hold four items so the demo still exercises paging.
    const pageSize = 4;
    final end =
        index + pageSize < filtered.length ? index + pageSize : filtered.length;
    return NotificationPage(
        filtered.sublist(index, end), end < filtered.length ? '$end' : null);
  }

  @override
  Future<int> unreadCount() async =>
      values.where((item) => !item.isRead).length;

  @override
  Future<NotificationReadResult> markRead(String id) async {
    const readAt = '2026-10-27T00:30:00Z';
    values = [
      for (final item in values)
        if (item.id == id)
          item.markRead(DateTime.parse(readAt).toUtc())
        else
          item,
    ];
    return NotificationReadResult(id, DateTime.parse(readAt).toUtc(), true);
  }

  @override
  Future<NotificationReadAllResult> markAllRead() async {
    final readAt = DateTime.utc(2026, 10, 27, 0, 30);
    final changed = values.where((item) => !item.isRead).length;
    values = [for (final item in values) item.markRead(readAt)];
    return NotificationReadAllResult(changed, 0);
  }
}

class _ProductionDemoApi extends BasicApi implements OfficerDemoHistorySource {
  DateTime Function() clock = DateTime.now;
  @override
  List<ReportHistoryEntry> demoHistoryFor(String personId) =>
      List.generate(20, (index) {
        final offset =
            personId.codeUnits.fold<int>(0, (total, value) => total + value) %
                3;
        final reply = (index + offset) % 6 == 5
            ? null
            : switch ((index + offset) % 5) {
                0 => AttendanceReply.attending,
                1 => AttendanceReply.arrivingLate,
                2 => AttendanceReply.leavingEarly,
                3 => AttendanceReply.notAttending,
                _ => AttendanceReply.undecided,
              };
        return ReportHistoryEntry(
            DateTime.utc(2026, 10, 24, 6).subtract(Duration(days: index * 7)),
            '虛構校友隊 vs ${index.isEven ? '示意猛虎隊' : '範例海豚隊'}',
            index.isEven ? '虛構河濱球場' : '虛構市立球場',
            reply);
      });
  factory _ProductionDemoApi(ProductionDemoProbe probe, List<Game> games) {
    final store = MemoryStore();
    final ids = SecureIds(Random(144));
    final transport = _RejectingProductionDemoTransport(probe);
    return _ProductionDemoApi._(probe, games, store, ids, transport);
  }

  _ProductionDemoApi._(
    this.probe,
    this._games,
    MemoryStore store,
    SecureIds ids,
    ApiTransport transport,
  ) : super(
          SessionController(transport, store, 'fictional-demo', ids),
          store,
          'fictional-demo',
          ids,
        );

  final ProductionDemoProbe probe;
  final List<Game> _games;
  ProductionDemoDataState actionScenario = ProductionDemoDataState.populated;
  final _gameReplies = <String, AttendanceReply>{};
  EventAttendanceReply? _eventReply;
  final Map<String, EventAttendanceReply?> _extraEventReplies = {};
  final Map<String, EventAttendanceReply?> _activityReplies = {
    'activity_901': null,
    'activity_902': EventAttendanceReply.maybe,
  };

  Game _findGame(String id) => _games.firstWhere(
        (game) => game.id == id,
        orElse: () => throw const ContractException('unknown fictional game'),
      );

  @override
  Future<Game> game(String id) async {
    probe.gameReads++;
    return _findGame(id);
  }

  EventAttendance _eventAttendance(EventAttendanceReply? reply) =>
      EventAttendance(reply, {
        'attending': reply == EventAttendanceReply.attending ? 1 : 0,
        'not_attending': reply == EventAttendanceReply.notAttending ? 1 : 0,
        'maybe': reply == EventAttendanceReply.maybe ? 1 : 0,
        'unanswered': reply == null ? 1 : 0,
      });

  TeamEvent _fictionalEvent() => TeamEvent(
        id: 'event_901',
        title: '虛構秋季交流活動',
        type: 'trip',
        status: 'published',
        participationCategory: EventParticipationCategory.guestPlayer,
        startAt: DateTime.utc(2026, 11, 7, 5, 30),
        endAt: DateTime.utc(2026, 11, 7, 10),
        attendance: _eventAttendance(_eventReply),
        activities: [
          EventActivity(
            id: 'activity_901',
            title: '虛構集合',
            type: 'gathering',
            position: 1,
            startAt: DateTime.utc(2026, 11, 7, 5, 30),
            endAt: DateTime.utc(2026, 11, 7, 6),
            attendance: _eventAttendance(_activityReplies['activity_901']),
          ),
          EventActivity(
            id: 'activity_902',
            title: '虛構賽後餐敘',
            type: 'meal',
            position: 2,
            startAt: DateTime.utc(2026, 11, 7, 9),
            endAt: DateTime.utc(2026, 11, 7, 10),
            attendance: _eventAttendance(_activityReplies['activity_902']),
          ),
          EventActivity(
            id: 'activity_903',
            title: '虛構交流賽',
            type: 'game',
            position: 3,
            startAt: DateTime.utc(2026, 11, 7, 6, 30),
            endAt: DateTime.utc(2026, 11, 7, 8, 30),
            linkedGameId: 'game_901',
          ),
        ],
      );

  @override
  Future<EventPage> eventPage({String? cursor}) async {
    probe.eventReads++;
    if (cursor != null) return const EventPage([], null);
    return EventPage(
        [_fictionalEvent(), ..._extraEvents()]
            .where((event) => !(event.endAt ?? event.startAt).isBefore(clock()))
            .toList(),
        null);
  }

  List<TeamEvent> _extraEvents() => [
        for (final (id, title, month, day) in [
          ('event_902', '虛構十一月球隊聚餐', 11, 21),
          ('event_903', '虛構十二月冬季訓練', 12, 12),
        ])
          TeamEvent(
              id: id,
              title: title,
              type: 'trip',
              status: 'published',
              participationCategory: EventParticipationCategory.teamPlayer,
              startAt: DateTime.utc(2026, month, day, 5),
              endAt: DateTime.utc(
                  2026, month, id == 'event_903' ? day + 3 : day, 9),
              attendance: _eventAttendance(_extraEventReplies[id]),
              activities: const []),
      ];

  @override
  Future<TeamEvent> event(String id) async {
    probe.eventReads++;
    if (id == 'event_902' || id == 'event_903') {
      return _extraEvents().singleWhere((event) => event.id == id);
    }
    if (id != 'event_901') {
      throw const ContractException('unknown fictional event');
    }
    return _fictionalEvent();
  }

  void _eventMutationFixture() {
    switch (probe.eventMutationFixture) {
      case ProductionDemoEventMutationFixture.success:
        return;
      case ProductionDemoEventMutationFixture.failure:
        throw const NetworkException();
      case ProductionDemoEventMutationFixture.uncertain:
        throw const EventMutationUncertainException();
    }
  }

  @override
  Future<EventAttendanceMutation> replyToEvent(
    String eventId,
    EventAttendanceReply reply, {
    required bool applyToActivities,
    required bool online,
  }) async {
    if (!online) throw const OfflineReadOnlyException();
    if (eventId == 'event_902' || eventId == 'event_903') {
      _eventMutationFixture();
      probe.eventReplyMutations++;
      _extraEventReplies[eventId] = reply;
      return EventAttendanceMutation(
          _extraEvents().singleWhere((event) => event.id == eventId),
          null,
          true,
          false);
    }
    if (eventId != 'event_901') {
      throw const ContractException('unknown fictional event');
    }
    probe.eventReplyMutations++;
    _eventMutationFixture();
    probe.lastEventReply = reply;
    probe.lastApplyToActivities = applyToActivities;
    _eventReply = reply;
    if (applyToActivities) {
      for (final activityId in _activityReplies.keys) {
        _activityReplies[activityId] = reply;
        probe.appliedOrdinaryActivityIds.add(activityId);
      }
    }
    return EventAttendanceMutation(
      _fictionalEvent(),
      null,
      true,
      false,
    );
  }

  @override
  Future<EventAttendanceMutation> replyToActivity(
    String eventId,
    String activityId,
    EventAttendanceReply reply, {
    required bool online,
  }) async {
    if (!online) throw const OfflineReadOnlyException();
    if (eventId != 'event_901' || !_activityReplies.containsKey(activityId)) {
      throw const ContractException(
        'unknown or linked fictional Event activity',
      );
    }
    probe.activityReplyMutations++;
    _eventMutationFixture();
    probe.lastActivityReply = reply;
    _activityReplies[activityId] = reply;
    return EventAttendanceMutation(
      _fictionalEvent(),
      activityId,
      true,
      false,
    );
  }

  @override
  Future<AttendanceSnapshot> attendance(String id) async {
    probe.attendanceReads++;
    _findGame(id);
    if (actionScenario == ProductionDemoDataState.actionError) {
      throw const NetworkException();
    }
    final actionReply = _gameReplies[id] ??
        (actionScenario == ProductionDemoDataState.resolved
            ? AttendanceReply.attending
            : actionScenario == ProductionDemoDataState.doubleheader &&
                    _doubleheaderGameIds.contains(id)
                ? null
                : switch (id) {
                    'game_901' => AttendanceReply.undecided,
                    'game_902' => AttendanceReply.attending,
                    'game_903' => null,
                    _ => AttendanceReply.notAttending,
                  });
    if (_doubleheaderGameIds.contains(id)) {
      return AttendanceSnapshot(id, actionReply, [
        for (final person in _doubleheaderReplies(id))
          RepliedAttendance(person.personId, person.displayName, person.reply,
              AttendanceQualification.teamPlayer),
      ]);
    }
    return AttendanceSnapshot(id, actionReply, const [
      RepliedAttendance(
        'fictional-teammate',
        '虛構隊友',
        AttendanceReply.attending,
        AttendanceQualification.teamPlayer,
      ),
    ]);
  }

  @override
  Future<AttendanceReport> attendanceReport(
    String id, {
    int historyLimit = 12,
    int minimumResponseRate = 0,
  }) async {
    probe.reportReads++;
    _findGame(id);
    final completeLineup = id == 'game_902';
    final doubleheaderReplies =
        _doubleheaderGameIds.contains(id) ? _doubleheaderReplies(id) : null;
    const lineupNames = [
      '林柏宇',
      '陳奕辰',
      '張庭瑋',
      '黃子謙',
      '吳承翰',
      '李昱廷',
      '周冠霖',
      '許書豪',
      '歐陽宇軒',
      '郭彥廷',
    ];
    return AttendanceReport(
      gameId: id,
      generatedAt: DateTime.utc(2026, 10, 27, 0, 30),
      observation: AttendanceReportObservation(
        8,
        historyLimit,
        minimumResponseRate,
      ),
      attending: doubleheaderReplies != null
          ? doubleheaderReplies
              .where((person) => _playsInDemo(person.reply))
              .toList()
          : completeLineup
              ? List.generate(
                  lineupNames.length,
                  (index) => AttendanceReportPerson(
                    'fictional-ready-$index',
                    lineupNames[index],
                    index == 8
                        ? AttendanceReply.leavingEarly
                        : index == 9
                            ? AttendanceReply.arrivingLate
                            : AttendanceReply.attending,
                    memberNumber: 101 + index,
                  ),
                )
              : const [
                  AttendanceReportPerson(
                    'fictional-attending',
                    '劉品安',
                    AttendanceReply.arrivingLate,
                    memberNumber: 118,
                  ),
                ],
      notAttending: doubleheaderReplies != null
          ? doubleheaderReplies
              .where((person) => !_playsInDemo(person.reply))
              .toList()
          : [
              if (completeLineup)
                const AttendanceReportPerson(
                  'fictional-tentative',
                  '曾以安',
                  AttendanceReply.undecided,
                ),
              AttendanceReportPerson(
                'fictional-not-attending',
                '謝明哲',
                AttendanceReply.notAttending,
              ),
            ],
      notYetReplied: completeLineup
          ? const []
          : const [
              AttendanceReportUnansweredPerson(
                personId: 'fictional-unanswered',
                displayName: '鄭宇翔',
                observedReplies: 7,
                observedGames: 8,
                responseRate: 88,
                participationRate: 63,
                nonparticipationRate: 25,
              ),
            ],
    );
  }

  @override
  Future<MutationResult> reply(
    String gameId,
    AttendanceReply reply, {
    required bool online,
  }) async {
    if (!online) throw const OfflineReadOnlyException();
    probe.replyMutations++;
    _findGame(gameId);
    _gameReplies[gameId] = reply;
    return MutationResult(
      gameId,
      reply,
      true,
      DateTime.utc(2026, 10, 27, 0, 30),
      const MutationNotification(NotificationStatus.notRequired, null),
      false,
    );
  }
}

const _doubleheaderGameIds = {'game_903', 'game_904'};

bool _playsInDemo(AttendanceReply reply) =>
    reply == AttendanceReply.attending ||
    reply == AttendanceReply.arrivingLate ||
    reply == AttendanceReply.leavingEarly;

List<AttendanceReportPerson> _doubleheaderReplies(String id) {
  const names = [
    '林柏宇',
    '陳奕辰',
    '張庭瑋',
    '黃子謙',
    '吳承翰',
    '李昱廷',
    '周冠霖',
    '許書豪',
    '歐陽宇軒',
    '郭彥廷',
    '劉品安',
    '謝明哲',
    '曾以安',
    '潘俊傑',
    '蔡育誠',
    '何冠佑',
    '司馬文豪',
    '高振宇',
  ];
  final replies = [
    ...List.filled(10, AttendanceReply.attending),
    ...List.filled(4, AttendanceReply.notAttending),
    ...List.filled(2, AttendanceReply.arrivingLate),
    AttendanceReply.leavingEarly,
    AttendanceReply.undecided,
  ];
  final offset = id == 'game_903' ? 0 : 3;
  return [
    for (final (index, name) in names.indexed)
      AttendanceReportPerson('fictional-doubleheader-$index', name,
          replies[(index + offset) % replies.length],
          memberNumber: 101 + index),
  ];
}

final _fictionalReportUiModel = SingleGameReportUiModel(
  gameId: 'game_901',
  gameLabel: '虛構校友隊 vs 範例友隊',
  generatedAt: DateTime.utc(2026, 10, 27, 0, 30),
  historyGames: 8,
  historyLimit: 12,
  minimumResponseRate: 0,
  attending: const [
    ReportParticipantUiModel(
      id: 'fictional-attending',
      displayName: '劉品安',
      memberNumber: 118,
      reply: AttendanceReply.arrivingLate,
    ),
  ],
  notAttending: const [
    ReportParticipantUiModel(
      id: 'fictional-not-attending',
      displayName: '謝明哲',
    ),
  ],
  notYetReplied: const [
    NotYetRepliedUiModel(
      id: 'fictional-unanswered',
      displayName: '鄭宇翔',
      observedReplies: 7,
      observedGames: 8,
      responseRate: 88,
      participationRate: 63,
      nonparticipationRate: 25,
    ),
  ],
);

class _ProductionDemoReportCache implements PrincipalOfficerReportCache {
  _ProductionDemoReportCache(SingleGameReportUiModel report)
      : _reports = {'fictional-officer::${report.gameId}': report};

  final Map<String, SingleGameReportUiModel> _reports;

  String _key(String principalId, String gameId) => '$principalId::$gameId';

  @override
  Future<void> clearPrincipal(String principalId) async {
    _reports.removeWhere((key, _) => key.startsWith('$principalId::'));
  }

  @override
  Future<SingleGameReportUiModel?> read(
    String principalId,
    String gameId,
  ) async =>
      _reports[_key(principalId, gameId)];

  @override
  Future<void> write(String principalId, SingleGameReportUiModel report) async {
    _reports[_key(principalId, report.gameId)] = report;
  }
}
