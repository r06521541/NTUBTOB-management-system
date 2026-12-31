import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/app_theme.dart';
import 'package:ntubtob_portal/attendance_pause.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/notification_preference.dart';
import 'package:ntubtob_portal/push_permission.dart';

/// Answers by path, so reads the home screen repeats never run out.
class _Backend implements ApiTransport {
  final calls = <(String, String, Map<String, dynamic>?)>[];
  String? ownReply;
  bool appFirst = false, shouldAsk = true, preferenceDown = false;
  bool paused = false, pauseDown = false;

  Iterable<Object?> get choices => calls
      .where((call) =>
          call.$1 == 'PUT' && call.$2 == '/me/notification-preference')
      .map((call) => call.$3!['choice']);

  int get preferenceReads => calls
      .where((call) =>
          call.$1 == 'GET' && call.$2 == '/me/notification-preference')
      .length;

  @override
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Map<String, dynamic>? body,
  }) async {
    calls.add((method, path, body));
    if (path == '/me/attendance-pause') {
      if (pauseDown) return const ApiResponse(503, null);
      if (method == 'PUT') paused = body!['paused'] as bool;
      return ApiResponse(200, {'paused': paused});
    }
    if (path == '/me/notification-preference') {
      if (preferenceDown) return const ApiResponse(503, null);
      if (method == 'PUT') {
        appFirst = body!['choice'] == 'app_first';
        shouldAsk = false;
      }
      return ApiResponse(200, {
        'app_first': appFirst,
        'app_reachable': true,
        'should_ask': shouldAsk && !appFirst,
      });
    }
    if (method == 'PUT') {
      ownReply = body!['reply'] as String;
      return ApiResponse(200, {
        'game_id': 'g',
        'reply': ownReply,
        'changed': true,
        'updated_at': '2026-08-18T12:00:00Z',
        'notification': {'status': 'not_required', 'code': null},
        'idempotent_replay': false,
      });
    }
    if (path == '/games/g') {
      return const ApiResponse(200, {
        'id': 'g',
        'start_at': '2026-09-12T00:00:00Z',
        'duration_minutes': 120,
        'location': '球場',
        'home_team': '主隊',
        'away_team': '客隊',
      });
    }
    return ApiResponse(
        200, {'game_id': 'g', 'own_reply': ownReply, 'replied': <Object>[]});
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Backend backend, {
  PushPermissionStatus permission = PushPermissionStatus.granted,
  Future<void> Function()? onEnablePush,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = MemoryStore();
  final session = SessionController(backend, store, 'install', SecureIds());
  await session.accept(const SessionEnvelope(
    accessToken: 'access',
    refreshToken: 'refresh-token-with-at-least-32-characters',
    sessionId: 's',
    expiresIn: 900,
  ));
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(Brightness.light),
    home: Scaffold(
        body: BasicGamesView(
      api: BasicApi(session, store, 'install', SecureIds()),
      person: const Person('p', '虛構隊友', []),
      games: [Game('g', DateTime.utc(2026, 9, 12), 120, '球場', '主隊', '客隊')],
      online: true,
      lastSyncedAt: DateTime.utc(2026, 9, 1),
      memberActionClock: () => DateTime.utc(2026, 9, 1),
      pushPermission: permission,
      onEnablePush: onEnablePush ?? () async {},
      notificationPreference: SessionNotificationPreferenceClient(session),
      attendancePause: SessionAttendancePauseClient(session),
    )),
  ));
  await tester.pumpAndSettle();
}

Future<void> _reply(WidgetTester tester, String option) async {
  final chip = find.byKey(ValueKey('home-option-g-$option'));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('home-reply-confirm')));
  await tester.pumpAndSettle();
}

Future<void> _openAccount(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('home-tab-account')));
  await tester.pumpAndSettle();
}

final _question = find.byKey(const ValueKey('app-first-question'));
final _entry = find.byKey(const ValueKey('app-first-entry'));
final _switch = find.byKey(const ValueKey('app-first-switch'));

void main() {
  testWidgets('a stored reply asks once and saves the yes', (tester) async {
    final backend = _Backend();
    await _pump(tester, backend);
    expect(backend.preferenceReads, 0);
    await _reply(tester, 'attending');

    expect(find.byKey(const ValueKey('home-reply-sheet')), findsNothing);
    expect(_question, findsOneWidget);
    expect(find.text('以後比賽邀請，用 App 通知你就好？'), findsOneWidget);
    expect(find.textContaining('比賽取消等重要消息，LINE 還是會發。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-first-yes')));
    await tester.pumpAndSettle();
    expect(backend.ownReply, 'attending');
    expect(backend.choices, ['app_first']);
    expect(find.textContaining('設定好了'), findsOneWidget);

    await _reply(tester, 'not_attending');
    expect(_question, findsNothing);
    expect(backend.choices, ['app_first']);
  });

  testWidgets('declining is recorded quietly', (tester) async {
    final backend = _Backend();
    await _pump(tester, backend);
    await _reply(tester, 'attending');
    await tester.tap(find.byKey(const ValueKey('app-first-later')));
    await tester.pumpAndSettle();
    expect(backend.choices, ['later']);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('replying on the game page asks too', (tester) async {
    final backend = _Backend();
    await _pump(tester, backend);
    await tester.tap(find.byKey(const ValueKey('game-g')));
    await tester.pumpAndSettle();
    expect(find.byType(GameDetailPage), findsOneWidget);
    final option = find.byKey(const ValueKey('reply-attending'));
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認回覆'));
    await tester.pumpAndSettle();
    expect(backend.ownReply, 'attending');
    expect(_question, findsOneWidget);
  });

  testWidgets('nobody is asked with notifications off or when not due',
      (tester) async {
    final off = _Backend();
    await _pump(tester, off, permission: PushPermissionStatus.denied);
    await _reply(tester, 'attending');
    expect(_question, findsNothing);
    expect(off.preferenceReads, 0);

    await tester.pumpWidget(const SizedBox());
    final answered = _Backend()..shouldAsk = false;
    await _pump(tester, answered);
    await _reply(tester, 'attending');
    expect(_question, findsNothing);
    expect(answered.choices, isEmpty);
  });

  testWidgets('a backend without the preference changes nothing',
      (tester) async {
    final backend = _Backend()..preferenceDown = true;
    await _pump(tester, backend);
    await _reply(tester, 'attending');
    expect(backend.ownReply, 'attending');
    expect(_question, findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    await _openAccount(tester);
    expect(_entry, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the account switch turns it on and off', (tester) async {
    final backend = _Backend();
    await _pump(tester, backend);
    await _openAccount(tester);
    expect(_entry, findsOneWidget);
    expect(tester.widget<Switch>(_switch).value, isFalse);
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(_switch).value, isTrue);
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(_switch).value, isFalse);
    expect(backend.choices, ['app_first', 'line']);

    backend.preferenceDown = true;
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(_switch).value, isFalse);
    expect(find.text('暫時沒辦法儲存，請稍後再試。'), findsOneWidget);
  });

  testWidgets('attendance reminders are paused and resumed from 我的',
      (tester) async {
    final backend = _Backend();
    // Pausing also matters to people without push, so no permission is needed.
    await _pump(tester, backend, permission: PushPermissionStatus.denied);
    await _openAccount(tester);
    final pause = find.byKey(const ValueKey('attendance-pause-switch'));
    await tester.ensureVisible(pause);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(pause).value, isFalse);
    await tester.tap(pause);
    await tester.pumpAndSettle();
    expect(backend.paused, isTrue);
    expect(tester.widget<Switch>(pause).value, isTrue);
    expect(find.textContaining('已暫停'), findsOneWidget);

    backend.pauseDown = true;
    await tester.tap(pause);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(pause).value, isTrue);
    expect(find.text('暫時沒辦法儲存，請稍後再試。'), findsOneWidget);

    backend.pauseDown = false;
    await tester.tap(pause);
    await tester.pumpAndSettle();
    expect(backend.paused, isFalse);
  });

  testWidgets('a backend without the pause shows no switch', (tester) async {
    await _pump(tester, _Backend()..pauseDown = true);
    await _openAccount(tester);
    expect(find.byKey(const ValueKey('attendance-pause-entry')), findsNothing);
  });

  testWidgets('the switch needs notifications on first', (tester) async {
    var enabled = 0;
    await _pump(tester, _Backend(),
        permission: PushPermissionStatus.notDetermined,
        onEnablePush: () async => enabled++);
    await _openAccount(tester);
    expect(find.text('要先開啟通知，才能以 App 為主。'), findsOneWidget);
    expect(tester.widget<Switch>(_switch).onChanged, isNull);
    await tester.tap(find.byKey(const ValueKey('app-first-enable-push')));
    expect(enabled, 1);
  });
}
