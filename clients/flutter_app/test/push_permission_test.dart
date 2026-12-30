import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/app_theme.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/local_preferences.dart';
import 'package:ntubtob_portal/push_permission.dart';

const _envelope = SessionEnvelope(
  accessToken: 'fictional-access',
  refreshToken: 'fictional-refresh-token-with-at-least-32-characters',
  sessionId: 'fictional-session',
  expiresIn: 900,
);

Future<(SessionController, List<http.Request>)> _session(
    http.Response Function(http.Request request) respond) async {
  final requests = <http.Request>[];
  final client = MockClient((request) async {
    requests.add(request);
    return respond(request);
  });
  addTearDown(client.close);
  final session = SessionController(
    HttpApiTransport(Uri.parse('https://example.invalid'), client),
    MemoryStore(),
    'fixture-installation-0001',
    SecureIds(),
  );
  await session.accept(_envelope);
  return (session, requests);
}

class _OverviewClient implements PushPermissionOverviewClient {
  _OverviewClient(this.results);
  final List<Object> results;
  int loads = 0;

  @override
  Future<PushPermissionOverview> load() async {
    final result = results[loads++];
    if (result is PushPermissionOverview) return result;
    throw result;
  }
}

Widget _host(Widget child) => MaterialApp(
      theme: appTheme(Brightness.light),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('status wire names match the backend contract', () {
    expect(PushPermissionStatus.values.map((status) => status.wire), [
      'granted',
      'denied',
      'not_determined',
      'unsupported',
    ]);
    expect(PushPermissionStatus.denied.needsAttention, isTrue);
    expect(PushPermissionStatus.notDetermined.needsAttention, isTrue);
    expect(PushPermissionStatus.granted.needsAttention, isFalse);
    expect(PushPermissionStatus.unsupported.needsAttention, isFalse);
  });

  test('iOS probe maps channel answers and survives a missing bridge',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? answer = 'denied';
    final calls = <String>[];
    messenger.setMockMethodCallHandler(MethodChannelPushPermissionProbe.channel,
        (call) async {
      calls.add(call.method);
      if (answer == null) throw PlatformException(code: 'missing');
      return answer;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(
        MethodChannelPushPermissionProbe.channel, null));
    const probe = MethodChannelPushPermissionProbe();

    expect(await probe.status(), PushPermissionStatus.denied);
    answer = 'not_determined';
    expect(await probe.status(), PushPermissionStatus.notDetermined);
    answer = 'granted';
    expect(await probe.status(), PushPermissionStatus.granted);
    answer = null;
    expect(await probe.status(), isNull);
    await probe.openSystemSettings();
    expect(calls.last, 'openSettings');
  });

  test('reporter sends every report and swallows failures', () async {
    var status = 503;
    final (session, requests) = await _session((request) => http.Response(
        status == 200 ? jsonEncode({'status': 'denied'}) : '{}', status));
    final reporter = PushPermissionReporter(platform: 'ios');

    await reporter.report(session, PushPermissionStatus.denied);
    status = 200;
    await reporter.report(session, PushPermissionStatus.denied);
    await reporter.report(session, PushPermissionStatus.granted);

    // Each resume refreshes when this phone was last active.
    expect(requests, hasLength(3));
    expect(requests.first.method, 'PUT');
    expect(
        requests.first.url.path, endsWith('/devices/current/push-permission'));
    expect(jsonDecode(requests[1].body), {
      'installation_id': 'fixture-installation-0001',
      'platform': 'ios',
      'status': 'denied',
    });
    expect(jsonDecode(requests[2].body)['status'], 'granted');
  });

  test('overview client parses players and rejects unknown statuses', () async {
    final (session, requests) = await _session((request) {
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'generated_at': '2037-01-02T03:04:00+00:00',
            'counts': {},
            'app_first': {'chosen': 3, 'reachable': 2},
            'players': [
              {
                'person_id': 'person_7',
                'display_name': '虛構甲',
                'status': 'denied',
                'last_reported_at': '2037-01-01T00:00:00+00:00',
              },
              {
                'person_id': 'person_8',
                'display_name': '虛構乙',
                'status': 'unreported',
                'last_reported_at': null,
              },
            ],
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final overview = await SessionPushPermissionOverviewClient(session).load();
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, endsWith('/officer/push-permissions'));
    expect(overview.players.map((player) => player.status),
        [PushReachability.denied, PushReachability.unreported]);
    expect(overview.players.first.lastReportedAt, isNotNull);
    expect(overview.count(PushReachability.denied), 1);
    expect((overview.appFirstChosen, overview.appFirstReachable), (3, 2));
    expect(
      () => PushPermissionOverview.fromJson({
        'players': [
          {'person_id': 'person_9', 'display_name': 'x', 'status': 'maybe'}
        ]
      }),
      throwsA(isA<ContractException>()),
    );
  });

  testWidgets('banner explains, folds to one line and never disappears',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(PushPermissionBanner(
      status: PushPermissionStatus.notDetermined,
      onEnable: () => taps++,
    )));
    expect(find.text('開啟通知，比賽與集合不漏接'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('push-permission-enable')));
    expect(taps, 1);

    await tester.tap(find.byKey(const ValueKey('push-permission-fold')));
    await tester.pump();
    expect(find.text('通知未開啟'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('push-permission-enable')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('push-permission-unfold')));
    await tester.pump();
    expect(find.text('開啟通知，比賽與集合不漏接'), findsOneWidget);
  });

  testWidgets('denied banner sends the person to Settings', (tester) async {
    await tester.pumpWidget(_host(PushPermissionBanner(
      status: PushPermissionStatus.denied,
      onEnable: () {},
    )));
    expect(find.text('通知已關閉，比賽異動會漏接'), findsOneWidget);
    expect(find.text('到設定開啟'), findsOneWidget);
  });

  testWidgets('startup prompt can be dismissed or accepted', (tester) async {
    final answers = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(await showPushPermissionPrompt(
              context, PushPermissionStatus.notDetermined)),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('開啟通知，別錯過下一場'), findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('push-permission-prompt-later')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('push-permission-prompt-enable')));
    await tester.pumpAndSettle();
    expect(answers, [false, true]);
  });

  testWidgets('officer overview lists who to follow up and can retry',
      (tester) async {
    final client = _OverviewClient([
      const ContractException('offline'),
      const PushPermissionOverview([
        PushPermissionPlayer(
            personId: 'person_1',
            displayName: '虛構甲',
            status: PushReachability.denied),
        PushPermissionPlayer(
            personId: 'person_2',
            displayName: '虛構乙',
            status: PushReachability.unsupported),
        PushPermissionPlayer(
            personId: 'person_3',
            displayName: '虛構丙',
            status: PushReachability.granted),
      ], appFirstChosen: 2, appFirstReachable: 1),
    ]);
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: PushPermissionOverviewPage(client: client),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('push-permission-overview-error')),
        findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('push-permission-overview-retry')));
    await tester.pumpAndSettle();
    expect(find.text('1 人收不到推播'), findsOneWidget);
    expect(find.text('比賽邀請以 App 為主：2 人（目前收得到推播 1 人）'), findsOneWidget);
    expect(find.text('已關閉 1'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('push-permission-person_1')),
        matching: find.text('已關閉'),
      ),
      findsOneWidget,
    );
    expect(find.text('裝置不支援推播'), findsOneWidget);
    expect(client.loads, 2);
  });

  testWidgets('onboarding explains notifications before sign-in',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: OnboardingPage(onComplete: () async {}),
    ));
    await tester.tap(find.byKey(const ValueKey('next-onboarding')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('next-onboarding')));
    await tester.pumpAndSettle();
    expect(find.text('開啟通知，不漏接'), findsOneWidget);
    // Explaining only: the system prompt waits for a tap after sign-in.
    expect(find.textContaining('登入後會詢問一次'), findsOneWidget);
  });
}
