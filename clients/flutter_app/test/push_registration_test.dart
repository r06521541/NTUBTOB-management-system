import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ntubtob_portal/integration.dart';
import 'package:ntubtob_portal/main.dart';
import 'package:ntubtob_portal/push_registration.dart';

const _session = SessionEnvelope(
  accessToken: 'fictional-access',
  refreshToken: 'fictional-refresh-token-with-at-least-32-characters',
  sessionId: 'fictional-session',
  expiresIn: 900,
);
const _token = 'fictional-fcm-token-0123456789abcdefghijklmnop';

class _Messaging implements PushMessagingPort {
  bool granted = false;
  bool grantOnRequest = true;
  int prompts = 0;
  int firebaseCalls = 0;
  int showWhileOpenCalls = 0;
  bool failShowWhileOpen = false;
  String? current = _token;
  final refreshes = StreamController<String>.broadcast();

  @override
  Future<bool> authorized() async {
    firebaseCalls++;
    return granted;
  }

  @override
  Future<bool> requestAuthorization() async {
    firebaseCalls++;
    prompts++;
    granted = grantOnRequest;
    return granted;
  }

  @override
  Future<String?> token() async {
    firebaseCalls++;
    return current;
  }

  @override
  Stream<String> get tokenRefresh {
    firebaseCalls++;
    return refreshes.stream;
  }

  @override
  Future<void> showWhileOpen() async {
    firebaseCalls++;
    showWhileOpenCalls++;
    if (failShowWhileOpen) throw StateError('fictional provider failure');
  }

  final openings = StreamController<Map<String, String>>.broadcast();

  @override
  Stream<Map<String, String>> get opened {
    firebaseCalls++;
    return openings.stream;
  }
}

Future<(SessionController, List<Map<String, dynamic>>)> _session0(
    {int status = 200}) async {
  final bodies = <Map<String, dynamic>>[];
  final client = MockClient((request) async {
    expect(request.method, 'PUT');
    expect(request.url.path, endsWith('/devices/current'));
    bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
    return http.Response(
        jsonEncode({'registration_id': 'device_1', 'status': 'registered'}),
        status);
  });
  addTearDown(client.close);
  final session = SessionController(
    HttpApiTransport(Uri.parse('https://example.invalid'), client),
    MemoryStore(),
    'fixture-installation-0001',
    SecureIds(),
  );
  await session.accept(_session);
  return (session, bodies);
}

void main() {
  test('config needs every Firebase option', () {
    PushConfig? parse({String apiKey = 'k'}) => PushConfig.parse(
          apiKey: apiKey,
          appId: '1:1:ios:1',
          messagingSenderId: '1',
          projectId: 'fictional-project',
          iosBundleId: 'tw.org.ntubtob.portal',
        );
    expect(parse(), isNotNull);
    expect(parse(apiKey: ''), isNull);
    expect(PushConfig.fromEnvironment(), isNull);
  });

  test('push is wired only for iOS builds with Firebase options', () {
    const config = PushConfig(
      apiKey: 'k',
      appId: '1:1:ios:1',
      messagingSenderId: '1',
      projectId: 'fictional-project',
      iosBundleId: 'tw.org.ntubtob.portal',
    );
    expect(pushMessagingFor(TargetPlatform.iOS, config: () => config),
        isA<FirebasePushMessaging>());
    expect(pushMessagingFor(TargetPlatform.iOS, config: () => null), isNull);
    expect(
        pushMessagingFor(TargetPlatform.android, config: () => config), isNull);
  });

  test('attach without permission neither prompts nor registers', () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging();
    final push = PushRegistration(messaging);
    addTearDown(push.dispose);
    await push.attach(session);
    expect(messaging.prompts, 0);
    expect(bodies, isEmpty);
  });

  test('Firebase is not touched until the user grants notifications', () async {
    final (session, bodies) = await _session0();
    // Even if iOS already reports permission, no opt-in means no Firebase.
    final messaging = _Messaging()..granted = true;
    final push = PushRegistration(messaging);
    addTearDown(push.dispose);
    await push.attach(session);
    await push.sync();
    expect(messaging.firebaseCalls, 0);
    expect(bodies, isEmpty);
  });

  test('a denied request does not opt the installation in', () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging()..grantOnRequest = false;
    final optIn = PushOptIn.memory();
    final push = PushRegistration(messaging, optIn: optIn);
    addTearDown(push.dispose);
    await push.attach(session);
    expect(await push.requestPermission(), isFalse);
    expect(await optIn.enabled(), isFalse);
    expect(bodies, isEmpty);
  });

  test('a granted request opts in and the next launch re-registers', () async {
    final (session, bodies) = await _session0();
    final optIn = PushOptIn.memory();
    final first = PushRegistration(_Messaging(), optIn: optIn);
    await first.attach(session);
    expect(await first.requestPermission(), isTrue);
    expect(await optIn.enabled(), isTrue);
    await first.dispose();
    final relaunched = _Messaging()..granted = true;
    final second = PushRegistration(relaunched, optIn: optIn);
    addTearDown(second.dispose);
    await second.attach(session);
    expect(bodies, hasLength(2));
  });

  test('opted-in installation stops registering when iOS permission is off',
      () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging();
    final push =
        PushRegistration(messaging, optIn: PushOptIn.memory(initial: true));
    addTearDown(push.dispose);
    await push.attach(session);
    expect(bodies, isEmpty);
  });

  test('explicit permission tap registers the FCM token once', () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging();
    final push = PushRegistration(messaging);
    addTearDown(push.dispose);
    await push.attach(session);
    expect(await push.requestPermission(), isTrue);
    expect(messaging.prompts, 1);
    expect(bodies, [
      {
        'installation_id': 'fixture-installation-0001',
        'platform': 'ios',
        'provider': 'fcm',
        'token': _token,
      }
    ]);
    await push.attach(session);
    expect(bodies, hasLength(1));
  });

  test('denied permission reports false and registers nothing', () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging()..grantOnRequest = false;
    final push = PushRegistration(messaging);
    addTearDown(push.dispose);
    await push.attach(session);
    expect(await push.requestPermission(), isFalse);
    expect(bodies, isEmpty);
  });

  test('already granted permission registers on sign-in and token refresh',
      () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging()..granted = true;
    final push =
        PushRegistration(messaging, optIn: PushOptIn.memory(initial: true));
    addTearDown(push.dispose);
    await push.attach(session);
    expect(bodies, hasLength(1));
    messaging.current = '$_token-rotated';
    messaging.refreshes.add(messaging.current!);
    await pumpEventQueue();
    await push.sync();
    expect(bodies.map((body) => body['token']), [_token, '$_token-rotated']);
  });

  test('iOS shows banners in the foreground once notifications are allowed',
      () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging()..granted = true;
    final push =
        PushRegistration(messaging, optIn: PushOptIn.memory(initial: true));
    addTearDown(push.dispose);
    await push.attach(session);
    await push.sync();
    expect(messaging.showWhileOpenCalls, 1);
    expect(bodies, hasLength(1));
  });

  test('foreground banners wait for opt-in and iOS permission', () async {
    final (session, _) = await _session0();
    final notOptedIn = _Messaging()..granted = true;
    final first = PushRegistration(notOptedIn);
    addTearDown(first.dispose);
    await first.attach(session);
    expect(notOptedIn.showWhileOpenCalls, 0);

    final denied = _Messaging();
    final second =
        PushRegistration(denied, optIn: PushOptIn.memory(initial: true));
    addTearDown(second.dispose);
    await second.attach(session);
    expect(denied.showWhileOpenCalls, 0);

    final tapped = _Messaging();
    final third = PushRegistration(tapped);
    addTearDown(third.dispose);
    await third.attach(session);
    expect(tapped.showWhileOpenCalls, 0);
    expect(await third.requestPermission(), isTrue);
    expect(tapped.showWhileOpenCalls, 1);
  });

  test('a foreground option failure still registers the token', () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging()
      ..granted = true
      ..failShowWhileOpen = true;
    final push =
        PushRegistration(messaging, optIn: PushOptIn.memory(initial: true));
    addTearDown(push.dispose);
    await push.attach(session);
    expect(bodies, hasLength(1));
    messaging.failShowWhileOpen = false;
    await push.sync();
    expect(messaging.showWhileOpenCalls, 2);
  });

  test('failed registration is retried on the next sync', () async {
    final (session, bodies) = await _session0(status: 503);
    final messaging = _Messaging()..granted = true;
    final push =
        PushRegistration(messaging, optIn: PushOptIn.memory(initial: true));
    addTearDown(push.dispose);
    await push.attach(session);
    await push.sync();
    expect(bodies, hasLength(2));
  });

  test('activation token asks once, opts in and needs no session', () async {
    final messaging = _Messaging();
    final optIn = PushOptIn.memory();
    final push = PushRegistration(messaging, optIn: optIn);
    addTearDown(push.dispose);
    expect(await push.activationToken(), _token);
    expect(messaging.prompts, 1);
    expect(await optIn.enabled(), isTrue);

    final denied = PushRegistration(_Messaging()..grantOnRequest = false,
        optIn: PushOptIn.memory());
    addTearDown(denied.dispose);
    expect(await denied.activationToken(), isNull);
  });

  test('opened pushes are heard only after opt-in', () async {
    final messaging = _Messaging();
    final optIn = PushOptIn.memory();
    final push = PushRegistration(messaging, optIn: optIn);
    addTearDown(push.dispose);
    final heard = <Map<String, String>>[];
    await push.listenOpened(heard.add);
    expect(messaging.firebaseCalls, 0);
    await optIn.enable();
    await push.listenOpened(heard.add);
    messaging.openings.add({'type': 'account_activated'});
    await Future<void>.delayed(Duration.zero);
    expect(heard, [
      {'type': 'account_activated'}
    ]);
  });

  test('detached registration stops registering', () async {
    final (session, bodies) = await _session0();
    final messaging = _Messaging()..granted = true;
    final push =
        PushRegistration(messaging, optIn: PushOptIn.memory(initial: true));
    addTearDown(push.dispose);
    push.detach();
    await push.sync();
    expect(await push.requestPermission(), isTrue);
    expect(bodies, isEmpty);
    await push.attach(session);
    expect(bodies, hasLength(1));
  });
}
