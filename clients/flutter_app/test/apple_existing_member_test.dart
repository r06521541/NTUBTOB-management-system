import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/local_preferences.dart';
import 'package:ntubtob_portal/pending_review.dart';

const _appleChannel =
    MethodChannel('tw.org.ntubtob.portal/apple_authorization');
const _appleToken = 'fake.apple.token';

class _FakeLine implements LineLoginPort {
  int logins = 0;
  bool cancels = false;
  @override
  Future<String> login(String nonce) async {
    logins++;
    if (cancels) throw PlatformException(code: 'CANCEL');
    return 'obvious-fake-line-token';
  }

  @override
  Future<void> logout() async {}
}

class _Server {
  int proofStatus = 201;
  final posts = <(String, Map<String, dynamic>)>[];

  List<Map<String, dynamic>> bodies(String suffix) => [
        for (final (path, body) in posts)
          if (path.endsWith(suffix)) body
      ];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'POST') {
      posts.add((path, jsonDecode(request.body) as Map<String, dynamic>));
    }
    final (int, Object) reply = switch (path.split('/api/v1').last) {
      '/auth/apple/exchange' => (
          202,
          {
            'review_credential': 'fictional-review',
            'expires_in': 600,
            'status': 'pending',
          }
        ),
      '/auth/line/review' => (200, {'status': 'pending', 'messages': []}),
      '/auth/identity-link/candidates/apple' => (
          201,
          {'candidate_credential': 'fake-candidate', 'expires_in': 300}
        ),
      '/auth/identity-link/proofs/line' when proofStatus == 201 => (
          201,
          {
            'proof_credential': 'fake-proof',
            'person': {'display_name': '虛構老隊友'},
            'expires_in': 300,
          }
        ),
      '/auth/identity-link/proofs/line' => (proofStatus, {}),
      '/auth/identity-link/confirm' => (
          200,
          {
            'status': 'linked',
            'session': {
              'access_token': 'fictional-access',
              'refresh_token': 'fictional-refresh-token-with-at-least-32-chars',
              'session_id': 'fictional-session',
              'expires_in': 900,
            },
          }
        ),
      '/me' => (
          200,
          {
            'id': 'person_1',
            'display_name': '虛構老隊友',
            'access_level': 'basic',
            'capabilities': ['games:read'],
          }
        ),
      '/games' => (200, {'items': [], 'next_cursor': null}),
      _ => (404, {}),
    };
    return http.Response(jsonEncode(reply.$2), reply.$1,
        headers: {'content-type': 'application/json; charset=utf-8'});
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<int Function()> _signInWithApple(
    WidgetTester tester, _Server server, _FakeLine line) async {
  var appleCalls = 0;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_appleChannel,
      (call) async {
    appleCalls++;
    return {'identity_token': _appleToken, 'authorization_code': 'fake-code'};
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(_appleChannel, null));
  final store = MemoryStore();
  await store.write('installation:v1', 'install');
  await LocalPreferences(store, 'install').completeOnboarding();
  final client = MockClient(server.handle);
  addTearDown(client.close);
  await tester.pumpWidget(BasicBootstrapApp(
    config: AppConfig.parse(
      flavor: 'staging',
      mode: 'real',
      apiBaseUrl: 'https://example.invalid/api/v1',
      lineChannelId: '1234567890',
      googleClientId: 'fixture-ios.apps.googleusercontent.com',
      googleServerClientId: 'fixture-web.apps.googleusercontent.com',
    ),
    store: store,
    httpClient: client,
    lineLogin: line,
  ));
  await tester.pumpAndSettle();
  await _tap(tester, 'apple-login');
  return () => appleCalls;
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets('a LINE member who picks Apple gets back in with one LINE login',
      (tester) async {
    final server = _Server();
    final line = _FakeLine();
    final appleCalls = await _signInWithApple(tester, server, line);

    expect(_key('existing-member-question'), findsOneWidget);
    await _tap(tester, 'existing-member-yes');

    expect(_key('existing-member-confirm'), findsOneWidget);
    expect(find.textContaining('虛構老隊友'), findsOneWidget);
    expect(server.bodies('/identity-link/confirm'), isEmpty);
    await _tap(tester, 'existing-member-confirm-yes');

    // The finished Apple sign-in is reused with its own nonce.
    expect(appleCalls(), 1);
    expect(line.logins, 1);
    final exchange = server.bodies('/auth/apple/exchange').single;
    final candidate = server.bodies('/candidates/apple').single;
    expect(candidate['id_token'], _appleToken);
    expect(candidate['nonce'], exchange['nonce']);
    expect(server.bodies('/identity-link/confirm').single['outcome'],
        'recovery_link');
    expect(find.byType(PendingReviewPage), findsNothing);
    expect(find.byType(BasicGamesView), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('a new person says no and keeps the normal application',
      (tester) async {
    final server = _Server();
    final line = _FakeLine();
    await _signInWithApple(tester, server, line);
    await _tap(tester, 'existing-member-no');

    expect(find.byType(PendingReviewPage), findsOneWidget);
    expect(line.logins, 0);
    expect(server.bodies('/candidates/apple'), isEmpty);
    // A wrong tap can be corrected from the page.
    await _tap(tester, 'pending-review-link-line');
    expect(_key('existing-member-confirm'), findsOneWidget);
  }, variant: ios);

  testWidgets('an unfinished LINE login keeps the application and can retry',
      (tester) async {
    final server = _Server();
    final line = _FakeLine()..cancels = true;
    await _signInWithApple(tester, server, line);
    await _tap(tester, 'existing-member-yes');
    expect(find.textContaining('你的申請還在'), findsOneWidget);

    line.cancels = false;
    server.proofStatus = 401;
    await _tap(tester, 'pending-review-link-line');
    expect(find.textContaining('這個 LINE 帳號還沒對應到隊員資料'), findsOneWidget);

    server.proofStatus = 201;
    await _tap(tester, 'pending-review-link-line');
    await _tap(tester, 'existing-member-confirm-no');
    expect(server.bodies('/identity-link/confirm'), isEmpty);
    expect(find.byType(PendingReviewPage), findsOneWidget);

    await _tap(tester, 'pending-review-link-line');
    await _tap(tester, 'existing-member-confirm-yes');
    expect(find.byType(BasicGamesView), findsOneWidget);
  }, variant: ios);
}
