import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/local_preferences.dart';

void main() {
  testWidgets('signed-in account tab opens App preferences', (tester) async {
    final store = MemoryStore();
    await store.write('installation:v1', 'install');
    await LocalPreferences(store, 'install').completeOnboarding();
    await store.write(
      'refresh:install',
      'fictional-refresh-token-with-at-least-32-characters',
    );
    final client = MockClient((request) async {
      final path = request.url.path;
      Map<String, dynamic>? body;
      if (path.endsWith('/auth/refresh')) {
        body = {
          'access_token': 'fictional-access',
          'refresh_token': 'fictional-refresh-token-rotated-with-32-characters',
          'session_id': 'fictional-session',
          'expires_in': 900,
        };
      } else if (path.endsWith('/me')) {
        body = {
          'id': 'person_1',
          'display_name': '測試成員',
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
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('home-tab-account')));
    await tester.pumpAndSettle();
    final entry = find.byKey(const ValueKey('local-preferences-entry'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(LocalPreferencesPage), findsOneWidget);
  });
}
