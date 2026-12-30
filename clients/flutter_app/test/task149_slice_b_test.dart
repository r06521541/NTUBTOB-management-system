import 'package:flutter/material.dart';
import 'package:ntubtob_portal/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ntubtob_portal/foundation.dart';
import 'package:ntubtob_portal/basic_app.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/local_preferences.dart';
import 'package:ntubtob_portal/pending_review.dart';
import 'package:ntubtob_portal/production_demo.dart';

class _Transport implements ApiTransport {
  final calls =
      <(String, String, Map<String, String>, Map<String, dynamic>?)>[];
  ApiResponse response =
      const ApiResponse(200, {'status': 'pending', 'messages': []});
  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> headers = const {},
      Map<String, dynamic>? body}) async {
    calls.add((method, path, headers, body));
    return response;
  }
}

class _PermissionPort implements NotificationPermissionPort {
  int requests = 0, settings = 0;
  @override
  Future<void> openSystemSettings() async => settings++;
  @override
  Future<bool> requestPermission() async {
    requests++;
    return false;
  }
}

void main() {
  AppConfig realConfig() => AppConfig.parse(
        flavor: 'staging',
        mode: 'real',
        apiBaseUrl: 'https://example.invalid/api/v1',
        lineChannelId: '1234567890',
        googleClientId: 'fixture-ios.apps.googleusercontent.com',
        googleServerClientId: 'fixture-web.apps.googleusercontent.com',
      );
  test('preferences are installation local and theme never needs a principal',
      () async {
    final store = MemoryStore();
    final first = LocalPreferences(store, 'first');
    final second = LocalPreferences(store, 'second');
    expect(await first.theme(), LocalThemePreference.system);
    await first.saveTheme(LocalThemePreference.dark);
    await first.completeOnboarding();
    expect(await first.theme(), LocalThemePreference.dark);
    expect(await first.onboardingComplete(), isTrue);
    expect(await second.theme(), LocalThemePreference.system);
    expect(await second.onboardingComplete(), isFalse);
  });

  test('permission port has no implicit action and invokes only explicit taps',
      () async {
    final port = _PermissionPort();
    final actions = NotificationPermissionActions(port);
    expect(port.requests, 0);
    expect(port.settings, 0);
    expect(await actions.requestAfterExplicitTap(), isFalse);
    await actions.openSettingsAfterExplicitTap();
    expect(port.requests, 1);
    expect(port.settings, 1);
  });

  test(
      'review credential is purpose separated from sessions and only targets review routes',
      () async {
    final transport = _Transport();
    final client =
        PendingReviewClient(transport, 'review-only-secret', SecureIds());
    await client.read();
    await client.append('請協助確認');
    expect(transport.calls.map((call) => call.$2),
        ['/auth/line/review', '/auth/line/review/messages']);
    for (final call in transport.calls) {
      expect(call.$3['Authorization'], 'Bearer review-only-secret');
    }
    expect(transport.calls.last.$3, contains('Idempotency-Key'));
    client.retire();
    await expectLater(client.read(), throwsA(isA<ContractException>()));
    await expectLater(
      client.append('retired'),
      throwsA(isA<ContractException>()),
    );
  });

  testWidgets('a second message within 24 hours explains the daily limit',
      (tester) async {
    final transport = _Transport();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: PendingReviewPage(
          client:
              PendingReviewClient(transport, 'fixture-review', SecureIds())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('還沒有對話，先跟幹部打聲招呼吧！'), findsOneWidget);
    transport.response = const ApiResponse(409, null);
    await tester.enterText(
        find.byKey(const ValueKey('pending-review-message')), '嗨，我是假隊友');
    await tester
        .ensureVisible(find.byKey(const ValueKey('pending-review-send')));
    await tester.tap(find.byKey(const ValueKey('pending-review-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('今天已經留過言了'), findsOneWidget);
  });

  test('the activation push token goes only to the review device route',
      () async {
    final transport = _Transport()..response = const ApiResponse(200, {});
    final client =
        PendingReviewClient(transport, 'fixture-review', SecureIds());
    expect(
        await client.registerActivationPush(
            installationId: 'fictional-installation-0001',
            platform: 'ios',
            token: 'fictional-fcm-token'),
        isTrue);
    final (method, path, headers, body) = transport.calls.single;
    expect((method, path), ('PUT', '/auth/line/review/device'));
    expect(headers['Authorization'], 'Bearer fixture-review');
    expect(body, {
      'installation_id': 'fictional-installation-0001',
      'platform': 'ios',
      'provider': 'fcm',
      'token': 'fictional-fcm-token',
    });
    transport.response = const ApiResponse(503, null);
    expect(
        await client.registerActivationPush(
            installationId: 'fictional-installation-0001',
            platform: 'ios',
            token: 'fictional-fcm-token'),
        isFalse);
  });

  testWidgets('the pending page offers to notify on activation',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var answers = [false, true];
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: PendingReviewPage(
        client:
            PendingReviewClient(_Transport(), 'fixture-review', SecureIds()),
        onNotifyMe: () async => answers.removeAt(0),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('確認後會通知你'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pending-review-notify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pending-review-notify-failed')),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pending-review-notify')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('pending-review-notify-on')), findsOneWidget);
    expect(find.byKey(const ValueKey('pending-review-notify')), findsNothing);
    expect(find.textContaining('先在下面跟幹部說說你是誰'), findsOneWidget);
    expect(find.textContaining('可以先離開'), findsNothing);
  });

  testWidgets('after saying hello the notify line points at the replies',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final transport = _Transport()
      ..response = const ApiResponse(200, {
        'status': 'pending',
        'messages': [
          {
            'id': 'message_1',
            'sender': 'applicant',
            'body': '嗨，我是假隊友',
            'created_at': '2026-12-28T06:51:47Z',
            'redacted': false,
          }
        ],
      });
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: PendingReviewPage(
        client: PendingReviewClient(transport, 'fixture-review', SecureIds()),
        onNotifyMe: () async => true,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pending-review-notify')));
    await tester.pumpAndSettle();
    expect(find.textContaining('幹部的回覆也會出現在下面'), findsOneWidget);
    expect(find.textContaining('先在下面跟幹部說說你是誰'), findsNothing);
  });

  test('pending applicant pushes each open their own notice', () {
    expect(pendingPushNotice('account_activated')?.title, '你已經通過了！🎉');
    expect(pendingPushNotice('review_reply')?.title, '幹部回覆你了 💬');
    expect(pendingPushNotice('review_reply')?.key, 'review-reply');
    expect(pendingPushNotice(null), isNull);
    expect(pendingPushNotice('notification'), isNull);
  });

  testWidgets('coming back to the App refreshes the pending page',
      (tester) async {
    final transport = _Transport();
    var ended = 0;
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: PendingReviewPage(
        client: PendingReviewClient(transport, 'fixture-review', SecureIds()),
        onEnded: () => ended++,
      ),
    ));
    await tester.pumpAndSettle();
    Future<void> comeBack() async {
      for (final lifecycle in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(lifecycle);
      }
      await tester.pumpAndSettle();
    }

    await comeBack();
    expect(transport.calls, hasLength(2));
    expect(ended, 0);

    transport.response = const ApiResponse(503, null);
    await comeBack();
    expect(ended, 0);

    transport.response = const ApiResponse(401, null);
    await comeBack();
    expect(ended, 1);
    expect(find.textContaining('暫時讀不到對話'), findsNothing);
  });

  test('a finished review is told apart from an outage', () async {
    final transport = _Transport()..response = const ApiResponse(401, null);
    final client =
        PendingReviewClient(transport, 'fixture-review', SecureIds());
    await expectLater(client.read(), throwsA(isA<PendingReviewEnded>()));
    await expectLater(client.append('嗨'), throwsA(isA<PendingReviewEnded>()));
    transport.response = const ApiResponse(503, null);
    await expectLater(client.read(), throwsA(isA<ContractException>()));
    // The server cannot say who was approved, so the notice must not either.
    expect(pendingReviewEndedNotice.title, isNot(contains('通過')));
  });

  testWidgets('without push the pending page has no notify button',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: PendingReviewPage(
          client:
              PendingReviewClient(_Transport(), 'fixture-review', SecureIds())),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pending-review-notify')), findsNothing);
    expect(find.textContaining('確認後用同樣的方式再登入'), findsOneWidget);
  });

  test('profile mutation parses refreshed root person', () {
    final mutation = ProfileMutation.fromJson({
      'person': {
        'id': 'person_1',
        'display_name': '新名稱',
        'access_level': 'basic',
        'capabilities': ['games:read']
      },
      'changed': true,
      'idempotent_replay': false,
    });
    expect(mutation.person.displayName, '新名稱');
    expect(mutation.changed, isTrue);
  });

  testWidgets('onboarding can be skipped and completion is persisted',
      (tester) async {
    final preferences = LocalPreferences(MemoryStore(), 'install');
    await tester.pumpWidget(MaterialApp(
      home: OnboardingPage(onComplete: preferences.completeOnboarding),
    ));
    expect(find.text('歡迎使用隊務系統'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('skip-onboarding')));
    await tester.pump();
    expect(await preferences.onboardingComplete(), isTrue);
  });

  testWidgets(
      'settings render has zero permission side effects and theme applies',
      (tester) async {
    final port = _PermissionPort();
    final preferences = LocalPreferences(MemoryStore(), 'install');
    LocalThemePreference? selected;
    await tester.pumpWidget(MaterialApp(
        home: LocalPreferencesPage(
      preferences: preferences,
      permissions: NotificationPermissionActions(port),
      onThemeChanged: (value) => selected = value,
    )));
    await tester.pump();
    expect(port.requests, 0);
    expect(port.settings, 0);
    await tester.tap(find.byKey(const ValueKey('theme-preference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色').last);
    await tester.pump();
    expect(selected, LocalThemePreference.dark);
    expect(await preferences.theme(), LocalThemePreference.dark);
    await tester
        .tap(find.byKey(const ValueKey('request-notification-permission')));
    await tester.pump();
    expect(port.requests, 1);
  });

  testWidgets('fictional demo reaches shared pending and settings widgets',
      (tester) async {
    await tester.pumpWidget(const ProductionDemoApp(
      flavor: FlavorConfig(AppFlavor.development),
    ));
    await tester.tap(find.byKey(const ValueKey('demo-controls-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('demo-pending-review')));
    await tester.pumpAndSettle();
    expect(find.byType(PendingReviewPage), findsOneWidget);
    expect(find.text('請補充球隊屆別。'), findsOneWidget);
    // Any provider can land here, so the page never names LINE.
    expect(find.text('歡迎加入'), findsOneWidget);
    expect(find.textContaining('LINE'), findsNothing);
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('pending-review-leave')), 200,
        scrollable: find
            .descendant(
                of: find.byType(PendingReviewPage),
                matching: find.byType(Scrollable))
            .first);
    expect(find.textContaining('LINE'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('demo-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(LocalPreferencesPage), findsOneWidget);
  });

  testWidgets(
      'Basic root gates first run and skip persists without permission I/O',
      (tester) async {
    final store = MemoryStore();
    await store.write('installation:v1', 'install');
    final port = _PermissionPort();
    await tester.pumpWidget(BasicBootstrapApp(
      config: realConfig(),
      store: store,
      permissionPort: port,
    ));
    await tester.pump();
    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(port.requests, 0);
    expect(port.settings, 0);
    await tester.tap(find.byKey(const ValueKey('skip-onboarding')));
    await tester.pump();
    expect(
        await LocalPreferences(store, 'install').onboardingComplete(), isTrue);
  });

  testWidgets('Basic root restores persisted dark theme', (tester) async {
    final store = MemoryStore();
    await store.write('installation:v1', 'install');
    final preferences = LocalPreferences(store, 'install');
    await preferences.completeOnboarding();
    await preferences.saveTheme(LocalThemePreference.dark);
    await tester
        .pumpWidget(BasicBootstrapApp(config: realConfig(), store: store));
    await tester.pump();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark);
  });
}
