import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/identity_link.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/local_preferences.dart';

const _receipt = '00000000-0000-4000-8000-000000000001';
const _json = {'content-type': 'application/json; charset=utf-8'};

AppConfig _config(String flavor) => AppConfig.parse(
      flavor: flavor,
      mode: 'real',
      apiBaseUrl: 'https://example.invalid/api/v1',
      lineChannelId: '1234567890',
      googleClientId: 'fixture-ios.apps.googleusercontent.com',
      googleServerClientId: 'fixture-web.apps.googleusercontent.com',
    );

Future<MemoryStore> _store(
    {bool requested = false, bool session = false}) async {
  final store = MemoryStore();
  await store.write('installation:v1', 'install');
  final preferences = LocalPreferences(store, 'install');
  await preferences.completeOnboarding();
  if (requested) await preferences.saveDeletionRequestId(_receipt);
  if (session) {
    await store.write(
        'refresh:install', 'fictional-refresh-token-with-at-least-32-chars');
  }
  return store;
}

Future<List<http.Request>> _boot(
  WidgetTester tester,
  MemoryStore store, {
  String flavor = 'production',
  http.Response? status,
}) async {
  final requests = <http.Request>[];
  final client = MockClient((request) async {
    requests.add(request);
    if (request.url.path.endsWith('/account-deletion/status')) {
      return status ?? http.Response('{}', 404);
    }
    return http.Response(
        jsonEncode({
          'error': {
            'code': 'unauthenticated',
            'message': 'inactive session',
            'request_id': 'fictional',
            'retryable': false,
            'retry_after_seconds': null,
            'field_errors': [],
          }
        }),
        401,
        headers: _json);
  });
  addTearDown(client.close);
  await tester.pumpWidget(BasicBootstrapApp(
      config: _config(flavor), store: store, httpClient: client));
  await tester.pumpAndSettle();
  return requests;
}

http.Response _status(String value) =>
    http.Response(jsonEncode({'status': value}), 200, headers: _json);

void main() {
  test('the iOS app targets iPhone only', () {
    final project =
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    final families = RegExp(r'TARGETED_DEVICE_FAMILY = ([^;]+);')
        .allMatches(project)
        .map((match) => match.group(1));
    expect(families, isNotEmpty);
    expect(families, everyElement('1'));
  });

  testWidgets('production does not offer Google sign-in, staging still does',
      (tester) async {
    await _boot(tester, await _store());
    expect(find.byKey(const ValueKey('line-login')), findsOneWidget);
    expect(find.byKey(const ValueKey('google-login')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await _boot(tester, await _store(), flavor: 'staging');
    expect(find.byKey(const ValueKey('google-login')), findsOneWidget);
  });

  test('linking a sign-in method follows the same offer', () {
    IdentityLinkController controller({required bool google}) =>
        IdentityLinkController(
          transport: HttpApiTransport(Uri.parse('https://example.invalid'),
              MockClient((_) async => http.Response('{}', 500))),
          credentials: _NoCredentials(),
          installationId: 'install',
          ids: SecureIds(),
          googleOffered: google,
        );
    final hidden = controller(google: false);
    expect(hidden.offers(LoginProvider.google, 'ios'), isFalse);
    expect(hidden.offers(LoginProvider.line, 'ios'), isTrue);
    expect(hidden.offers(LoginProvider.apple, 'ios'), isTrue);
    expect(hidden.offers(LoginProvider.apple, 'android'), isFalse);
    expect(
        controller(google: true).offers(LoginProvider.google, 'ios'), isTrue);
  });

  for (final session in [true, false]) {
    testWidgets(
        'a finished deletion is confirmed once (session kept: $session)',
        (tester) async {
      final store = await _store(requested: true, session: session);
      final requests = await _boot(tester, store, status: _status('completed'));
      final check = requests
          .singleWhere((r) => r.url.path.endsWith('/account-deletion/status'));
      expect(jsonDecode(check.body), {'id': _receipt});
      expect(check.headers.containsKey('Authorization'), isFalse);
      expect(find.text('帳號已刪除完成'), findsOneWidget);
      expect(find.byType(AuthStatePanel), findsNothing);
      expect(find.byKey(const ValueKey('line-login')), findsOneWidget);

      await tester.tap(
          find.byKey(const ValueKey('account-deletion-completed-dismiss')));
      await tester.pumpAndSettle();
      expect(find.text('帳號已刪除完成'), findsNothing);
      expect(
          await LocalPreferences(store, 'install').deletionRequestId(), isNull);
    });
  }

  for (final (name, response) in [
    ('still requested', _status('requested')),
    ('unknown', _status('unknown')),
    ('older server', http.Response('{}', 404)),
  ]) {
    testWidgets('no confirmation when $name, and the receipt is kept',
        (tester) async {
      final store = await _store(requested: true, session: true);
      await _boot(tester, store, status: response);
      expect(find.text('帳號已刪除完成'), findsNothing);
      expect(find.byType(AuthStatePanel), findsOneWidget);
      expect(await LocalPreferences(store, 'install').deletionRequestId(),
          _receipt);
    });
  }

  testWidgets('without a request nothing is asked', (tester) async {
    final requests = await _boot(tester, await _store(session: true));
    expect(requests.where((r) => r.url.path.endsWith('/status')), isEmpty);
  });
}

class _NoCredentials implements IdentityCredentialPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
