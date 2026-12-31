import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/account_deletion.dart';
import 'package:ntubtob_portal/app_theme.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/foundation.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/main.dart' as entrypoint;
import 'package:ntubtob_portal/notification_center.dart';
import 'package:ntubtob_portal/officer_prereview.dart';

Future<void> revealHomeEntry(WidgetTester tester, Finder finder) async {
  final scrollable = find
      .descendant(
        of: find.byType(BasicGamesView),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(finder, 180, scrollable: scrollable);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

class _DelayedIndexStore extends MemoryStore {
  final aIndexStarted = Completer<void>();
  final releaseA = Completer<void>();

  @override
  Future<void> write(String key, String value) async {
    if (key == 'cache-index:v1:install' && value.startsWith('person-A:')) {
      if (!aIndexStarted.isCompleted) aIndexStarted.complete();
      await releaseA.future;
    }
    await super.write(key, value);
  }
}

class QueueTransport implements ApiTransport {
  final List<ApiResponse> responses = [];
  final List<(String, String, Map<String, String>, Map<String, dynamic>?)>
      calls = [];
  Completer<void>? mutationGate;
  Completer<void>? getGate;
  bool networkOnPut = false;
  @override
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Map<String, dynamic>? body,
  }) async {
    calls.add((method, path, headers, body));
    if (method == 'GET' && getGate != null) {
      final gate = getGate!;
      getGate = null;
      await gate.future;
    }
    if (method == 'PUT' && networkOnPut) {
      networkOnPut = false;
      throw const NetworkException();
    }
    if (method == 'PUT' && mutationGate != null) {
      await mutationGate!.future;
    }
    return responses.removeAt(0);
  }
}

class PrincipalEventTransport implements ApiTransport {
  final aStarted = Completer<void>();
  final aResponse = Completer<ApiResponse>();
  final calls = <(String, String, String?)>[];

  @override
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Map<String, dynamic>? body,
  }) async {
    final authorization = headers['Authorization'];
    calls.add((method, path, authorization));
    if (authorization == 'Bearer access-a') {
      if (!aStarted.isCompleted) aStarted.complete();
      return aResponse.future;
    }
    if (authorization == 'Bearer access-b') {
      return ApiResponse(200, {
        'items': [eventJson(id: 'event_2')],
        'next_cursor': null,
      });
    }
    throw StateError('unexpected principal');
  }
}

Map<String, dynamic> gameJson({
  int? durationMinutes = 60,
  String? location = '球場',
}) =>
    {
      'id': 'g',
      'start_at': '2026-08-18T12:00:00Z',
      'duration_minutes': durationMinutes,
      'location': location,
      'home_team': 'Home',
      'away_team': 'Away',
    };

Map<String, dynamic> eventJson({
  String id = 'event_1',
  String status = 'published',
  bool withAttendance = false,
}) =>
    {
      'id': id,
      'title': '移地訓練',
      'type': 'trip',
      'status': status,
      'participation_category': 'guest_player',
      'start_at': '2026-09-01T01:00:00Z',
      'end_at': '2026-09-01T04:00:00Z',
      'attendance': withAttendance
          ? {
              'own_reply': 'maybe',
              'counts': {
                'attending': 1,
                'not_attending': 0,
                'maybe': 1,
                'unanswered': 2,
              },
            }
          : null,
      'activities': [
        {
          'id': 'activity_2',
          'title': '友誼賽',
          'type': 'game',
          'position': 2,
          'start_at': '2026-09-01T02:00:00Z',
          'end_at': '2026-09-01T04:00:00Z',
          'linked_game_id': 'game_44',
        },
        {
          'id': 'activity_1',
          'title': '另一場比賽',
          'type': 'game',
          'position': 1,
          'start_at': '2026-09-01T01:00:00Z',
          'end_at': '2026-09-01T01:30:00Z',
          'linked_game_id': 'game_45',
        },
        if (withAttendance)
          {
            'id': 'activity_3',
            'title': '集合',
            'type': 'gathering',
            'position': 3,
            'start_at': '2026-09-01T03:00:00Z',
            'end_at': null,
            'linked_game_id': null,
            'attendance': {
              'own_reply': null,
              'counts': {
                'attending': 0,
                'not_attending': 0,
                'maybe': 0,
                'unanswered': 4,
              },
            },
          },
      ],
    };

Map<String, dynamic> attendanceJson({String? ownReply = 'undecided'}) => {
      'game_id': 'g',
      'own_reply': ownReply,
      'replied': [
        {
          'person_id': 'p2',
          'display_name': '已回覆隊員',
          'reply': 'attending',
          'qualification': 'team_player',
        },
      ],
    };

Map<String, dynamic> errorJson(String code) => {
      'error': {
        'code': code,
        'message': 'safe',
        'request_id': 'request',
        'retryable': false,
        'retry_after_seconds': null,
        'field_errors': [],
      },
    };

Map<String, dynamic> mutationJson() => {
      'game_id': 'g',
      'reply': 'attending',
      'changed': true,
      'updated_at': '2026-08-18T12:00:00Z',
      'notification': {'status': 'not_required', 'code': null},
      'idempotent_replay': false,
    };

class _DeletionPort implements AccountDeletionPort {
  int reads = 0, requests = 0;
  @override
  Listenable? get changes => null;
  @override
  bool get online => true;
  @override
  void requireCurrent() {}
  @override
  Future<AccountDeletionReceipt?> read() async {
    reads++;
    return null;
  }

  @override
  Future<AccountDeletionReceipt> request({required bool confirmed}) {
    requests++;
    throw const AccountDeletionUnavailable();
  }
}

Future<BasicApi> apiFor(QueueTransport transport, MemoryStore store) async {
  final session = SessionController(transport, store, 'install', SecureIds());
  await session.accept(
    const SessionEnvelope(
      accessToken: 'access',
      refreshToken: 'refresh-token-with-at-least-32-characters',
      sessionId: 's',
      expiresIn: 900,
    ),
  );
  return BasicApi(session, store, 'install', SecureIds());
}

class LogoutLine implements LineLoginPort {
  @override
  Future<String> login(String nonce) async => 'unused';

  @override
  Future<void> logout() async {}
}

Future<
    ({
      SessionController session,
      BasicCache basicCache,
      NotificationCache notificationCache,
      DurablePrincipalOfficerReportCache reportCache,
      BasicApi api,
    })> aggregateComponents(
  MemoryStore store, {
  String installationId = 'install',
  QueueTransport? transport,
}) async {
  final actualTransport = transport ?? QueueTransport();
  final notificationCache = NotificationCache(store, installationId);
  final session = SessionController(
    actualTransport,
    store,
    installationId,
    SecureIds(),
    terminalPurge: notificationCache.clear,
  );
  return (
    session: session,
    basicCache: BasicCache(store, installationId),
    notificationCache: notificationCache,
    reportCache: DurablePrincipalOfficerReportCache(store, installationId),
    api: BasicApi(session, store, installationId, SecureIds()),
  );
}

class PurgeFailingMemoryStore extends MemoryStore {
  @override
  Future<void> deleteKeysWithPrefix(String prefix) async {
    if (prefix.startsWith('mutation:install:')) {
      throw StateError('local purge failed');
    }
    await super.deleteKeysWithPrefix(prefix);
  }
}

class ObservationFailingMemoryStore extends MemoryStore {
  @override
  Future<int> countKeysWithPrefix(String prefix, {required int maximum}) async {
    throw StateError('storage observation failed');
  }
}

class _FakeRecipients implements NotificationRecipientDirectory {
  _FakeRecipients(this.recipients);
  final List<NotificationRecipient>? recipients;
  @override
  Future<List<NotificationRecipient>> load() async =>
      recipients ?? (throw const ContractException('offline'));
}

class FakePublishingClient implements NotificationPublishingClient {
  FakePublishingClient({this.confirmFailuresRemaining = 0});
  int confirmFailuresRemaining;
  final List<Map<String, dynamic>> previews = [];
  final List<Map<String, dynamic>> confirms = [];
  @override
  Future<Map<String, dynamic>> preview(Map<String, dynamic> draft) async {
    previews.add(draft);
    return {
      'draft': draft,
      'recipient_count': 2,
      'revision': List.filled(64, 'a').join(),
      'confirmation_text': 'PUBLISH 2',
    };
  }

  @override
  Future<Map<String, dynamic>> confirm(
    Map<String, dynamic> draft,
    Map<String, dynamic> preview,
    String key,
  ) async {
    confirms.add({'draft': draft, 'preview': preview, 'key': key});
    if (confirmFailuresRemaining > 0) {
      confirmFailuresRemaining -= 1;
      throw StateError('fictional uncertain response');
    }
    return {
      'notification_id': 'notification_81',
      'recipient_count': 2,
      'deliveries': const [
        {'channel': 'in_app', 'status': 'succeeded', 'retryable': false},
        {'channel': 'push', 'status': 'pending', 'retryable': true},
      ],
      'idempotent_replay': false,
    };
  }
}

class DestinationNotificationClient implements NotificationClient {
  DestinationNotificationClient(this.values);

  List<MobileNotification> values;
  int detailReads = 0;
  int listReads = 0;
  int readMutations = 0;

  @override
  Future<MobileNotification> notification(String id) async {
    detailReads++;
    return values.singleWhere((item) => item.id == id);
  }

  @override
  Future<List<MobileNotification>> notifications(
      {bool unreadOnly = false}) async {
    listReads++;
    return values;
  }

  @override
  Future<int> unreadCount() async =>
      values.where((item) => !item.isRead).length;

  @override
  Future<NotificationReadResult> markRead(String id) async {
    readMutations++;
    final readAt = DateTime.utc(2026, 8, 22, 12);
    values = [
      for (final item in values)
        if (item.id == id) item.markRead(readAt) else item
    ];
    return NotificationReadResult(id, readAt, true);
  }

  @override
  Future<NotificationReadAllResult> markAllRead() async =>
      const NotificationReadAllResult(0, 0);
}

MobileNotification destinationNotification(
  Map<String, dynamic> destination, {
  String type = 'game_change',
}) =>
    MobileNotification.fromJson({
      'id': 'notification_147',
      'type': type,
      'title': '場地異動',
      'body': '比賽改到第二球場。',
      'created_at': '2026-08-22T11:00:00Z',
      'visible_until': '2026-11-20T11:00:00Z',
      'read_at': null,
      'destination': destination,
    });

void main() {
  test('only explicit non-review identity states offer recovery', () {
    expect(
      shouldOfferIdentityRecovery(
          state: AuthViewState.identityPending,
          pendingReviewCredential: 'line-or-google-review-only'),
      isFalse,
    );
    expect(
      shouldOfferIdentityRecovery(
          state: AuthViewState.identityPending, pendingReviewCredential: null),
      isTrue,
    );
    expect(
      shouldOfferIdentityRecovery(
          state: AuthViewState.accountUnavailable,
          pendingReviewCredential: null),
      isTrue,
    );
    expect(
      shouldOfferIdentityRecovery(
          state: AuthViewState.accountUnavailable,
          pendingReviewCredential: 'review-only-credential'),
      isFalse,
    );
    expect(
      shouldOfferIdentityRecovery(
          state: AuthViewState.loggedOut, pendingReviewCredential: null),
      isFalse,
    );
  });

  testWidgets('unlinked account exposes only the explicit recovery entry',
      (tester) async {
    var recoveryCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: AuthStatePanel(
        state: AuthViewState.accountUnavailable,
        onRecoverIdentity: () => recoveryCalls++,
      ),
    ));

    expect(
        find.byKey(const ValueKey('identity-recovery-entry')), findsOneWidget);
    expect(recoveryCalls, 0);
    await tester.tap(find.byKey(const ValueKey('identity-recovery-entry')));
    expect(recoveryCalls, 1);
  });

  test('auth operation context rejects terminal epoch and person races', () {
    const operation = AuthOperationContext(4, 'person-A');
    expect(operation.matches(currentEpoch: 4, currentPersonId: 'person-A'),
        isTrue);
    expect(operation.matches(currentEpoch: 5, currentPersonId: 'person-A'),
        isFalse);
    expect(operation.matches(currentEpoch: 4, currentPersonId: 'person-B'),
        isFalse);
    expect(operation.matches(currentEpoch: 5, currentPersonId: null), isFalse);
  });

  test('fenced basic cache cannot let delayed A replace completed B', () async {
    final store = _DelayedIndexStore();
    final cache = BasicCache(store, 'install');
    var generation = 1;
    final a = cache.saveFenced(
      const Person('person-A', 'A', ['games:read']),
      const [],
      DateTime.utc(2026),
      generation: 1,
      isCurrent: () => generation == 1,
    );
    await store.aIndexStarted.future;
    generation = 2;
    await cache.saveFenced(
      const Person('person-B', 'B', ['games:read']),
      const [],
      DateTime.utc(2026, 1, 2),
      generation: 2,
      isCurrent: () => generation == 2,
    );
    store.releaseA.complete();
    expect(await a, isFalse);
    expect((await cache.load())!.person.id, 'person-B');
    expect(store.values.keys.any((key) => key.contains('person-A')), isFalse);
  });

  testWidgets('terminal profile mutation invokes canonical route reset',
      (tester) async {
    final transport = QueueTransport()
      ..responses.addAll([
        const ApiResponse(401, null),
        const ApiResponse(401, null),
      ]);
    final store = MemoryStore();
    final sessions =
        SessionController(transport, store, 'install', SecureIds());
    await sessions.accept(const SessionEnvelope(
      accessToken: 'access',
      refreshToken: 'refresh-token-with-at-least-32-characters',
      sessionId: 'session',
      expiresIn: 900,
    ));
    final api = BasicApi(sessions, store, 'install', SecureIds());
    var terminals = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (rootContext) => Scaffold(
                body: FilledButton(
                  onPressed: () =>
                      Navigator.of(rootContext).push(MaterialPageRoute<void>(
                    builder: (_) => DisplayNamePage(
                      api: api,
                      person: const Person('person-A', 'A', ['games:read']),
                      onTerminalSession: () async {
                        terminals++;
                        Navigator.of(rootContext)
                            .popUntil((route) => route.isFirst);
                      },
                    ),
                  )),
                  child: const Text('open'),
                ),
              )),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Updated');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(terminals, 1);
    expect(find.byType(DisplayNamePage), findsNothing);
    expect(await sessions.observePresence(), isFalse);
  });
  test('app theme reserves the global primary for team navy', () {
    expect(appBrandNavy, const Color(0xff14243b));
    final primary = appTheme(Brightness.light).colorScheme.primary;
    expect(primary.b, greaterThan(primary.g));
    expect(primary.b, greaterThan(primary.r));
  });

  for (final state in AuthViewState.values) {
    testWidgets('$state has distinguishable semantics', (tester) async {
      await tester.pumpWidget(MaterialApp(home: AuthStatePanel(state: state)));
      expect(find.bySemanticsLabel(RegExp('.+')), findsWidgets);
      if (state == AuthViewState.booting || state == AuthViewState.exchanging) {
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      }
    });
  }

  testWidgets('unresolved native timeout hides login action', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AuthStatePanel(state: AuthViewState.timeoutUnresolved),
          floatingActionButton: LoginActionButton(
            state: AuthViewState.timeoutUnresolved,
            onLogin: null,
          ),
        ),
      ),
    );
    expect(find.text('LINE 登入已逾時，請關閉既有登入畫面後返回'), findsOneWidget);
    expect(find.byTooltip('LINE 登入'), findsNothing);
  });

  testWidgets('confirmed cancellation re-enables one login action', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          floatingActionButton: LoginActionButton(
            state: AuthViewState.cancelled,
            onLogin: () => calls++,
          ),
        ),
      ),
    );
    expect(find.byTooltip('LINE 登入'), findsOneWidget);
    await tester.tap(find.byTooltip('LINE 登入'));
    expect(calls, 1);
  });

  testWidgets('sign-in screen shows the crest, status and login buttons', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var line = 0, google = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SignInScreen(
            status: const AuthStatePanel(
                state: AuthViewState.loggedOut, compact: true),
            actions: LoginActionButton(
              state: AuthViewState.loggedOut,
              onLogin: () => line++,
              onGoogleLogin: () => google++,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(AppTeamLogo), findsOneWidget);
    expect(find.text('臺大校友比賽報你知'), findsOneWidget);
    expect(find.text('請使用 LINE 登入'), findsOneWidget);
    expect(find.text('使用 Apple 登入'), findsNothing);
    await tester.tap(find.text('使用 LINE 登入'));
    await tester.tap(find.text('Google 登入'));
    expect((line, google), (1, 1));
    expect(tester.takeException(), isNull);
  });

  test('fake versus real composition selects separate roots', () {
    final fake = entrypoint.composeRoot(
      AppConfig.parse(flavor: 'development', mode: 'fake'),
    );
    final real = entrypoint.composeRoot(
      AppConfig.parse(
        flavor: 'staging',
        mode: 'real',
        apiBaseUrl: 'https://example.invalid',
        lineChannelId: '123',
        googleClientId: 'fixture-ios.apps.googleusercontent.com',
        googleServerClientId: 'fixture-web.apps.googleusercontent.com',
      ),
    );
    expect(fake, isA<DemoApp>());
    expect(real, isA<BasicBootstrapApp>());
  });

  test('only recoverable network plus cache becomes offline', () {
    expect(
      classifyFailure(const NetworkException(), hasCache: true),
      AuthViewState.offline,
    );
    expect(
      classifyFailure(const NetworkException(), hasCache: false),
      AuthViewState.recoverableError,
    );
    expect(
      classifyFailure(const ContractException('bad'), hasCache: true),
      AuthViewState.contractError,
    );
    expect(
      classifyFailure(const SessionExpiredException(), hasCache: true),
      AuthViewState.sessionExpired,
    );
  });

  test('pending Basic reload disables terminal logout', () {
    expect(
      canStartLogout(AuthViewState.authenticated, basicLoadInProgress: false),
      isTrue,
    );
    expect(
      canStartLogout(AuthViewState.authenticated, basicLoadInProgress: true),
      isFalse,
    );
    expect(
      canStartLogout(AuthViewState.offline, basicLoadInProgress: false),
      isFalse,
    );
  });

  test(
    'retained logout callback cannot cross a pending Basic reload',
    () async {
      var logoutCalls = 0;
      Future<void> logout() async => logoutCalls++;

      await runBasicLogoutIfAllowed(
        state: AuthViewState.authenticated,
        basicLoadInProgress: true,
        logout: logout,
      );
      expect(logoutCalls, 0);

      await runBasicLogoutIfAllowed(
        state: AuthViewState.authenticated,
        basicLoadInProgress: false,
        logout: logout,
      );
      expect(logoutCalls, 1);
    },
  );

  test('native platform mapping accepts only Android and iOS', () {
    expect(nativePlatformName(TargetPlatform.android), 'android');
    expect(nativePlatformName(TargetPlatform.iOS), 'ios');
    expect(nativePlatformName(TargetPlatform.windows), isNull);
    expect(nativePlatformName(TargetPlatform.linux), isNull);
    expect(nativePlatformName(TargetPlatform.macOS), isNull);
    expect(nativePlatformName(TargetPlatform.fuchsia), isNull);
  });

  testWidgets(
      'real Basic composition opens loaded notification detail without fetch',
      (tester) async {
    final item = destinationNotification({
      'type': 'notification',
      'notification_id': 'notification_147',
    });
    final client = DestinationNotificationClient([item]);
    final controller = NotificationCenterController(
      client: client,
      cache: NotificationCache(MemoryStore(), 'install'),
      principal: const Person('p', 'Basic', ['notifications:read']),
    );
    await controller.load(online: true);
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: controller.principal,
        games: const [],
        online: true,
        lastSyncedAt: DateTime.utc(2026),
        notificationController: controller,
      ),
    ));

    await revealHomeEntry(
        tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('場地異動'));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationDetailPage), findsOneWidget);
    expect(find.text('比賽改到第二球場。'), findsOneWidget);
    expect(client.detailReads, 0);
    expect(client.readMutations, 1);
  });

  testWidgets('Event notification destination loads the authorized Event',
      (tester) async {
    final item = destinationNotification(
      {'type': 'event', 'event_id': 'event_147'},
      type: 'event_updated',
    );
    final client = DestinationNotificationClient([item]);
    final controller = NotificationCenterController(
      client: client,
      cache: NotificationCache(MemoryStore(), 'install'),
      principal: const Person(
        'p',
        'Basic',
        ['notifications:read', 'events:read'],
      ),
    );
    await controller.load(online: true);
    final transport = QueueTransport()
      ..responses.add(ApiResponse(200, {'items': [], 'next_cursor': null}))
      ..responses.add(ApiResponse(200, eventJson(id: 'event_147')));
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: controller.principal,
        games: const [],
        online: true,
        lastSyncedAt: DateTime.utc(2026),
        notificationController: controller,
      ),
    ));

    await revealHomeEntry(
        tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('場地異動'));
    await tester.pumpAndSettle();

    expect(find.byType(EventDetailPage), findsOneWidget);
    expect(find.text('受邀身分：客座球員'), findsOneWidget);
    expect(transport.calls.last.$2, '/events/event_147');
    expect(client.detailReads, 0);
  });

  testWidgets('unauthorized game destination stays in centre without I/O',
      (tester) async {
    final item = destinationNotification({
      'type': 'game',
      'game_id': 'game_147',
    });
    final client = DestinationNotificationClient([item]);
    final controller = NotificationCenterController(
      client: client,
      cache: NotificationCache(MemoryStore(), 'install'),
      principal: const Person('p', 'Basic', ['notifications:read']),
    );
    await controller.load(online: true);
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: controller.principal,
        games: const [],
        online: true,
        lastSyncedAt: DateTime.utc(2026),
        notificationController: controller,
      ),
    ));

    await revealHomeEntry(
        tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('場地異動'));
    await tester.pump();

    expect(find.byType(NotificationCenter), findsOneWidget);
    expect(find.text('找不到這場賽事。'), findsOneWidget);
    expect(transport.calls, isEmpty);
    expect(client.detailReads, 0);
  });

  testWidgets(
      'offline authorized game destination opens cached read-only detail',
      (tester) async {
    final item = destinationNotification({
      'type': 'game',
      'game_id': 'game_147',
    });
    final cache = NotificationCache(MemoryStore(), 'install');
    const person = Person('p', 'Basic', ['notifications:read']);
    await cache.save(person, [item], DateTime.utc(2026, 8, 22));
    final client = DestinationNotificationClient([item]);
    final controller = NotificationCenterController(
      client: client,
      cache: cache,
      principal: person,
      clock: () => DateTime.utc(2026, 8, 22, 12),
    );
    await controller.load(online: false);
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: person,
        games: [
          Game('game_147', DateTime.utc(2026, 9), 60, null, 'Home', 'Away')
        ],
        online: false,
        lastSyncedAt: DateTime.utc(2026),
        notificationController: controller,
      ),
    ));

    await revealHomeEntry(
        tester, find.byKey(const ValueKey('home-tab-notifications')));
    await tester.tap(find.byKey(const ValueKey('home-tab-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('場地異動'));
    await tester.pumpAndSettle();

    expect(find.byType(CachedGameDetailPage), findsOneWidget);
    expect(find.text('目前離線，顯示上次的賽事。'), findsOneWidget);
    expect(transport.calls, isEmpty);
    expect(client.readMutations, 0);
  });

  testWidgets('Basic-only navigation exposes games and no management', (
    tester,
  ) async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: [Game('g', DateTime.utc(2026), 60, null, 'Home', 'Away')],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('game-g')),
      100,
    );
    expect(find.byKey(const ValueKey('game-g')), findsOneWidget);
    expect(find.text('管理'), findsNothing);
    expect(find.text('系統公告'), findsNothing);
  });

  testWidgets('events capability gates entry and offline performs zero reads', (
    tester,
  ) async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: const Person('p', 'Basic', ['games:read']),
        games: const [],
        online: true,
        lastSyncedAt: DateTime.utc(2026),
      ),
    ));
    expect(find.byKey(const ValueKey('home-tab-events')), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: BasicGamesView(
        api: api,
        person: const Person('p', 'Basic', ['games:read', 'events:read']),
        games: const [],
        online: false,
        lastSyncedAt: DateTime.utc(2026),
      ),
    ));
    await revealHomeEntry(
        tester, find.byKey(const ValueKey('events-offline-unavailable')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('events-offline-unavailable')),
        findsOneWidget);
    expect(transport.calls, isEmpty);
  });

  testWidgets(
      'event list shows loading and cancelled detail with scoped game links', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gate = Completer<void>();
    final transport = QueueTransport()
      ..getGate = gate
      ..responses.addAll([
        ApiResponse(200, {
          'items': [eventJson(status: 'cancelled')],
          'next_cursor': null,
        }),
        ApiResponse(200, eventJson(status: 'cancelled')),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: EventListPage(
        api: api,
        online: true,
        principalScope: 'person_1',
        visibleGames: [
          Game('game_44', DateTime.utc(2026, 9, 1, 2), 120, null, 'Home',
              'Away'),
        ],
      ),
    ));
    expect(find.byKey(const ValueKey('events-loading')), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('已取消'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('event-event_1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-cancelled')), findsOneWidget);
  });

  testWidgets(
      'event cards distinguish unknown and unanswered attendance on phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final unanswered = eventJson(id: 'event_2', withAttendance: true);
    unanswered['attendance'] = {
      ...unanswered['attendance'] as Map<String, Object?>,
      'own_reply': null,
    };
    final transport = QueueTransport()
      ..responses.add(ApiResponse(200, {
        'items': [eventJson(), unanswered],
        'next_cursor': null,
      }));
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: EventListPage(
        api: api,
        online: true,
        principalScope: 'person_1',
        visibleGames: const [],
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('球隊活動'), findsOneWidget);
    expect(find.text('查看出席狀態'), findsOneWidget);
    expect(find.text('我的回覆：尚未回覆'), findsOneWidget);
    final date = DateTime.parse(unanswered['start_at'] as String).toLocal();
    final localizations =
        MaterialLocalizations.of(tester.element(find.byType(EventListPage)));
    expect(find.text(localizations.formatFullDate(date)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('event linked game resolves only inside the visible game scope', () {
    final visible = [
      Game('game_44', DateTime.utc(2026, 9, 1, 2), 120, null, 'Home', 'Away'),
    ];
    expect(visibleLinkedGame('game_44', visible)?.id, 'game_44');
    expect(visibleLinkedGame('game_45', visible), isNull);
    expect(visibleLinkedGame(null, visible), isNull);
  });

  testWidgets(
      'event detail saves three-state activity and keeps linked Game five-state',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final initial = eventJson(withAttendance: true);
    final updated = eventJson(withAttendance: true);
    (updated['attendance'] as Map<String, dynamic>)['own_reply'] = 'attending';
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, initial),
        ApiResponse(200, {
          'event': updated,
          'changed': true,
          'idempotent_replay': false,
        }),
        ApiResponse(200, updated),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: EventDetailPage(
        api: api,
        eventId: 'event_1',
        principalScope: 'person_1',
        visibleGames: [
          Game('game_44', DateTime.utc(2026, 9, 1, 2), 120, null, 'Home',
              'Away'),
        ],
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('event-header')), findsOneWidget);
    for (final reply in EventAttendanceReply.values) {
      expect(find.byKey(ValueKey('event-reply-${reply.wire}')), findsOneWidget);
      expect(
        find.byKey(ValueKey('activity-activity_3-reply-${reply.wire}')),
        findsOneWidget,
      );
    }
    for (final reply in AttendanceReply.values) {
      expect(
        find.byKey(ValueKey('activity-activity_2-game-reply-${reply.wire}')),
        findsOneWidget,
      );
    }

    await tester.tap(
      find.byKey(const ValueKey('event-reply-attending')),
    );
    await tester.pumpAndSettle();
    expect(find.text('確認出席回覆'), findsOneWidget);
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('event-mutation-message')), findsOneWidget);
    expect(transport.calls[1].$1, 'PUT');
    expect(transport.calls[1].$2, '/events/event_1/attendance-reply');
    expect(transport.calls[1].$4, {
      'reply': 'attending',
      'apply_to_activities': false,
    });
  });

  testWidgets('a game not invited yet is explained and takes no reply',
      (tester) async {
    final json = jsonDecode(jsonEncode(eventJson(withAttendance: true)))
        as Map<String, dynamic>;
    json['participation_category'] = 'team_player';
    final waiting = (json['activities'] as List).first as Map<String, dynamic>;
    waiting
      ..['linked_game_id'] = null
      ..['attendance'] = null
      ..['start_at'] = '2090-09-01T02:00:00Z'
      ..['end_at'] = null;
    final api = await apiFor(
        QueueTransport()..responses.add(ApiResponse(200, json)), MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: EventDetailPage(
        api: api,
        eventId: 'event_1',
        principalScope: 'person_1',
        visibleGames: const [],
      ),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('還沒開放回覆，發邀請時會通知你'), 200);
    for (final kind in ['reply', 'game-reply']) {
      expect(find.byKey(ValueKey('activity-activity_2-$kind-attending')),
          findsNothing);
    }
  });

  test('uncertain Event reply retains and reuses its durable key', () async {
    final store = MemoryStore();
    final transport = QueueTransport()
      ..networkOnPut = true
      ..responses.add(ApiResponse(503, errorJson('service_unavailable')));
    final api = await apiFor(transport, store);

    await expectLater(
      api.replyToEvent(
        'event_1',
        EventAttendanceReply.maybe,
        applyToActivities: true,
        online: true,
      ),
      throwsA(isA<EventMutationUncertainException>()),
    );
    expect(
      await store.countKeysWithPrefix('event-mutation:install:', maximum: 2),
      1,
    );
    transport.responses.add(ApiResponse(200, {
      'event': eventJson(withAttendance: true),
      'changed': true,
      'idempotent_replay': true,
    }));

    await api.replyToEvent(
      'event_1',
      EventAttendanceReply.maybe,
      applyToActivities: true,
      online: true,
    );

    expect(transport.calls[0].$3['Idempotency-Key'], isNotEmpty);
    expect(
      transport.calls[2].$3['Idempotency-Key'],
      transport.calls[0].$3['Idempotency-Key'],
    );
    expect(
      await store.countKeysWithPrefix('event-mutation:install:', maximum: 2),
      0,
    );
  });

  testWidgets('event list distinguishes empty and recoverable error', (
    tester,
  ) async {
    final emptyTransport = QueueTransport()
      ..responses.add(const ApiResponse(200, {
        'items': <dynamic>[],
        'next_cursor': null,
      }));
    await tester.pumpWidget(MaterialApp(
      home: EventListPage(
        api: await apiFor(emptyTransport, MemoryStore()),
        online: true,
        principalScope: 'person_1',
        visibleGames: const [],
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('events-empty')), findsOneWidget);

    final errorTransport = QueueTransport()
      ..responses.add(ApiResponse(503, errorJson('service_unavailable')));
    await tester.pumpWidget(MaterialApp(
      home: EventListPage(
        key: UniqueKey(),
        api: await apiFor(errorTransport, MemoryStore()),
        online: true,
        principalScope: 'person_1',
        visibleGames: const [],
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('events-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('events-retry')), findsOneWidget);
  });

  testWidgets('terminal event list auth clears projection and returns root', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll(const [
        ApiResponse(401, null),
        ApiResponse(401, null),
      ]);
    final store = MemoryStore();
    final api = await apiFor(transport, store);
    var terminalCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (rootContext) => Scaffold(
          body: FilledButton(
            onPressed: () => Navigator.of(rootContext).push(
              MaterialPageRoute<void>(
                builder: (_) => EventListPage(
                  api: api,
                  online: true,
                  principalScope: 'person_1',
                  visibleGames: const [],
                  onTerminalSession: () async {
                    terminalCalls++;
                    Navigator.of(rootContext)
                        .popUntil((route) => route.isFirst);
                  },
                ),
              ),
            ),
            child: const Text('open events'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open events'));
    await tester.pumpAndSettle();

    expect(terminalCalls, 1);
    expect(find.byType(EventListPage), findsNothing);
    expect(await api.session.observePresence(), isFalse);
    expect(find.byKey(const ValueKey('events-error')), findsNothing);
  });

  testWidgets('terminal event detail uses the canonical session callback', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll(const [
        ApiResponse(401, null),
        ApiResponse(401, null),
      ]);
    final api = await apiFor(transport, MemoryStore());
    var terminalCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (rootContext) => Scaffold(
          body: FilledButton(
            onPressed: () => Navigator.of(rootContext).push(
              MaterialPageRoute<void>(
                builder: (_) => EventDetailPage(
                  api: api,
                  eventId: 'event_1',
                  principalScope: 'person_1',
                  visibleGames: const [],
                  onTerminalSession: () async {
                    terminalCalls++;
                    Navigator.of(rootContext)
                        .popUntil((route) => route.isFirst);
                  },
                ),
              ),
            ),
            child: const Text('open event detail'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open event detail'));
    await tester.pumpAndSettle();

    expect(terminalCalls, 1);
    expect(find.byType(EventDetailPage), findsNothing);
    expect(find.byKey(const ValueKey('event-detail-error')), findsNothing);
  });

  testWidgets('principal switch fences a stale event list completion', (
    tester,
  ) async {
    final transport = PrincipalEventTransport();
    final store = MemoryStore();
    final sessions = SessionController(
      transport,
      store,
      'install',
      SecureIds(),
    );
    await sessions.accept(const SessionEnvelope(
      accessToken: 'access-a',
      refreshToken: 'refresh-token-a-with-at-least-32-characters',
      sessionId: 'session-a',
      expiresIn: 900,
    ));
    final api = BasicApi(sessions, store, 'install', SecureIds());
    const pageKey = ValueKey('principal-fenced-events');
    await tester.pumpWidget(MaterialApp(
      home: EventListPage(
        key: pageKey,
        api: api,
        online: true,
        principalScope: 'person_1',
        visibleGames: const [],
      ),
    ));
    await transport.aStarted.future;

    await sessions.accept(const SessionEnvelope(
      accessToken: 'access-b',
      refreshToken: 'refresh-token-b-with-at-least-32-characters',
      sessionId: 'session-b',
      expiresIn: 900,
    ));
    await tester.pumpWidget(MaterialApp(
      home: EventListPage(
        key: pageKey,
        api: api,
        online: true,
        principalScope: 'person_2',
        visibleGames: const [],
      ),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('event-event_2')), findsOneWidget);

    transport.aResponse.complete(ApiResponse(200, {
      'items': [eventJson(id: 'event_1')],
      'next_cursor': null,
    }));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('event-event_2')), findsOneWidget);
    expect(find.byKey(const ValueKey('event-event_1')), findsNothing);
  });

  testWidgets('fresh account status is reachable with safe semantics', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person(
              'hidden-id',
              '可見名稱',
              [
                'hidden-capability',
              ],
              accessLevel: AccessLevel.admin),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026, 8, 20, 1, 2),
          principalProvenance: PrincipalProvenance.freshServer,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-data-status-entry')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '帳號與資料狀態'), findsOneWidget);
    expect(find.text('可見名稱'), findsOneWidget);
    expect(find.text('已同步的帳號資料'), findsOneWidget);
    expect(find.byKey(const ValueKey('management-report-entry')), findsNothing);
    expect(api.session.api, isA<QueueTransport>());
    expect((api.session.api as QueueTransport).calls, isEmpty);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('account-data-provenance')),
    );
    expect(semantics.label, contains('資料已是最新'));
    final renderedText = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(AccountDataStatusPage),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
        .join('\n');
    final pageSemantics = [
      tester.getSemantics(find.byKey(const ValueKey('account-display-name'))),
      tester.getSemantics(find.byKey(const ValueKey('account-last-sync'))),
      semantics,
    ].map((node) => node.label).join('\n');
    for (final sensitive in [
      'hidden-id',
      'hidden-capability',
      'admin',
      'access',
      'token',
      'session',
      'endpoint',
      'cache',
      'fresh_server',
      'offline_cache',
    ]) {
      expect(renderedText, isNot(contains(sensitive)));
      expect(pageSemantics, isNot(contains(sensitive)));
      expect(semantics.label, isNot(contains(sensitive)));
    }
  });

  for (final online in [true, false]) {
    testWidgets('logout lives in the account tab only while online=$online',
        (tester) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      var logoutCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: BasicGamesView(
            api: api,
            person: const Person('person-id', '名稱', ['games:read']),
            games: const [],
            online: online,
            lastSyncedAt: DateTime.utc(2026, 8, 20),
            onLogout: () async => logoutCalls++,
          ),
        ),
      );

      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home-tab-account')));
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('logout-entry'));
      if (!online) {
        expect(entry, findsNothing);
        return;
      }
      await tester.scrollUntilVisible(entry, 200);
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pump();
      expect(logoutCalls, 1);
    });
  }

  for (final online in [true, false]) {
    testWidgets(
        'support and app information is reachable without transport, online=$online',
        (
      tester,
    ) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      await tester.pumpWidget(
        MaterialApp(
          home: BasicGamesView(
            api: api,
            person: const Person('person-id', '名稱', ['games:read']),
            games: const [],
            online: online,
            lastSyncedAt: DateTime.utc(2026, 8, 20),
            principalProvenance: online
                ? PrincipalProvenance.freshServer
                : PrincipalProvenance.offlineCache,
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('home-tab-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('support-app-info-entry')));
      await tester.pumpAndSettle();

      expect(find.text('支援與 App 資訊'), findsOneWidget);
      final versionRow = find.byKey(const ValueKey('app-version-metadata'));
      final buildRow = find.byKey(const ValueKey('app-build-metadata'));
      await tester.scrollUntilVisible(buildRow, 200);
      expect(versionRow, findsOneWidget);
      expect(buildRow, findsOneWidget);
      expect(
        find.descendant(of: versionRow, matching: find.text('App 版本')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: versionRow, matching: find.text('未提供')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: buildRow, matching: find.text('Build')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: buildRow, matching: find.text('未提供')),
        findsOneWidget,
      );
      expect((api.session.api as QueueTransport).calls, isEmpty);
    });
  }

  testWidgets('a supplied deletion client opens the deletion page from support',
      (tester) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    final port = _DeletionPort();
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('person-id', '名稱', ['games:read']),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026, 8, 20),
          principalProvenance: PrincipalProvenance.freshServer,
          deletionClient: port,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('support-app-info-entry')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('account-deletion-status-entry')));
    await tester.pumpAndSettle();

    expect(find.byType(AccountDeletionPage), findsOneWidget);
    expect(port.reads, 1);
    expect(port.requests, 0);
  });

  testWidgets('offline account status is read-only and non-authoritative', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('offline-id', '離線名稱', ['games:read']),
          games: const [],
          online: false,
          lastSyncedAt: DateTime.utc(2026, 8, 20),
          principalProvenance: PrincipalProvenance.offlineCache,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-data-status-entry')));
    await tester.pumpAndSettle();
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('account-data-provenance')),
    );
    expect(semantics.label, contains('目前離線'));
    expect(semantics.label, contains('只能查看'));
    expect(find.byTooltip('重新整理賽事'), findsNothing);
    expect(find.text('出席報表'), findsNothing);
    expect((api.session.api as QueueTransport).calls, isEmpty);
  });

  testWidgets(
    'unknown account provenance fails closed without internal labels',
    (tester) async {
      final transport = QueueTransport();
      final api = await apiFor(transport, MemoryStore());
      await tester.pumpWidget(
        MaterialApp(
          home: BasicGamesView(
            api: api,
            person: const Person('unknown-id', '未知來源名稱', ['games:read']),
            games: const [],
            online: true,
            lastSyncedAt: DateTime.utc(2026, 8, 20),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('home-tab-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('account-data-status-entry')));
      await tester.pumpAndSettle();
      final semantics = tester.getSemantics(
        find.byKey(const ValueKey('account-data-provenance')),
      );
      expect(semantics.label, contains('資料可能不是最新'));
      expect(semantics.label, isNot(contains('fresh_server')));
      expect(semantics.label, isNot(contains('offline_cache')));
      expect(transport.calls, isEmpty);
    },
  );

  testWidgets('debug projection localizes every role and report-read state', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    final cases = <(AccessLevel, bool, String)>[
      (AccessLevel.basic, false, '一般使用者'),
      (AccessLevel.basic, true, '一般使用者'),
      (AccessLevel.officer, false, '幹部'),
      (AccessLevel.officer, true, '幹部'),
      (AccessLevel.admin, false, '系統管理者'),
      (AccessLevel.admin, true, '系統管理者'),
    ];
    for (final (accessLevel, enabled, role) in cases) {
      await tester.pumpWidget(
        MaterialApp(
          home: BasicGamesView(
            api: api,
            person: Person(
              'p',
              'Visible elsewhere',
              enabled ? const ['attendance:report:read'] : const [],
              accessLevel: accessLevel,
            ),
            games: const [],
            online: true,
            lastSyncedAt: DateTime.utc(2026),
            principalProvenance: PrincipalProvenance.freshServer,
            diagnosticEnabled: true,
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('home-tab-account')));
      await tester.pumpAndSettle();
      await revealHomeEntry(
          tester, find.byKey(const ValueKey('debug-principal-projection')));
      final projection = find.byKey(
        const ValueKey('debug-principal-projection'),
      );
      expect(projection, findsOneWidget);
      expect(
        tester.getSemantics(projection).label,
        contains(
          '偵錯權限投影：$role；報表讀取：${enabled && accessLevel != AccessLevel.basic ? '啟用' : '停用'}；來源：fresh_server（伺服器最新驗證）',
        ),
      );
      expect(find.text('attendance:report:read'), findsNothing);
      expect(find.text('p'), findsNothing);
    }
  });

  testWidgets('fresh Basic and Officer projections are authoritative', (
    tester,
  ) async {
    final cases = <(Person, String)>[
      (
        const Person('basic-id', 'Basic', ['games:read']),
        '偵錯權限投影：一般使用者；報表讀取：停用；來源：fresh_server（伺服器最新驗證）',
      ),
      (
        const Person(
            'officer-id',
            'Officer',
            [
              'attendance:report:read',
            ],
            accessLevel: AccessLevel.officer),
        '偵錯權限投影：幹部；報表讀取：啟用；來源：fresh_server（伺服器最新驗證）',
      ),
    ];

    for (final (person, expectedLabel) in cases) {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: DebugPrincipalProjection(
              person: person,
              provenance: PrincipalProvenance.freshServer,
            ),
          ),
        ),
      );
      final projection = find.byKey(
        const ValueKey('debug-principal-projection'),
      );
      expect(
        tester.widget<Semantics>(projection).properties.label,
        expectedLabel,
      );
    }
  });

  testWidgets('offline cached Officer is explicitly non-authoritative', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person(
              'cached-id',
              'Cached Officer',
              [
                'attendance:report:read',
              ],
              accessLevel: AccessLevel.officer),
          games: const [],
          online: false,
          lastSyncedAt: DateTime.utc(2026),
          principalProvenance: PrincipalProvenance.offlineCache,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await revealHomeEntry(
        tester, find.byKey(const ValueKey('debug-principal-projection')));
    final projection = find.byKey(const ValueKey('debug-principal-projection'));
    final label = tester.getSemantics(projection).label;
    expect(label, contains('報表讀取：啟用'));
    expect(label, contains('來源：offline_cache（離線快取，非權威）'));
    expect(label, isNot(contains('fresh_server')));
    await tester.tap(find.byKey(const ValueKey('home-tab-games')));
    await tester.pumpAndSettle();
    await revealHomeEntry(
        tester, find.byKey(const ValueKey('management-report-entry')));
    expect(
      find.byKey(const ValueKey('management-report-entry')),
      findsOneWidget,
    );
  });

  testWidgets('direct widget injection without provenance fails closed', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person(
              'injected-id',
              'Injected Officer',
              [
                'attendance:report:read',
              ],
              accessLevel: AccessLevel.officer),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    await revealHomeEntry(
        tester, find.byKey(const ValueKey('debug-principal-projection')));
    final projection = find.byKey(const ValueKey('debug-principal-projection'));
    final label = tester.getSemantics(projection).label;
    expect(label, contains('來源：unknown（來源未確認，非權威）'));
    expect(label, isNot(contains('fresh_server')));
  });

  testWidgets('debug projection excludes sensitive principal material', (
    tester,
  ) async {
    const sensitive = [
      'person-sensitive-id',
      'Sensitive Display Name',
      'raw:capability',
      'token-sensitive',
      'origin-sensitive',
      'body-sensitive',
      'storage-sensitive',
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: DebugPrincipalProjection(
            person: Person(
                sensitive[0],
                sensitive[1],
                [
                  sensitive[2],
                  sensitive[3],
                ],
                accessLevel: AccessLevel.officer),
            provenance: PrincipalProvenance.offlineCache,
          ),
        ),
      ),
    );

    final projection = find.byKey(const ValueKey('debug-principal-projection'));
    final label = tester.getSemantics(projection).label;
    for (final value in sensitive) {
      expect(label, isNot(contains(value)));
    }
  });

  testWidgets(
    'release-mode hard gate hides projection without changing guard',
    (tester) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      const person = Person(
          'p',
          'Officer',
          [
            'attendance:report:read',
          ],
          accessLevel: AccessLevel.officer);
      await tester.pumpWidget(
        MaterialApp(
          home: BasicGamesView(
            api: api,
            person: person,
            games: const [],
            online: true,
            lastSyncedAt: DateTime.utc(2026),
            diagnosticEnabled: false,
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('debug-principal-projection')),
        findsNothing,
      );
      await revealHomeEntry(
          tester, find.byKey(const ValueKey('management-report-entry')));
      expect(
        find.byKey(const ValueKey('management-report-entry')),
        findsOneWidget,
      );
    },
  );

  test('release hard gate cannot be overridden by an injected flag', () {
    expect(
      DebugPrincipalProjection.shouldRender(
        debugBuild: false,
        diagnosticEnabled: true,
      ),
      isFalse,
    );
    expect(
      DebugPrincipalProjection.shouldRender(
        debugBuild: true,
        diagnosticEnabled: false,
      ),
      isFalse,
    );
    expect(
      DebugPrincipalProjection.shouldRender(
        debugBuild: true,
        diagnosticEnabled: true,
      ),
      isTrue,
    );
  });

  testWidgets(
    'server report grant exposes only the read-only management route',
    (tester) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      await tester.pumpWidget(
        MaterialApp(
          home: BasicGamesView(
            api: api,
            person: const Person(
                'p',
                'Officer',
                [
                  'games:read',
                  'attendance:report:read',
                ],
                accessLevel: AccessLevel.officer),
            games: [Game('g', DateTime.utc(2026), 60, null, 'Home', 'Away')],
            online: true,
            lastSyncedAt: DateTime.utc(2026),
          ),
        ),
      );
      await revealHomeEntry(
          tester, find.byKey(const ValueKey('management-report-entry')));
      expect(
        find.byKey(const ValueKey('management-report-entry')),
        findsOneWidget,
      );
      expect(find.text('通知廣播'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('management-report-entry')));
      await tester.pumpAndSettle();
      expect(find.byType(AttendanceOverviewPage), findsOneWidget);
      expect(
          find.byKey(const ValueKey('attendance-overview-g')), findsOneWidget);
      expect(find.text('送出回覆'), findsNothing);
    },
  );

  testWidgets('Basic has no publishing route or recipient preview', (
    tester,
  ) async {
    final fake = FakePublishingClient();
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', [
            'games:read',
            'attendance:reply:self',
            'notifications:read',
          ]),
          games: const [],
          online: true,
          publishingClient: fake,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('notification-publishing-entry')),
      findsNothing,
    );
    expect(fake.previews, isEmpty);
  });

  testWidgets('authorized Officer previews count then confirms twice', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = FakePublishingClient();
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person(
              'p',
              'Officer',
              [
                'games:read',
                'attendance:reply:self',
                'notifications:read',
                'attendance:report:read',
                'notifications:publish',
              ],
              accessLevel: AccessLevel.officer),
          games: const [],
          online: true,
          publishingClient: fake,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    final entry = find.byKey(const ValueKey('notification-publishing-entry'));
    await tester.scrollUntilVisible(entry, 100);
    await revealHomeEntry(tester, entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('publishing-title')),
      '集合提醒',
    );
    await tester.enterText(
      find.byKey(const ValueKey('publishing-body')),
      '請準時抵達。',
    );
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('publishing-preview')), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('publishing-preview')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Semantics>(
                find.byKey(const ValueKey('publishing-preview-result')))
            .properties
            .label,
        '預覽收件人 2 人');
    expect(fake.previews.single['audience'], {'type': 'team'});
    expect(find.text('預約通知給 2 人'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(
                find.byKey(const ValueKey('publishing-confirm')))
            .onPressed,
        isNull);
    await tester
        .ensureVisible(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.tap(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.pump();
    final confirm = find.byKey(const ValueKey('publishing-confirm'));
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(fake.confirms, hasLength(1));
    expect(find.text('已預約成功'), findsOneWidget);

    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('publishing-preview')), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('publishing-preview')));
    await tester.pumpAndSettle();
    await tester
        .ensureVisible(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.tap(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.pump();
    final secondConfirm = find.byKey(const ValueKey('publishing-confirm'));
    await tester.ensureVisible(secondConfirm);
    await tester.tap(secondConfirm);
    await tester.pumpAndSettle();
    expect(fake.confirms, hasLength(2));
    expect(fake.confirms[1]['key'], isNot(fake.confirms[0]['key']));
  });

  test('game notification title names date, time and only the opponent', () {
    final local = DateTime(2026, 12, 5, 19, 0);
    expect(
      gameNotificationTitle(
          Game('game_1', local.toUtc(), 120, '球場', '臺大', '虛構猛虎隊')),
      '12/5（六）19:00 vs 虛構猛虎隊',
    );
    expect(
      gameNotificationTitle(
          Game('game_2', local.toUtc(), 120, '球場', '虛構猛虎隊', 'NTUBTOB')),
      '12/5（六）19:00 vs 虛構猛虎隊',
    );
    expect(
      gameNotificationTitle(
          Game('game_3', local.toUtc(), 120, '球場', '虛構甲隊', '虛構乙隊')),
      '12/5（六）19:00 虛構甲隊 vs 虛構乙隊',
    );
  });

  testWidgets('choosing a game locks the title, the body stays free', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = FakePublishingClient();
    final game = Game(
        'game_7', DateTime(2026, 12, 5, 19).toUtc(), 120, '球場', '臺大', '虛構猛虎隊');
    await tester.pumpWidget(MaterialApp(
      home: OfficerNotificationPublishingPage(client: fake, games: [game]),
    ));
    await tester.enterText(
        find.byKey(const ValueKey('publishing-title')), '自訂標題');
    await tester.tap(find.text('賽事成員'));
    await tester.pumpAndSettle();
    expect(find.text('正式球員，加上這場比賽時仍在期限內的客座球員'), findsOneWidget);
    expect(find.byKey(const ValueKey('publishing-title')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('publishing-fixed-title')),
        matching: find.text('12/5（六）19:00 vs 虛構猛虎隊'),
      ),
      findsOneWidget,
    );
    await tester.enterText(
        find.byKey(const ValueKey('publishing-body')), '記得帶手套。');
    await tester.tap(find.byKey(const ValueKey('publishing-preview')));
    await tester.pumpAndSettle();
    expect(fake.previews.single['title'], '12/5（六）19:00 vs 虛構猛虎隊');
    expect(fake.previews.single['body'], '記得帶手套。');
  });

  testWidgets(
      'individual notices pick a teammate by name, most responsive first',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = FakePublishingClient();
    await tester.pumpWidget(MaterialApp(
      home: OfficerNotificationPublishingPage(
        client: fake,
        games: const [],
        recipients: _FakeRecipients([
          const NotificationRecipient(
              personId: 'person_2',
              displayName: '虛構常回',
              observedReplies: 12,
              observedGames: 12,
              responseRate: 100),
          const NotificationRecipient(
              personId: 'person_3',
              displayName: '虛構新人',
              observedReplies: 0,
              observedGames: 0),
        ]),
      ),
    ));
    await tester.tap(find.text('個人'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('publishing-person-id')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('publishing-recipient-picker')));
    await tester.pumpAndSettle();
    expect(find.text('回覆率 100%'), findsOneWidget);
    expect(find.text('尚無紀錄'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('recipient-person_2'))).dy,
      lessThan(tester
          .getTopLeft(find.byKey(const ValueKey('recipient-person_3')))
          .dy),
    );
    await tester.enterText(
        find.byKey(const ValueKey('recipient-search')), '新人');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recipient-person_2')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('recipient-person_3')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
          of: find.byKey(const ValueKey('publishing-recipient-picker')),
          matching: find.text('虛構新人')),
      findsOneWidget,
    );
    await tester.enterText(
        find.byKey(const ValueKey('publishing-title')), '提醒');
    await tester.enterText(
        find.byKey(const ValueKey('publishing-body')), '記得回覆。');
    await tester.tap(find.byKey(const ValueKey('publishing-preview')));
    await tester.pumpAndSettle();
    expect(fake.previews.single['audience'],
        {'type': 'individual', 'person_id': 'person_3'});
  });

  testWidgets('an unreadable teammate list falls back to typing Person ID',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: OfficerNotificationPublishingPage(
        client: FakePublishingClient(),
        games: const [],
        recipients: _FakeRecipients(null),
      ),
    ));
    await tester.tap(find.text('個人'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('publishing-recipient-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('recipient-manual')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('publishing-person-id')), findsOneWidget);
  });

  testWidgets('uncertain publishing retry retains the random intent key', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = FakePublishingClient(confirmFailuresRemaining: 1);
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person(
              'p',
              'Officer',
              [
                'games:read',
                'attendance:reply:self',
                'notifications:read',
                'attendance:report:read',
                'notifications:publish',
              ],
              accessLevel: AccessLevel.officer),
          games: const [],
          online: true,
          publishingClient: fake,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    final entry = find.byKey(const ValueKey('notification-publishing-entry'));
    await tester.scrollUntilVisible(entry, 100);
    await revealHomeEntry(tester, entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('publishing-title')),
      '集合提醒',
    );
    await tester.enterText(
      find.byKey(const ValueKey('publishing-body')),
      '請準時抵達。',
    );
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('publishing-preview')), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('publishing-preview')));
    await tester.pumpAndSettle();
    await tester
        .ensureVisible(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.tap(find.byKey(const ValueKey('publishing-confirmation')));
    await tester.pump();
    final confirm = find.byKey(const ValueKey('publishing-confirm'));
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(fake.confirms, hasLength(2));
    expect(fake.confirms[1]['key'], fake.confirms[0]['key']);
  });

  testWidgets('offline Basic list disables detail and attendance reply', (
    tester,
  ) async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: [Game('g', DateTime.utc(2026), 60, null, 'Home', 'Away')],
          online: false,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    final offline = find.byKey(const ValueKey('offline-read-only'));
    expect(offline, findsOneWidget);
    expect(tester.getSemantics(offline).label, contains('目前離線'));
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('games-refresh')))
          .onPressed,
      isNull,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('game-g')),
      100,
    );
    expect(tester.widget<InkWell>(find.byKey(const ValueKey('game-g'))).onTap,
        isNull);
    expect(
        tester
            .widget<ChoiceChip>(
                find.byKey(const ValueKey('home-option-g-attending')))
            .onSelected,
        isNull);
    expect(find.text('賽事與出席'), findsNothing);
    expect(transport.calls, isEmpty);
  });

  testWidgets('games are copy-safely chronological with readable details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 5000);
    addTearDown(tester.view.resetPhysicalSize);
    final api = await apiFor(QueueTransport(), MemoryStore());
    final games = [
      Game('late', DateTime.utc(2026, 8, 20, 12), 90, '晚場球館', 'H', 'A'),
      Game('early', DateTime.utc(2026, 8, 18, 12), 60, '早場球館', 'H', 'A'),
      Game('same-time', DateTime.utc(2026, 8, 18, 12), null, null, 'H', 'A'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: games,
          online: true,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );

    expect(games.map((game) => game.id), ['late', 'early', 'same-time']);
    final renderedIds = tester
        .widgetList(find.byWidgetPredicate((widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('game-')))
        .map((widget) => (widget.key! as ValueKey<String>).value)
        .toList();
    expect(renderedIds, ['game-early', 'game-same-time', 'game-late']);

    final earlySubtitle = tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('game-early')),
            matching: find.textContaining('早場球館'),
          ),
        )
        .data!;
    expect(earlySubtitle, contains('早場球館'));
    expect(earlySubtitle, contains('60 分鐘'));
    expect(earlySubtitle, isNot(contains('2026-08-18T12:00:00.000Z')));
  });

  testWidgets('online refresh invokes one existing load while pending', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    final gate = Completer<void>();
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async {
            refreshes++;
            await gate.future;
            return true;
          },
        ),
      ),
    );

    final refresh = find.byKey(const ValueKey('games-refresh'));
    await tester.tap(refresh);
    await tester.tap(refresh);
    await tester.pump();
    expect(refreshes, 1);
    expect(tester.widget<IconButton>(refresh).onPressed, isNull);

    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
  });

  testWidgets('online non-empty list pulls to invoke existing refresh once', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: [Game('g', DateTime.utc(2026), 60, null, 'Home', 'Away')],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async {
            refreshes++;
            return true;
          },
        ),
      ),
    );

    final pullRefresh = tester.widget<RefreshIndicator>(
      find.byKey(const ValueKey('games-pull-refresh')),
    );
    expect(pullRefresh.semanticsLabel, '下拉重新整理賽事');
    await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('online empty list remains pull-scrollable', (tester) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async {
            refreshes++;
            return true;
          },
        ),
      ),
    );

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.physics, isA<AlwaysScrollableScrollPhysics>());
    await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('pending pull refresh rejects an overlapping gesture', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    final gate = Completer<void>();
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async {
            refreshes++;
            await gate.future;
            return true;
          },
        ),
      ),
    );

    final list = find.byType(ListView);
    await tester.fling(list, const Offset(0, 300), 1000);
    await tester.pump();
    await tester.fling(list, const Offset(0, 300), 1000);
    await tester.pump();
    expect(refreshes, 1);

    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('offline list exposes no pull refresh or callback', (
    tester,
  ) async {
    final transport = QueueTransport();
    final api = await apiFor(transport, MemoryStore());
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: const [],
          online: false,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async {
            refreshes++;
            return true;
          },
        ),
      ),
    );

    expect(find.byKey(const ValueKey('games-pull-refresh')), findsNothing);
    await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(refreshes, 0);
    expect(transport.calls, isEmpty);
  });

  testWidgets('failed online refresh can be retried', (tester) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async {
            refreshes++;
            if (refreshes == 1) throw StateError('refresh failed');
            return true;
          },
        ),
      ),
    );

    final refresh = find.byKey(const ValueKey('games-refresh'));
    await tester.tap(refresh);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('games-refresh-result')))
          .label,
      contains('重新整理失敗'),
    );

    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(refreshes, 2);
  });

  testWidgets(
    'refresh reports progress and changes sync time only on success',
    (tester) async {
      final api = await apiFor(QueueTransport(), MemoryStore());
      var lastSyncedAt = DateTime.utc(2026, 8, 20, 1, 2);
      var shouldSucceed = false;
      late void Function(void Function()) update;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return BasicGamesView(
                api: api,
                person: const Person('p', 'Basic', ['games:read']),
                games: const [],
                online: true,
                lastSyncedAt: lastSyncedAt,
                onRefresh: () async {
                  await Future<void>.delayed(const Duration(milliseconds: 1));
                  if (!shouldSucceed) return false;
                  update(() => lastSyncedAt = DateTime.utc(2026, 8, 21, 1, 2));
                  return true;
                },
              );
            },
          ),
        ),
      );

      final refresh = find.byKey(const ValueKey('games-refresh'));
      final initialSyncLabel = tester
          .getSemantics(find.byKey(const ValueKey('games-last-sync')))
          .label;
      await tester.tap(refresh);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('games-refresh-progress')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('games-refresh-result')))
            .label,
        contains('重新整理失敗'),
      );
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('games-last-sync')))
            .label,
        initialSyncLabel,
      );

      shouldSucceed = true;
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('games-last-sync')))
            .label,
        isNot(initialSyncLabel),
      );
      expect(
        find.byKey(const ValueKey('games-refresh-result')),
        findsNothing,
      );
    },
  );

  testWidgets('successful pull refresh returns the games list to its top', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    final games = List.generate(
      24,
      (index) => Game(
        'game-$index',
        DateTime.utc(2026, 8, 1).add(Duration(days: index)),
        60,
        '球場',
        'Home',
        'Away',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: games,
          online: true,
          lastSyncedAt: DateTime.utc(2026),
          onRefresh: () async => true,
        ),
      ),
    );

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    scrollable.position.jumpTo(300);
    expect(scrollable.position.pixels, 300);

    final refresh = tester
        .state<RefreshIndicatorState>(
          find.byKey(const ValueKey('games-pull-refresh')),
        )
        .show();
    await tester.pumpAndSettle();
    await refresh;
    expect(scrollable.position.pixels, 0);
  });

  testWidgets('empty games has recognizable read-state semantics', (
    tester,
  ) async {
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: api,
          person: const Person('p', 'Basic', ['games:read']),
          games: const [],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    final empty = find.byKey(const ValueKey('games-empty'));
    expect(empty, findsOneWidget);
    expect(tester.getSemantics(empty).label, contains('目前沒有可顯示的賽事'));
  });

  testWidgets('game detail reads attendance and exposes five reply controls', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未回覆'), findsNothing);
    for (final reply in AttendanceReply.values) {
      expect(find.byKey(ValueKey('reply-${reply.wire}')), findsOneWidget);
    }
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(find.text('已回覆隊員'), findsOneWidget);
    expect(find.text('已回覆'), findsOneWidget);
  });

  testWidgets('list and detail share readable localized game metadata', (
    tester,
  ) async {
    final listApi = await apiFor(QueueTransport(), MemoryStore());
    final game = Game(
      'g',
      DateTime.parse('2026-08-18T12:00:00Z'),
      60,
      '球場',
      'Home',
      'Away',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BasicGamesView(
          api: listApi,
          person: const Person('p', 'Basic', ['games:read']),
          games: [game],
          online: true,
          lastSyncedAt: DateTime.utc(2026),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('game-g')),
      100,
    );
    final listMetadata = tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('game-g')),
            matching: find.textContaining('60 分鐘'),
          ),
        )
        .data;

    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(
          api: await apiFor(transport, MemoryStore()),
          gameId: 'g',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final detailMetadata = tester
        .widget<Text>(find.byKey(const ValueKey('game-detail-metadata')))
        .data;

    expect(listMetadata, '球場・60 分鐘');
    expect(detailMetadata, contains('2026'));
    expect(find.textContaining('球場'), findsWidgets);
    expect(find.text('60 分鐘'), findsOneWidget);
    expect(detailMetadata, isNot(contains('2026-08-18T12:00:00.000Z')));
  });

  testWidgets('game detail omits absent optional metadata', (tester) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson(durationMinutes: null, location: null)),
        ApiResponse(200, attendanceJson()),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(
          api: await apiFor(transport, MemoryStore()),
          gameId: 'g',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final metadata = tester
        .widget<Text>(find.byKey(const ValueKey('game-detail-metadata')))
        .data!;

    expect(metadata, isNot(contains('球場')));
    expect(metadata, isNot(contains('分鐘')));
    expect(metadata, isNot(contains('null')));
    expect(metadata, isNot(contains('2026-08-18T12:00:00.000Z')));
  });

  testWidgets('fresh GET projects every canonical authoritative own reply', (
    tester,
  ) async {
    for (final reply in AttendanceReply.values) {
      final transport = QueueTransport()
        ..responses.addAll([
          ApiResponse(200, gameJson()),
          ApiResponse(200, attendanceJson(ownReply: reply.wire)),
        ]);
      final api = await apiFor(transport, MemoryStore());
      await tester.pumpWidget(
        MaterialApp(
          home: GameDetailPage(
            diagnosticEnabled: true,
            key: ValueKey('detail-${reply.wire}'),
            api: api,
            gameId: 'g',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final projection = find.byKey(
        const ValueKey('debug-authoritative-own-reply-projection'),
      );
      expect(projection, findsOneWidget);
      expect(
        tester.widget<Semantics>(projection).properties.label,
        '偵錯權威出席回覆：${reply.wire}；來源：fresh_server_get',
      );
    }
  });

  testWidgets('fresh GET projects authoritative not-yet-replied as none', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson(ownReply: null)),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(diagnosticEnabled: true, api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();

    final projection = find.byKey(
      const ValueKey('debug-authoritative-own-reply-projection'),
    );
    expect(projection, findsOneWidget);
    expect(
      tester.widget<Semantics>(projection).properties.label,
      '偵錯權威出席回覆：none；來源：fresh_server_get',
    );
  });

  testWidgets('local chip selection does not change authoritative projection', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(diagnosticEnabled: true, api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reply-attending')));
    await tester.pump();
    final projection = find.byKey(
      const ValueKey('debug-authoritative-own-reply-projection'),
    );
    expect(
      tester.widget<Semantics>(projection).properties.label,
      '偵錯權威出席回覆：undecided；來源：fresh_server_get',
    );
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('reply-attending')))
          .selected,
      isFalse,
    );
  });

  testWidgets(
    'successful reply applies authoritative own reply over local selection',
    (tester) async {
      final transport = QueueTransport()
        ..responses.addAll([
          ApiResponse(200, gameJson()),
          ApiResponse(200, attendanceJson()),
          ApiResponse(200, mutationJson()),
          ApiResponse(200, {
            'game_id': 'g',
            'own_reply': 'not_attending',
            'replied': [],
          }),
        ]);
      final api = await apiFor(transport, MemoryStore());
      await tester.pumpWidget(
        MaterialApp(
          home: GameDetailPage(diagnosticEnabled: true, api: api, gameId: 'g'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('reply-attending')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認回覆'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('reply-attending')))
            .selected,
        isFalse,
      );
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('reply-not_attending')),
            )
            .selected,
        isTrue,
      );
      expect(find.byKey(const ValueKey('mutation-uncertain')), findsNothing);
      final projection = find.byKey(
        const ValueKey('debug-authoritative-own-reply-projection'),
      );
      expect(
        tester.widget<Semantics>(projection).properties.label,
        '偵錯權威出席回覆：not_attending；來源：mutation_readback',
      );
    },
  );

  testWidgets('uncertain conflicting reply has recognizable UX', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
        ApiResponse(200, {
          'game_id': 'g',
          'own_reply': 'undecided',
          'replied': [],
        }),
      ]);
    final store = MemoryStore()
      ..values['mutation:install:g'] =
          '{"key":"same-key-value-1234","reply":"attending","uncertain":true}';
    final api = await apiFor(transport, store);
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(diagnosticEnabled: true, api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reply-not_attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    final uncertain = find.byKey(const ValueKey('mutation-uncertain'));
    expect(uncertain, findsOneWidget);
    expect(tester.getSemantics(uncertain).label, contains('回覆結果待確認'));
    expect(
      find.byKey(const ValueKey('debug-authoritative-own-reply-projection')),
      findsNothing,
    );
  });

  testWidgets('PUT Network ambiguity displays uncertain instead of error', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..networkOnPut = true
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
        ApiResponse(200, {'game_id': 'g', 'own_reply': null, 'replied': []}),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(diagnosticEnabled: true, api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reply-attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mutation-uncertain')), findsOneWidget);
    expect(find.byKey(const ValueKey('mutation-error')), findsNothing);
    expect(
      find.byKey(const ValueKey('debug-authoritative-own-reply-projection')),
      findsNothing,
    );
    expect(transport.calls.map((call) => call.$1), [
      'GET',
      'GET',
      'PUT',
      'GET',
    ]);
  });

  testWidgets('mutation pending disables submit then returns ready', (
    tester,
  ) async {
    final gate = Completer<void>();
    final transport = QueueTransport()
      ..mutationGate = gate
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
        ApiResponse(200, mutationJson()),
        ApiResponse(200, attendanceJson()),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(diagnosticEnabled: true, api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reply-attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pump();
    expect(find.text('送出中'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('debug-authoritative-own-reply-projection')),
      findsNothing,
    );
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('reply-attending')))
          .onSelected,
      isNull,
    );
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('送出回覆'), findsNothing);
    expect(
      tester
          .widget<Semantics>(
            find.byKey(
              const ValueKey('debug-authoritative-own-reply-projection'),
            ),
          )
          .properties
          .label,
      '偵錯權威出席回覆：undecided；來源：mutation_readback',
    );
  });

  test('authoritative reply resolver fails closed', () {
    expect(
      DebugAuthoritativeOwnReplyProjection.canonicalReply(
        reply: AttendanceReply.attending,
        detailReady: true,
        freshServerGet: false,
        mutationReadback: false,
      ),
      isNull,
    );
    expect(
      DebugAuthoritativeOwnReplyProjection.canonicalReply(
        reply: AttendanceReply.attending,
        detailReady: true,
        freshServerGet: true,
        mutationReadback: true,
      ),
      isNull,
    );
    expect(
      DebugAuthoritativeOwnReplyProjection.canonicalReply(
        reply: AttendanceReply.attending,
        detailReady: false,
        freshServerGet: true,
        mutationReadback: false,
      ),
      isNull,
    );
    expect(
      DebugAuthoritativeOwnReplyProjection.canonicalReply(
        reply: null,
        detailReady: true,
        freshServerGet: true,
        mutationReadback: false,
      ),
      (
        CanonicalOwnReplyObservation.none,
        AuthoritativeOwnReplySource.freshServerGet,
      ),
    );
    expect(
      DebugAuthoritativeOwnReplyProjection.canonicalReply(
        reply: null,
        detailReady: true,
        freshServerGet: false,
        mutationReadback: false,
      ),
      isNull,
    );
  });

  testWidgets('reply diagnostic gate and output exclude sensitive material', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson(ownReply: 'attending')),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(
          api: api,
          gameId: 'sensitive-game-id',
          diagnosticEnabled: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('debug-authoritative-own-reply-projection')),
      findsNothing,
    );
    expect(
      DebugAuthoritativeOwnReplyProjection.shouldRender(
        debugBuild: false,
        diagnosticEnabled: true,
      ),
      isFalse,
    );
    expect(
      DebugAuthoritativeOwnReplyProjection.shouldRender(
        debugBuild: true,
        diagnosticEnabled: false,
      ),
      isFalse,
    );

    final visibleTransport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson(ownReply: 'attending')),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(
          diagnosticEnabled: true,
          api: await apiFor(visibleTransport, MemoryStore()),
          gameId: 'g',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final projection = find.byKey(
      const ValueKey('debug-authoritative-own-reply-projection'),
    );
    final label = tester.widget<Semantics>(projection).properties.label!;
    for (final prohibited in [
      'sensitive-game-id',
      'p2',
      '已回覆隊員',
      'response_body',
      'same-key-value-1234',
      'access',
      'mutation:install:g',
    ]) {
      expect(label, isNot(contains(prohibited)));
    }
  });

  testWidgets('cache/session projection is bounded and release-gated', (
    tester,
  ) async {
    const aggregate = CacheSessionAggregate(
      sessionPresent: false,
      basicCachePresent: false,
      officerReportCachePresent: false,
      pendingAttendanceIntentPresent: false,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: DebugCacheSessionProjection(aggregate: aggregate),
      ),
    );
    final projection = find.byKey(
      const ValueKey('debug-cache-session-projection'),
    );
    final label = tester.widget<Semantics>(projection).properties.label!;
    expect(label, contains('session absent'));
    expect(label, contains('basic_cache absent'));
    expect(label, contains('officer_report_cache absent'));
    expect(label, contains('pending_attendance_intent absent'));
    for (final prohibited in [
      'refresh:install',
      'cache:v1',
      'officer-report-cache:v1',
      'mutation:install:g',
      'fictional-game',
      'access-token',
    ]) {
      expect(label, isNot(contains(prohibited)));
    }
    expect(
      DebugCacheSessionProjection.shouldRender(
        debugBuild: false,
        diagnosticEnabled: true,
      ),
      isFalse,
    );
    expect(
      DebugCacheSessionProjection.shouldRender(
        debugBuild: true,
        diagnosticEnabled: false,
      ),
      isFalse,
    );
  });

  testWidgets('real composition projects aggregate from physical storage', (
    tester,
  ) async {
    final store = MemoryStore()
      ..values['refresh:install'] = 'not-observed'
      ..values['cache-index:v1:install'] = 'not-output'
      ..values['cache:v1:install:person'] = 'not-observed'
      ..values['officer-report-cache:v1:install:person'] = 'not-observed'
      ..values['mutation:install:game'] = 'not-observed';
    final components = await aggregateComponents(store);
    final aggregate = await CacheSessionAggregateProducer.observe(
      session: components.session,
      basicCache: components.basicCache,
      reportCache: components.reportCache,
      api: components.api,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DebugCacheSessionComposition(
          aggregate: aggregate,
          child: const Text('content'),
        ),
      ),
    );
    final projection = find.byKey(
      const ValueKey('debug-cache-session-projection'),
    );
    expect(projection, findsOneWidget);
    final label = tester.getSemantics(projection).label;
    expect(label, contains('session present'));
    expect(label, contains('basic_cache present'));
    expect(label, contains('officer_report_cache present'));
    expect(label, contains('pending_attendance_intent present'));
    expect(label, isNot(contains('person')));
    expect(label, isNot(contains('game')));
  });

  test('multiple physical pending intents fail closed before logout', () async {
    final store = MemoryStore()
      ..values['refresh:install'] = 'refresh'
      ..values['mutation:install:first'] = 'one'
      ..values['mutation:install:second'] = 'two';
    final components = await aggregateComponents(store);
    expect(
      await CacheSessionAggregateProducer.observe(
        session: components.session,
        basicCache: components.basicCache,
        reportCache: components.reportCache,
        api: components.api,
      ),
      isNull,
    );
  });

  testWidgets(
    'storage failure hides projection and cold logged-out is observable',
    (tester) async {
      final failingComponents = await aggregateComponents(
        ObservationFailingMemoryStore(),
      );
      final failed = await CacheSessionAggregateProducer.observe(
        session: failingComponents.session,
        basicCache: failingComponents.basicCache,
        reportCache: failingComponents.reportCache,
        api: failingComponents.api,
      );
      expect(failed, isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: DebugCacheSessionComposition(
            aggregate: failed,
            child: const AuthStatePanel(state: AuthViewState.logoutPending),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('debug-cache-session-projection')),
        findsNothing,
      );

      final coldComponents = await aggregateComponents(MemoryStore());
      final cold = await CacheSessionAggregateProducer.observe(
        session: coldComponents.session,
        basicCache: coldComponents.basicCache,
        reportCache: coldComponents.reportCache,
        api: coldComponents.api,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DebugCacheSessionComposition(
            aggregate: cold,
            child: const AuthStatePanel(state: AuthViewState.loggedOut),
          ),
        ),
      );
      final projection = find.byKey(
        const ValueKey('debug-cache-session-projection'),
      );
      expect(projection, findsOneWidget);
      expect(tester.getSemantics(projection).label, contains('session absent'));
      expect(
        tester.getSemantics(projection).label,
        contains('pending_attendance_intent absent'),
      );
    },
  );

  test(
    'fresh Basic downgrade physically removes Officer cache evidence',
    () async {
      final store = MemoryStore()..values['refresh:install'] = 'refresh';
      final components = await aggregateComponents(store);
      const previous = Person(
          'same',
          'Officer',
          [
            'attendance:report:read',
          ],
          accessLevel: AccessLevel.officer);
      const current = Person('same', 'Basic', ['games:read']);
      await components.basicCache.save(current, const [], DateTime.utc(2026));
      await components.reportCache.write(
        previous.id,
        DeterministicFakeOfficerReportRepository.fictionalReport,
      );
      await reconcileFreshReportPrincipal(
        cache: components.reportCache,
        previous: previous,
        current: current,
      );

      final aggregate = await CacheSessionAggregateProducer.observe(
        session: components.session,
        basicCache: components.basicCache,
        reportCache: components.reportCache,
        api: components.api,
      );
      expect(aggregate!.sessionPresent, isTrue);
      expect(aggregate.basicCachePresent, isTrue);
      expect(aggregate.officerReportCachePresent, isFalse);
      expect(aggregate.pendingAttendanceIntentPresent, isFalse);
    },
  );

  test(
    'terminal logout purges only current installation and observes absent',
    () async {
      final transport = QueueTransport()
        ..responses.add(const ApiResponse(204, null));
      final store = MemoryStore()..values['installation:v1'] = 'install';
      final components = await aggregateComponents(store, transport: transport);
      await components.session.accept(
        const SessionEnvelope(
          accessToken: 'access',
          refreshToken: 'refresh',
          sessionId: 'session',
          expiresIn: 900,
        ),
      );
      store.values['refresh-attempt:install'] = 'attempt';
      await components.basicCache.save(
        const Person('person', 'Basic', ['games:read']),
        const [],
        DateTime.utc(2026),
      );
      await components.reportCache.write(
        'person',
        DeterministicFakeOfficerReportRepository.fictionalReport,
      );
      store.values['mutation:install:first-game'] = 'intent';
      store.values['mutation:install:second-game'] = 'intent';
      await components.notificationCache.save(
        const Person('person', 'Basic', ['notifications:read']),
        const [],
        DateTime.utc(2026),
      );
      store.values['refresh:other'] = 'keep';
      store.values['refresh-attempt:other'] = 'keep';
      store.values['logout-pending:other'] = 'keep';
      store.values['cache-index:v1:other'] = 'other-person';
      store.values['cache:v1:other:other-person'] = 'keep';
      store.values['officer-report-cache:v1:other:other-person'] = 'keep';
      store.values['mutation:other:game'] = 'keep';
      store.values['notification-cache-index:v1:other'] = 'other-person';
      store.values['notification-cache:v1:other:other-person'] = 'keep';

      expect(
        await CacheSessionAggregateProducer.observe(
          session: components.session,
          basicCache: components.basicCache,
          reportCache: components.reportCache,
          api: components.api,
        ),
        isNull,
      );

      final aggregate = await completeTerminalLogout(
        session: components.session,
        basicCache: components.basicCache,
        notificationCache: components.notificationCache,
        reportCache: components.reportCache,
        api: components.api,
        line: LogoutLine(),
      );
      expect(
        aggregate,
        const CacheSessionAggregate(
          sessionPresent: false,
          basicCachePresent: false,
          officerReportCachePresent: false,
          pendingAttendanceIntentPresent: false,
        ),
      );
      expect(store.values['installation:v1'], 'install');
      expect(
        store.values.keys.where((key) => key.contains(':other')),
        hasLength(9),
      );
    },
  );

  testWidgets('purge failure stays fail closed with no projection', (
    tester,
  ) async {
    final transport = QueueTransport()
      ..responses.add(const ApiResponse(204, null));
    final store = PurgeFailingMemoryStore()
      ..values['mutation:install:game'] = 'intent';
    final components = await aggregateComponents(store, transport: transport);
    await components.session.accept(
      const SessionEnvelope(
        accessToken: 'access',
        refreshToken: 'refresh',
        sessionId: 'session',
        expiresIn: 900,
      ),
    );

    final aggregate = await completeTerminalLogout(
      session: components.session,
      basicCache: components.basicCache,
      notificationCache: components.notificationCache,
      reportCache: components.reportCache,
      api: components.api,
      line: LogoutLine(),
    );
    expect(aggregate, isNull);
    expect(store.values['logout-pending:install'], 'true');
    await tester.pumpWidget(
      MaterialApp(
        home: DebugCacheSessionComposition(
          aggregate: aggregate,
          child: const AuthStatePanel(state: AuthViewState.logoutPending),
        ),
      ),
    );
    expect(find.text('請使用 LINE 登入'), findsNothing);
    expect(
      find.byKey(const ValueKey('debug-cache-session-projection')),
      findsNothing,
    );
  });

  test('release gate cannot render a real aggregate when injected true', () {
    expect(
      DebugCacheSessionComposition.shouldRender(
        debugBuild: false,
        diagnosticEnabled: true,
        aggregatePresent: true,
      ),
      isFalse,
    );
  });

  testWidgets('canonical mutation error has fail-closed UX', (tester) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
        ApiResponse(409, errorJson('idempotency_conflict')),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        home: GameDetailPage(api: api, gameId: 'g'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reply-attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    final error = find.byKey(const ValueKey('mutation-error'));
    expect(error, findsOneWidget);
    expect(tester.getSemantics(error).label, contains('出席回覆失敗'));
  });

  List<Game> actionGames(int count) => List.generate(
        count,
        (index) => Game(
          'action-$index',
          DateTime.utc(2026, 9, 1 + index),
          60,
          '場地 $index',
          '主隊 $index',
          '客隊 $index',
        ),
      );

  test('member action selects next five and defines pending truthfully',
      () async {
    final games = actionGames(7);
    final replies = <String, AttendanceReply?>{
      'action-0': null,
      'action-1': AttendanceReply.undecided,
      'action-2': AttendanceReply.attending,
      'action-3': AttendanceReply.notAttending,
      'action-4': AttendanceReply.arrivingLate,
    };
    final controller = MemberActionController(
      (id) async => AttendanceSnapshot(id, replies[id], const []),
      clock: () => DateTime.utc(2026, 8, 23),
    );
    await controller.load(principalScope: 'A', games: games, online: true);

    expect(controller.window.map((game) => game.id),
        ['action-0', 'action-1', 'action-2', 'action-3', 'action-4']);
    expect(controller.pending.map((game) => game.id), ['action-0', 'action-1']);
    expect(controller.nearestAction!.id, 'action-0');
    expect(controller.state, MemberActionState.actionable);
    expect(controller.message(online: true), contains('還有出席回覆等你確認'));
  });

  test('member action bounds concurrency and deduplicates in-flight reads',
      () async {
    final gates = <String, Completer<void>>{};
    final calls = <String, int>{};
    var active = 0;
    var maximumActive = 0;
    final controller = MemberActionController((id) async {
      calls[id] = (calls[id] ?? 0) + 1;
      active++;
      maximumActive = maximumActive < active ? active : maximumActive;
      final gate = gates.putIfAbsent(id, Completer<void>.new);
      await gate.future;
      active--;
      return AttendanceSnapshot(id, AttendanceReply.attending, const []);
    }, clock: () => DateTime.utc(2026, 8, 23));
    final games = actionGames(7);
    final first =
        controller.load(principalScope: 'A', games: games, online: true);
    final duplicate =
        controller.load(principalScope: 'A', games: games, online: true);
    await Future<void>.delayed(Duration.zero);
    expect(active, 3);
    for (final id in ['action-0', 'action-1', 'action-2']) {
      gates[id]!.complete();
    }
    await Future<void>.delayed(Duration.zero);
    for (final id in ['action-3', 'action-4']) {
      gates[id]!.complete();
    }
    await Future.wait([first, duplicate]);
    expect(maximumActive, 3);
    expect(calls.values, everyElement(1));
    expect(calls, hasLength(5));
  });

  test('offline unknown is not inferred pending and performs zero reads',
      () async {
    var reads = 0;
    final controller = MemberActionController((id) async {
      reads++;
      return AttendanceSnapshot(id, null, const []);
    }, clock: () => DateTime.utc(2026, 8, 23));
    await controller.load(
      principalScope: 'A',
      games: const [],
      online: false,
    );
    controller.remember('action-0', AttendanceReply.attending);
    await controller.load(
      principalScope: 'A',
      games: actionGames(3),
      online: false,
    );
    expect(reads, 0);
    expect(controller.pending, isEmpty);
    expect(controller.unknown, hasLength(2));
    expect(controller.state, MemberActionState.partialUnknown);
    expect(controller.message(online: false), contains('回覆尚待確認'));
  });

  test('member action principal switch clears same-game observations offline',
      () async {
    var reads = 0;
    final games = actionGames(1);
    final controller = MemberActionController((id) async {
      reads++;
      return AttendanceSnapshot(id, AttendanceReply.undecided, const []);
    }, clock: () => DateTime.utc(2026, 8, 23));
    await controller.load(principalScope: 'A', games: games, online: true);
    expect(controller.pending.single.id, 'action-0');

    await controller.load(principalScope: 'B', games: games, online: false);
    expect(reads, 1);
    expect(controller.pending, isEmpty);
    expect(controller.unknown.single.id, 'action-0');
    expect(controller.state, MemberActionState.partialUnknown);
  });

  test(
      'member action ignores stale online completion after offline window switch',
      () async {
    final gate = Completer<void>();
    var reads = 0;
    final controller = MemberActionController((id) async {
      reads++;
      await gate.future;
      return AttendanceSnapshot(id, AttendanceReply.undecided, const []);
    }, clock: () => DateTime.utc(2026, 8, 23));
    final oldLoad = controller.load(
      principalScope: 'A',
      games: actionGames(1),
      online: true,
    );
    await Future<void>.delayed(Duration.zero);
    final newWindow = [
      Game(
        'new-game',
        DateTime.utc(2026, 10, 1),
        60,
        '新場地',
        '新主隊',
        '新客隊',
      ),
    ];
    await controller.load(
      principalScope: 'A',
      games: newWindow,
      online: false,
    );
    gate.complete();
    await oldLoad;

    expect(reads, 1);
    expect(controller.window.single.id, 'new-game');
    expect(controller.pending, isEmpty);
    expect(controller.unknown.single.id, 'new-game');
    expect(controller.state, MemberActionState.partialUnknown);
  });

  testWidgets('action dashboard opens a reply dialog and allows canceling',
      (tester) async {
    final games = actionGames(2);
    final reads = <String>[];
    final controller = MemberActionController((id) async {
      reads.add(id);
      return AttendanceSnapshot(
        id,
        id == 'action-0' && reads.where((value) => value == id).length == 1
            ? AttendanceReply.undecided
            : AttendanceReply.attending,
        const [],
      );
    }, clock: () => DateTime.utc(2026, 8, 23));
    await controller.load(principalScope: 'A', games: games, online: true);
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MemberActionHome(
          api: api,
          principalScope: 'A',
          games: games,
          online: true,
          controller: controller,
          onOpenGame: (_) async {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('action-home-actionable')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('action-home-open-nearest')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-reply-sheet')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(reads.where((id) => id == 'action-0'), hasLength(1));
    expect(reads.where((id) => id == 'action-1'), hasLength(1));
    expect(
        find.byKey(const ValueKey('action-home-actionable')), findsOneWidget);
    expect(find.text('其他待回覆'), findsOneWidget);
    expect(find.text('全部賽程'), findsNothing);
  });

  testWidgets('action dashboard renders loading before observations settle',
      (tester) async {
    final gate = Completer<void>();
    final controller = MemberActionController((id) async {
      await gate.future;
      return AttendanceSnapshot(id, AttendanceReply.attending, const []);
    }, clock: () => DateTime.utc(2026, 8, 23));
    final api = await apiFor(QueueTransport(), MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MemberActionHome(
          api: api,
          principalScope: 'A',
          games: actionGames(1),
          online: true,
          controller: controller,
          onOpenGame: (_) async {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('action-home-loading')), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('action-home-resolved')), findsOneWidget);
  });

  test('member action distinguishes empty resolved partial and error states',
      () async {
    final empty = MemberActionController(
      (id) async => AttendanceSnapshot(id, null, const []),
      clock: () => DateTime.utc(2026, 8, 23),
    );
    await empty.load(principalScope: 'A', games: const [], online: true);
    expect(empty.state, MemberActionState.empty);

    final resolved = MemberActionController(
      (id) async => AttendanceSnapshot(id, AttendanceReply.attending, const []),
      clock: () => DateTime.utc(2026, 8, 23),
    );
    await resolved.load(
      principalScope: 'A',
      games: actionGames(1),
      online: true,
    );
    expect(resolved.state, MemberActionState.resolved);

    final failed = MemberActionController(
      (id) async => throw const NetworkException(),
      clock: () => DateTime.utc(2026, 8, 23),
    );
    await failed.load(
      principalScope: 'A',
      games: actionGames(1),
      online: true,
    );
    expect(failed.state, MemberActionState.retryableError);
  });

  for (final entry in <String?, String>{
    null: '尚未回覆❓',
    'undecided': '未定🤔',
    'attending': '能到⭕',
    'not_attending': '不到❌',
    'arriving_late': '晚到😅',
    'leaving_early': '早走👋',
  }.entries) {
    testWidgets('next game displays Chinese status for ${entry.key}',
        (tester) async {
      final transport = QueueTransport()
        ..responses.add(ApiResponse(200, attendanceJson(ownReply: entry.key)));
      final api = await apiFor(transport, MemoryStore());
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NextAuthorizedGameCard(
            api: api,
            game: Game('g', DateTime.utc(2026, 9, 12), 120, '球場', '主隊', '客隊'),
            online: true,
            onOpen: () {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsOneWidget);
      expect(find.byKey(const ValueKey('next-game-date')), findsOneWidget);
      expect(transport.calls, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('next game failed read is unknown rather than unanswered',
      (tester) async {
    final transport = QueueTransport()
      ..responses.add(ApiResponse(503, errorJson('SERVICE_UNAVAILABLE')));
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NextAuthorizedGameCard(
          api: api,
          game: Game('g', DateTime.utc(2026, 9, 12), 120, null, null, null),
          online: true,
          onOpen: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('暫時無法確認'), findsOneWidget);
    expect(find.text('尚未回覆'), findsNothing);
    expect(transport.calls, hasLength(1));
  });

  testWidgets('loading reply badge is as tall as the loaded one',
      (tester) async {
    final gate = Completer<void>();
    final transport = QueueTransport()
      ..getGate = gate
      ..responses.add(ApiResponse(200, attendanceJson(ownReply: 'attending')));
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NextAuthorizedGameCard(
          api: api,
          game: Game('g', DateTime.utc(2026, 9, 12), 120, '球場', '主隊', '客隊'),
          online: true,
          onOpen: () {},
        ),
      ),
    ));
    await tester.pump();
    final loading = tester.getSize(find.ancestor(
        of: find.text('正在確認出席'), matching: find.byType(AppStatusBadge)));
    gate.complete();
    await tester.pumpAndSettle();
    final loaded = tester.getSize(find.ancestor(
        of: find.text('能到⭕'), matching: find.byType(AppStatusBadge)));
    expect(loading.height, loaded.height);
  });

  testWidgets('home reply sheet closes once stored, before the slow re-read',
      (tester) async {
    final reread = Completer<void>();
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, attendanceJson(ownReply: null)),
        ApiResponse(200, mutationJson()),
        ApiResponse(200, attendanceJson(ownReply: 'attending')),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: NextAuthorizedGameCard(
            api: api,
            game: Game('g', DateTime.utc(2026, 9, 12), 120, '球場', '主隊', '客隊'),
            online: true,
            hero: true,
            onOpen: () {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-option-g-attending')));
    await tester.pumpAndSettle();
    transport.getGate = reread;
    await tester.tap(find.byKey(const ValueKey('home-reply-confirm')));
    await tester.pumpAndSettle();

    // The PUT is done but the re-read is still waiting: the sheet is gone and
    // the card already shows the stored reply rather than a loading badge.
    expect(transport.calls.last.$1, 'GET');
    expect(find.byKey(const ValueKey('home-reply-sheet')), findsNothing);
    expect(find.text('正在確認出席'), findsNothing);
    final badge = find.descendant(
        of: find.byKey(const ValueKey('home-reply-g')),
        matching: find.text('能到⭕'));
    expect(badge, findsOneWidget);

    reread.complete();
    await tester.pumpAndSettle();
    expect(badge, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home reply sheet spins until the slow save is shown on the card',
      (tester) async {
    final gate = Completer<void>();
    final transport = QueueTransport()
      ..mutationGate = gate
      ..responses.addAll([
        ApiResponse(200, attendanceJson(ownReply: null)),
        ApiResponse(200, mutationJson()),
        ApiResponse(200, attendanceJson(ownReply: 'attending')),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.dark),
      home: Scaffold(
        body: SingleChildScrollView(
          child: NextAuthorizedGameCard(
            api: api,
            game: Game('g', DateTime.utc(2026, 9, 12), 120, '球場', '主隊', '客隊'),
            online: true,
            hero: true,
            onOpen: () {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-option-g-attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-reply-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // While the server is slow the sheet stays open with a spinner, and the
    // card's reply block says it is updating.
    expect(find.byKey(const ValueKey('home-reply-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-reply-saving')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-reply-updating-g')), findsOneWidget);
    expect(find.text('更新中'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(
                find.byKey(const ValueKey('home-reply-confirm')))
            .onPressed,
        isNull);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-reply-sheet')), findsNothing);
    expect(find.byKey(const ValueKey('home-reply-updating-g')), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('home-reply-g')),
            matching: find.text('能到⭕')),
        findsOneWidget);

    // On the navy card the chosen option is a light fill in the same colour
    // family (no accent colour), so it stands out in the dark theme too.
    final chip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('home-option-g-attending')));
    expect(chip.selected, isTrue);
    expect(chip.color!.resolve({WidgetState.selected}), Colors.white);
    expect(chip.labelStyle!.color, appBrandNavy);
    expect(transport.calls.where((call) => call.$1 == 'PUT'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail keeps confirmed Chinese status separate from draft',
      (tester) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson()),
        ApiResponse(200, mutationJson()),
        ApiResponse(200, attendanceJson(ownReply: 'attending')),
      ]);
    final api = await apiFor(transport, MemoryStore());
    await tester.pumpWidget(MaterialApp(
      home: GameDetailPage(api: api, gameId: 'g'),
    ));
    await tester.pumpAndSettle();
    final status = find.byKey(const ValueKey('game-own-reply-status'));
    expect(tester.widget<AppStatusBadge>(status).label, '未定🤔');
    expect(find.textContaining('fresh_server_get'), findsNothing);
    expect(find.textContaining('undecided'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reply-attending')));
    await tester.pump();
    expect(tester.widget<AppStatusBadge>(status).label, '未定🤔');
    await tester.pumpAndSettle();
    expect(find.text('這次選擇：能到⭕'), findsOneWidget);
    expect(transport.calls.where((call) => call.$1 == 'PUT'), isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.widget<AppStatusBadge>(status).label, '未定🤔');
    await tester.tap(find.byKey(const ValueKey('reply-attending')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    expect(tester.widget<AppStatusBadge>(status).label, '能到⭕');
    expect(find.byKey(const ValueKey('game-reply-draft')), findsNothing);
    expect(transport.calls.where((call) => call.$1 == 'PUT'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unanswered detail requires an explicit selection before submit',
      (tester) async {
    final transport = QueueTransport()
      ..responses.addAll([
        ApiResponse(200, gameJson()),
        ApiResponse(200, attendanceJson(ownReply: null)),
      ]);
    await tester.pumpWidget(MaterialApp(
      home: GameDetailPage(
          api: await apiFor(transport, MemoryStore()), gameId: 'g'),
    ));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<AppStatusBadge>(
                find.byKey(const ValueKey('game-own-reply-status')))
            .label,
        '尚未回覆❓');
    expect(find.byKey(const ValueKey('game-submit-reply')), findsNothing);
    expect(transport.calls.where((call) => call.$1 == 'PUT'), isEmpty);
  });
}
