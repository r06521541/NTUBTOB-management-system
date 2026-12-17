import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/line_welcome.dart';
import 'package:ntubtob_portal/local_preferences.dart';
import 'package:ntubtob_portal/support_app_info.dart';

class _FakeLine implements LineLoginPort {
  @override
  Future<String> login(String nonce) async => 'obvious-fake-id-token';

  @override
  Future<void> logout() async {}
}

AppConfig _config() => AppConfig.parse(
      flavor: 'staging',
      mode: 'real',
      apiBaseUrl: 'https://example.invalid/api/v1',
      lineChannelId: '1234567890',
      googleClientId: 'fixture-ios.apps.googleusercontent.com',
      googleServerClientId: 'fixture-web.apps.googleusercontent.com',
    );

/// LINE exchange answers 201: the identity is an already linked teammate.
MockClient _server() => MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/auth/line/exchange')) {
        return http.Response(
          jsonEncode({
            'access_token': 'fictional-access',
            'refresh_token': 'fictional-refresh-token-with-at-least-32-chars',
            'session_id': 'fictional-session',
            'expires_in': 900,
          }),
          201,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      Map<String, dynamic>? body;
      if (path.endsWith('/me')) {
        body = {
          'id': 'person_1',
          'display_name': '虛構老隊友',
          'access_level': 'basic',
          'capabilities': ['games:read'],
        };
      } else if (path.endsWith('/games')) {
        body = {'items': [], 'next_cursor': null};
      }
      return body == null
          ? http.Response('{}', 404)
          : http.Response(jsonEncode(body), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
    });

Future<MemoryStore> _store() async {
  final store = MemoryStore();
  await store.write('installation:v1', 'install');
  await LocalPreferences(store, 'install').completeOnboarding();
  return store;
}

Future<void> _signInWithLine(WidgetTester tester, MemoryStore store) async {
  final client = _server();
  addTearDown(client.close);
  await tester.pumpWidget(BasicBootstrapApp(
    config: _config(),
    store: store,
    httpClient: client,
    lineLogin: _FakeLine(),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('line-login')));
  await tester.pumpAndSettle();
}

Finder _screenshot(String asset) => find.byWidgetPredicate((widget) =>
    widget is Image &&
    widget.image is AssetImage &&
    (widget.image as AssetImage).assetName == asset);

void main() {
  test('every tour screenshot is bundled and described', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final step in lineWelcomeSteps.skip(1)) {
      expect(step.image, isNotNull, reason: step.title);
      expect(step.imageLabel, isNotEmpty, reason: step.title);
      final bytes = await rootBundle.load(step.image!);
      expect(bytes.lengthInBytes, greaterThan(0), reason: step.image);
    }
  });

  testWidgets('a direct LINE sign-in shows the moving-over tour once',
      (tester) async {
    final store = await _store();
    await _signInWithLine(tester, store);

    expect(find.byKey(const ValueKey('line-welcome')), findsOneWidget);
    expect(find.text('歡迎從 LINE 過來'), findsOneWidget);
    for (var page = 1; page < lineWelcomeSteps.length; page++) {
      await tester.tap(find.byKey(const ValueKey('next-onboarding')));
      await tester.pumpAndSettle();
      // Each how-to page shows where the thing is with a demo screenshot.
      expect(_screenshot(lineWelcomeSteps[page].image!), findsOneWidget);
    }
    expect(find.text('找不到東西？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('complete-onboarding')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('line-welcome')), findsNothing);
    expect(await LocalPreferences(store, 'install').lineWelcomeSeen(), isTrue);
    expect(tester.takeException(), isNull);

    // Signing in again on this device goes straight to the app.
    await tester.pumpWidget(const SizedBox.shrink());
    await store.delete('refresh:install');
    await _signInWithLine(tester, store);
    expect(find.byKey(const ValueKey('line-welcome')), findsNothing);
  });

  testWidgets('skipping the tour also counts as seen', (tester) async {
    final store = await _store();
    await _signInWithLine(tester, store);

    await tester.tap(find.byKey(const ValueKey('skip-onboarding')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('line-welcome')), findsNothing);
    expect(await LocalPreferences(store, 'install').lineWelcomeSeen(), isTrue);
  });

  testWidgets('the support page reopens the tour at any time', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SupportAppInfoPage()));

    await tester.tap(find.byKey(const ValueKey('line-welcome-entry')));
    await tester.pumpAndSettle();
    expect(find.text('歡迎從 LINE 過來'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('skip-onboarding')));
    await tester.pumpAndSettle();
    expect(find.byType(SupportAppInfoPage), findsOneWidget);
  });
}
