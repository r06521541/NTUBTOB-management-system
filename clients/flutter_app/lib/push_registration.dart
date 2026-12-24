import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'integration.dart';
import 'local_preferences.dart';

/// Firebase options for the iOS app, injected at build time.  Missing values
/// mean the build has no push configuration and push stays off.
class PushConfig {
  const PushConfig({
    required this.apiKey,
    required this.appId,
    required this.messagingSenderId,
    required this.projectId,
    required this.iosBundleId,
  });

  final String apiKey;
  final String appId;
  final String messagingSenderId;
  final String projectId;
  final String iosBundleId;

  static PushConfig? parse({
    required String apiKey,
    required String appId,
    required String messagingSenderId,
    required String projectId,
    required String iosBundleId,
  }) {
    if ([apiKey, appId, messagingSenderId, projectId, iosBundleId]
        .any((value) => value.isEmpty)) {
      return null;
    }
    return PushConfig(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: messagingSenderId,
      projectId: projectId,
      iosBundleId: iosBundleId,
    );
  }

  static PushConfig? fromEnvironment() => parse(
        apiKey: const String.fromEnvironment('FIREBASE_API_KEY'),
        appId: const String.fromEnvironment('FIREBASE_APP_ID'),
        messagingSenderId:
            const String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID'),
        projectId: const String.fromEnvironment('FIREBASE_PROJECT_ID'),
        iosBundleId: const String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID'),
      );
}

/// Platform push provider boundary; tests use a fake.
abstract interface class PushMessagingPort {
  /// Current permission without prompting.
  Future<bool> authorized();

  /// Shows the system prompt; only called after an explicit user tap.
  Future<bool> requestAuthorization();

  Future<String?> token();

  Stream<String> get tokenRefresh;

  /// Lets iOS show the banner, badge and sound while the App is open.
  /// Only called once the user has allowed notifications.
  Future<void> showWhileOpen();

  /// Data of the push that opened the App (the launch one first, then any
  /// later tap). Only listened to once the user has allowed notifications.
  Stream<Map<String, String>> get opened;
}

class FirebasePushMessaging implements PushMessagingPort {
  FirebasePushMessaging(this.config);

  final PushConfig config;
  Future<FirebaseMessaging>? _ready;

  Future<FirebaseMessaging> _messaging() => _ready ??= () async {
        await Firebase.initializeApp(
          options: FirebaseOptions(
            apiKey: config.apiKey,
            appId: config.appId,
            messagingSenderId: config.messagingSenderId,
            projectId: config.projectId,
            iosBundleId: config.iosBundleId,
          ),
        );
        return FirebaseMessaging.instance;
      }();

  static bool _granted(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;

  @override
  Future<bool> authorized() async {
    final settings = await (await _messaging()).getNotificationSettings();
    return _granted(settings.authorizationStatus);
  }

  @override
  Future<bool> requestAuthorization() async {
    final settings = await (await _messaging()).requestPermission();
    return _granted(settings.authorizationStatus);
  }

  // The backend drain sends through FCM HTTP v1 `message.token`, which takes
  // a registration token.
  @override
  Future<String?> token() async => (await _messaging()).getToken();

  @override
  Stream<String> get tokenRefresh async* {
    yield* (await _messaging()).onTokenRefresh;
  }

  // Without this, iOS drops the banner for a push that arrives while the App
  // is in the foreground; it would only appear in the in-app center.
  @override
  Stream<Map<String, String>> get opened async* {
    final messaging = await _messaging();
    final initial = await messaging.getInitialMessage();
    if (initial != null) yield _data(initial);
    yield* FirebaseMessaging.onMessageOpenedApp.map(_data);
  }

  static Map<String, String> _data(RemoteMessage message) =>
      {for (final entry in message.data.entries) entry.key: '${entry.value}'};

  @override
  Future<void> showWhileOpen() async =>
      (await _messaging()).setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
}

/// Registers this installation's FCM token for the signed-in session.
///
/// Permission is never requested at boot: [requestPermission] runs only from
/// the explicit preference tap.  Registration failures are swallowed; the
/// in-app notification center keeps working without push.
/// Remembers on this installation that the user granted notifications.
///
/// Firebase is not touched until this is enabled, so people who never allow
/// notifications never start the Firebase SDK.
class PushOptIn {
  PushOptIn({required this.enabled, required this.enable});

  factory PushOptIn.memory({bool initial = false}) {
    var value = initial;
    return PushOptIn(
      enabled: () async => value,
      enable: () async => value = true,
    );
  }

  final Future<bool> Function() enabled;
  final Future<void> Function() enable;
}

class PushRegistration implements NotificationPermissionPort {
  PushRegistration(this.messaging, {this.platform = 'ios', PushOptIn? optIn})
      : optIn = optIn ?? PushOptIn.memory();

  final PushMessagingPort messaging;
  final String platform;
  final PushOptIn optIn;
  SessionController? _session;
  int? _registeredGeneration;
  String? _registeredToken;
  Future<void>? _syncing;
  bool _again = false;
  bool _showingWhileOpen = false;
  StreamSubscription<String>? _refresh;
  StreamSubscription<Map<String, String>>? _opened;

  /// Called whenever the app reaches the authenticated state.
  Future<void> attach(SessionController session) {
    _session = session;
    return sync();
  }

  void _listenForRefresh() {
    _refresh ??= messaging.tokenRefresh.listen(
      (_) => unawaited(sync()),
      onError: (Object _) {},
    );
  }

  void detach() {
    _session = null;
  }

  /// Coalesces overlapping calls; a call during a run triggers one more pass.
  Future<void> sync() {
    _again = true;
    return _syncing ??= () async {
      try {
        while (_again) {
          _again = false;
          await _syncOnce();
        }
      } finally {
        _syncing = null;
      }
    }();
  }

  Future<void> _syncOnce() async {
    try {
      final session = _session;
      if (session == null || !await optIn.enabled()) return;
      _listenForRefresh();
      if (!await messaging.authorized()) return;
      await _showWhileOpen();
      final token = await messaging.token();
      if (token == null || token.isEmpty) return;
      final generation = session.generation;
      if (generation == _registeredGeneration && token == _registeredToken) {
        return;
      }
      final response = await session.authorized(
        'PUT',
        '/devices/current',
        body: {
          'installation_id': session.installationId,
          'platform': platform,
          'provider': 'fcm',
          'token': token,
        },
      );
      if (response.status == 200 && identical(session, _session)) {
        _registeredGeneration = generation;
        _registeredToken = token;
      }
    } on Object {
      // Push is best effort; never surface provider or token details.
    }
  }

  Future<void> _showWhileOpen() async {
    if (_showingWhileOpen) return;
    try {
      await messaging.showWhileOpen();
      _showingWhileOpen = true;
    } on Object {
      // Foreground banners are a nicety; registration still goes ahead.
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      final granted = await messaging.requestAuthorization();
      if (granted) {
        await optIn.enable();
        await sync();
      }
      return granted;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> openSystemSettings() async {}

  /// A pending applicant's token for the one "account activated" push.
  /// Asks for permission (after an explicit tap); null when not allowed.
  Future<String?> activationToken() async {
    try {
      if (!await messaging.requestAuthorization()) return null;
      await optIn.enable();
      await _showWhileOpen();
      final token = await messaging.token();
      return token == null || token.isEmpty ? null : token;
    } on Object {
      return null;
    }
  }

  /// Calls [handler] with the data of each push that opens the App.
  Future<void> listenOpened(void Function(Map<String, String>) handler) async {
    if (_opened != null) return;
    try {
      if (!await optIn.enabled()) return;
      _opened = messaging.opened.listen(handler, onError: (Object _) {});
    } on Object {
      // Opening the App from a push is a nicety; ignore provider failures.
    }
  }

  Future<void> dispose() async {
    _session = null;
    await _refresh?.cancel();
    _refresh = null;
    await _opened?.cancel();
    _opened = null;
  }
}
