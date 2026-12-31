import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;

import 'app_theme.dart';
import 'attendance_pause.dart';
import 'attendance_reply_emoji.dart';
import 'game_day_tools.dart';
import 'account_deletion.dart';
import 'anonymous_crash.dart';
import 'integration.dart';
import 'membership_admin.dart';
import 'event_management.dart';
import 'identity_link.dart';
import 'line_welcome.dart';
import 'manual_game.dart';
import 'local_preferences.dart';
import 'notification_center.dart';
import 'notification_preference.dart';
import 'pending_review.dart';
import 'push_permission.dart';
import 'push_registration.dart';
import 'support_app_info.dart';
import 'officer_prereview.dart';

String? nativePlatformName(TargetPlatform platform) => switch (platform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => null,
    };

enum AuthViewState {
  booting,
  loggedOut,
  providerActive,
  exchanging,
  identityPending,
  accountUnavailable,
  sessionExpired,
  cancelled,
  recoverableError,
  contractError,
  unavailable,
  timeoutUnresolved,
  logoutPending,
  offline,
  authenticated,
}

enum PrincipalProvenance { freshServer, offlineCache }

AuthViewState googleLoginAuthViewState(
  LoginState loginState,
  AuthViewState current,
) =>
    switch (loginState) {
      LoginState.providerActive => AuthViewState.providerActive,
      LoginState.exchanging => AuthViewState.exchanging,
      LoginState.cancelled => AuthViewState.cancelled,
      LoginState.unavailable => AuthViewState.unavailable,
      LoginState.identityPending => AuthViewState.identityPending,
      LoginState.accountUnavailable => AuthViewState.accountUnavailable,
      LoginState.authenticated || LoginState.idle => current,
      LoginState.recoverableError => AuthViewState.recoverableError,
      LoginState.offline => AuthViewState.offline,
      _ => AuthViewState.contractError,
    };

class AuthOperationContext {
  const AuthOperationContext(this.epoch, this.personId);
  final int epoch;
  final String? personId;

  bool matches({
    required int currentEpoch,
    required String? currentPersonId,
  }) =>
      epoch == currentEpoch && personId == currentPersonId;
}

AuthViewState classifyFailure(Object error, {required bool hasCache}) {
  if (error is NetworkException) {
    return hasCache ? AuthViewState.offline : AuthViewState.recoverableError;
  }
  if (isTerminalSessionFailure(error)) {
    return AuthViewState.sessionExpired;
  }
  if (error is StateError && error.message == 'signed out') {
    return AuthViewState.loggedOut;
  }
  return AuthViewState.contractError;
}

bool isTerminalSessionFailure(Object error) =>
    error is SessionExpiredException ||
    error is ApiError &&
        (error.code == ApiErrorCode.sessionExpired ||
            error.code == ApiErrorCode.unauthenticated);

bool canStartLogout(AuthViewState state, {required bool basicLoadInProgress}) =>
    state == AuthViewState.authenticated && !basicLoadInProgress;

Future<void> runBasicLogoutIfAllowed({
  required AuthViewState state,
  required bool basicLoadInProgress,
  required Future<void> Function() logout,
}) async {
  if (!canStartLogout(state, basicLoadInProgress: basicLoadInProgress)) {
    return;
  }
  await logout();
}

/// What an opened push for a pending applicant says, or null for other pushes.
({String key, String title, String body})? pendingPushNotice(String? type) =>
    switch (type) {
      'account_activated' => (
          key: 'account-activated',
          title: '你已經通過了！🎉',
          body: '幹部已經確認你的身分。用同樣的方式再登入一次，就能開始使用囉！',
        ),
      'review_reply' => (
          key: 'review-reply',
          title: '幹部回覆你了 💬',
          body: '用同樣的方式再登入一次，就能看到幹部的回覆。',
        ),
      _ => null,
    };

/// Shown when the pending page finds its review already over.
const pendingReviewEndedNotice = (
  key: 'review-ended',
  title: '審核有結果了 👀',
  body: '用同樣的方式再登入一次，就能看到最新狀態囉！',
);

String? pendingReviewCredential(
  LoginCoordinator? line,
  GoogleLoginCoordinator? google, [
  AppleLoginCoordinator? apple,
  ReviewCodeLoginCoordinator? reviewCode,
]) =>
    line?.pendingReview?.credential ??
    google?.pendingReview?.credential ??
    apple?.pendingReview?.credential ??
    reviewCode?.pendingReview?.credential;

bool shouldOfferIdentityRecovery({
  required AuthViewState state,
  required String? pendingReviewCredential,
}) =>
    (state == AuthViewState.identityPending ||
        state == AuthViewState.accountUnavailable) &&
    pendingReviewCredential == null;

class AuthStatePanel extends StatelessWidget {
  const AuthStatePanel({
    super.key,
    required this.state,
    this.onRecoverIdentity,
    this.compact = false,
  });
  final AuthViewState state;
  final VoidCallback? onRecoverIdentity;

  /// Renders the status as one line, for the sign-in sheet.
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final (icon, label) = switch (state) {
      AuthViewState.booting => (Icons.sync, '載入中…'),
      AuthViewState.loggedOut => (Icons.login, '請使用 LINE 登入'),
      AuthViewState.providerActive => (Icons.open_in_new, 'LINE 登入處理中'),
      AuthViewState.exchanging => (Icons.sync_lock, '登入中…'),
      AuthViewState.identityPending => (
          Icons.hourglass_top,
          '等幹部確認中，確認後再登入一次就好'
        ),
      AuthViewState.accountUnavailable => (Icons.person_off, '這個帳號目前無法使用 App'),
      AuthViewState.sessionExpired => (Icons.timer_off, '登入已逾期，請重新登入'),
      AuthViewState.cancelled => (Icons.cancel_outlined, '已取消登入'),
      AuthViewState.recoverableError => (Icons.wifi_off, '連線暫時失敗，請稍後重試'),
      AuthViewState.contractError => (Icons.gpp_bad, '資料讀取發生問題，請稍後再試'),
      AuthViewState.unavailable => (Icons.mobile_off, '此裝置無法使用 LINE 登入'),
      AuthViewState.timeoutUnresolved => (
          Icons.hourglass_disabled,
          'LINE 登入已逾時，請關閉既有登入畫面後返回',
        ),
      AuthViewState.logoutPending => (Icons.logout, '正在登出…'),
      AuthViewState.offline => (Icons.cloud_off, '目前離線'),
      AuthViewState.authenticated => (Icons.verified_user_outlined, '已登入'),
    };
    return Semantics(
      label: label,
      liveRegion: true,
      child: Center(
        child: SizedBox(
          width: 320,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (compact)
              ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (state == AuthViewState.booting ||
                        state == AuthViewState.exchanging)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(icon, size: 18, color: context.appTokens.muted),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(label,
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(color: context.appTokens.muted)),
                    ),
                  ],
                ),
              )
            else
              AppStatusPanel(
                icon: icon,
                title: label,
                loading: state == AuthViewState.booting ||
                    state == AuthViewState.exchanging,
                liveRegion: true,
              ),
            if ((state == AuthViewState.identityPending ||
                    state == AuthViewState.accountUnavailable) &&
                onRecoverIdentity != null)
              TextButton(
                key: const ValueKey('identity-recovery-entry'),
                onPressed: onRecoverIdentity,
                child: const Text('我曾用其他方式登入'),
              ),
          ]),
        ),
      ),
    );
  }
}

class CacheSessionAggregateProducer {
  const CacheSessionAggregateProducer._();

  static bool matches({
    required SessionController session,
    required BasicCache basicCache,
    required DurablePrincipalOfficerReportCache reportCache,
    required BasicApi api,
  }) =>
      identical(session.store, basicCache.store) &&
      identical(session.store, reportCache.store) &&
      identical(session.store, api.store) &&
      identical(session, api.session) &&
      session.installationId == basicCache.installationId &&
      session.installationId == reportCache.installationId &&
      session.installationId == api.installationId;

  static Future<CacheSessionAggregate?> observe({
    required SessionController session,
    required BasicCache basicCache,
    required DurablePrincipalOfficerReportCache reportCache,
    required BasicApi api,
  }) async {
    if (!matches(
      session: session,
      basicCache: basicCache,
      reportCache: reportCache,
      api: api,
    )) {
      return null;
    }
    try {
      return CacheSessionAggregate.resolve(
        sessionPresent: await session.observePresence(),
        basicCachePresent: await basicCache.observePresence(),
        officerReportCachePresent: await reportCache.observeAnyPresence(),
        pendingAttendanceIntentCount:
            await api.observePendingAttendanceIntentCount(),
      );
    } on Object {
      return null;
    }
  }
}

Future<CacheSessionAggregate?> completeTerminalLogout({
  required SessionController session,
  required BasicCache basicCache,
  required NotificationCache notificationCache,
  required DurablePrincipalOfficerReportCache reportCache,
  required BasicApi api,
  required LineLoginPort line,
}) async {
  if (!CacheSessionAggregateProducer.matches(
        session: session,
        basicCache: basicCache,
        reportCache: reportCache,
        api: api,
      ) ||
      !identical(session.store, notificationCache.store) ||
      session.installationId != notificationCache.installationId) {
    return null;
  }
  CacheSessionAggregate? aggregate;
  try {
    await session.logout(
      line,
      purgeLocal: () async {
        await basicCache.clear();
        await notificationCache.clear();
        await reportCache.clearInstallation();
        await api.clearPendingAttendanceIntents();
        await api.clearPendingProfileIntents();
        aggregate = await CacheSessionAggregateProducer.observe(
          session: session,
          basicCache: basicCache,
          reportCache: reportCache,
          api: api,
        );
        if (aggregate == null) {
          throw StateError('local purge observation unavailable');
        }
      },
    );
  } on Object {
    return null;
  }
  return aggregate;
}

class BasicBootstrapApp extends StatefulWidget {
  const BasicBootstrapApp({
    super.key,
    required this.config,
    this.diagnosticEnabled = true,
    this.store,
    this.crashQueue,
    this.permissionPort = const UnsupportedNotificationPermissionPort(),
    this.pushMessaging,
    this.pushPermissionProbe,
    this.httpClient,
    @visibleForTesting this.lineLogin,
  });
  final AppConfig config;
  final bool diagnosticEnabled;
  final DurableStore? store;
  final AnonymousCrashQueue? crashQueue;
  final NotificationPermissionPort permissionPort;
  // When present, the permission tap also registers this device for push.
  final PushMessagingPort? pushMessaging;
  // Reads OS permission for the home banner and officer follow-up.
  final PushPermissionProbe? pushPermissionProbe;
  // The root owns and closes even an injected client; never reuse it elsewhere.
  final http.Client? httpClient;
  // Tests replace the native LINE SDK; production always uses it.
  final LineLoginPort? lineLogin;
  @override
  State<BasicBootstrapApp> createState() => _BasicBootstrapAppState();
}

class _BasicBootstrapAppState extends State<BasicBootstrapApp>
    with WidgetsBindingObserver {
  late final DurableStore _store;
  final _ids = SecureIds();
  AuthViewState state = AuthViewState.booting;
  late final http.Client _http;
  LoginCoordinator? _login;
  GoogleLoginCoordinator? _googleLogin;
  AppleLoginCoordinator? _appleLogin;
  ReviewCodeLoginCoordinator? _reviewCodeLogin;
  SessionController? _session;
  BasicApi? _api;
  AccountDeletionClient? _deletionClient;
  int? _deletionGeneration;
  PushRegistration? _push;
  LineLoginPort? _line;
  GoogleLoginPort? _google;
  IdentityLinkController? _identityLink;
  BasicCache? _cache;
  NotificationCache? _notificationCache;
  DurablePrincipalOfficerReportCache? _reportCache;
  NotificationCenterController? _notificationController;
  Person? person;
  List<Game> games = const [];
  // Split once per loaded list, so a rebuild does not look like new games.
  List<Game>? _splitGames;
  List<Game> _invitedGames = const [];
  List<Game> _uninvitedGames = const [];
  DateTime? lastSyncedAt;
  PrincipalProvenance? principalProvenance;
  CacheSessionAggregate? cacheSessionAggregate;
  Future<bool>? _basicLoadOperation;
  bool _basicLoadInProgress = false;
  int _authEpoch = 0;
  final _navigatorKey = GlobalKey<NavigatorState>();
  PendingReviewClient? _pendingReviewClient;
  LocalPreferences? _preferences;
  LocalThemePreference _themePreference = LocalThemePreference.system;
  bool? _onboardingComplete;
  AnonymousCrashQueue? _crashQueue;
  PushPermissionStatus? _pushPermission;
  bool _pushPromptShown = false;
  bool _deletionCompleted = false;
  // The push prompt waits while the one-time LINE tour is about to show.
  bool _lineWelcomePending = false;
  final _permissionReporter = PushPermissionReporter(
    platform: nativePlatformName(defaultTargetPlatform) ?? '',
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    // Settings-app changes are only visible when the app comes back.
    if (lifecycle == AppLifecycleState.resumed &&
        state == AuthViewState.authenticated) {
      unawaited(_refreshPushPermission());
    }
  }

  /// Reads permission, reports it, and on the first signed-in screen of
  /// this launch asks once while notifications are off.
  Future<void> _refreshPushPermission({bool prompt = false}) async {
    final push = _push;
    final status = push == null
        ? PushPermissionStatus.unsupported
        : await widget.pushPermissionProbe?.status();
    if (!mounted || status == null) return;
    if (status != _pushPermission) setState(() => _pushPermission = status);
    final session = _session;
    if (session != null &&
        state == AuthViewState.authenticated &&
        _permissionReporter.platform.isNotEmpty) {
      unawaited(_permissionReporter.report(session, status));
    }
    if (status == PushPermissionStatus.granted && push != null) {
      // Allowed from the Settings app: register without another tap.
      await _preferences?.enablePush();
      unawaited(push.sync());
    }
    if (!prompt ||
        _pushPromptShown ||
        _lineWelcomePending ||
        !status.needsAttention) {
      return;
    }
    final overlayContext = _navigatorKey.currentState?.overlay?.context;
    if (overlayContext == null || !overlayContext.mounted) return;
    _pushPromptShown = true;
    if (await showPushPermissionPrompt(overlayContext, status)) {
      await _enablePush();
    }
  }

  Future<void> _enablePush() async {
    final push = _push;
    if (push == null) return;
    if (_pushPermission == PushPermissionStatus.denied) {
      // iOS shows the system prompt only once; after that only Settings can.
      await widget.pushPermissionProbe?.openSystemSettings();
      return;
    }
    await push.requestPermission();
    await _refreshPushPermission();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store = widget.store ?? SecureStore();
    _http = widget.httpClient ?? http.Client();
    final pushMessaging = widget.pushMessaging;
    if (pushMessaging != null) {
      _push = PushRegistration(
        pushMessaging,
        optIn: PushOptIn(
          enabled: () async => await _preferences?.pushEnabled() ?? false,
          enable: () async {
            await _preferences?.enablePush();
          },
        ),
      );
    }
    _boot();
  }

  Future<void> _boot() async {
    try {
      final installationId = await _installationId();
      _crashQueue =
          widget.crashQueue ?? AnonymousCrashQueue(_store, installationId);
      final preferences = LocalPreferences(_store, installationId);
      final themePreference = await preferences.theme();
      final onboardingComplete = await preferences.onboardingComplete();
      if (!mounted) return;
      setState(() {
        _preferences = preferences;
        _themePreference = themePreference;
        _onboardingComplete = onboardingComplete;
      });
      final transport = HttpApiTransport(widget.config.apiBaseUrl!, _http);
      final notificationCache = NotificationCache(_store, installationId);
      final basicCache = BasicCache(_store, installationId);
      final reportCache =
          DurablePrincipalOfficerReportCache(_store, installationId);
      late final BasicApi basicApi;
      late final SessionController session;
      session = SessionController(
        transport,
        _store,
        installationId,
        _ids,
        terminalPurge: () async {
          // Expire business projection before awaiting storage. Do not pop the
          // receipt route or dispose its owner during its intentional clear.
          if (mounted && identical(_session, session)) {
            _authEpoch++;
            _basicLoadOperation = null;
            _retirePendingReview(popRoutes: false);
            _identityLink?.retireLocalPresentation();
            setState(() {
              _basicLoadInProgress = false;
              person = null;
              games = const [];
              lastSyncedAt = null;
              principalProvenance = null;
              cacheSessionAggregate = null;
              state = AuthViewState.loggedOut;
            });
            final notifications = _notificationController;
            _notificationController = null;
            await notifications?.invalidate();
          }
          _push?.detach();
          await basicCache.clear();
          await notificationCache.clear();
          await reportCache.clearInstallation();
          await basicApi.clearPendingAttendanceIntents();
          await basicApi.clearPendingProfileIntents();
          unawaited(_confirmDeletionCompleted());
        },
      );
      final line =
          widget.lineLogin ?? NativeLineLogin(widget.config.lineChannelId!);
      final google = NativeGoogleLogin(
        nativePlatformName(defaultTargetPlatform) ?? '',
        widget.config.googleClientId!,
        widget.config.googleServerClientId!,
      );
      final apple = defaultTargetPlatform == TargetPlatform.iOS
          ? const NativeAppleLogin()
          : null;
      _session = session;
      _line = line;
      _google = google;
      _identityLink = IdentityLinkController(
        transport: transport,
        credentials: NativeIdentityCredentialPort(line, google, apple),
        installationId: installationId,
        ids: _ids,
        session: session,
        onRecovered: () async {
          // The pending page is over; close it before the App opens dialogs.
          if (_pendingReviewClient != null) _retirePendingReview();
          await _loadBasic();
        },
        googleOffered: widget.config.googleSignInOffered,
        onTerminalSession: () => _showFailure(const SessionExpiredException()),
      );
      basicApi = BasicApi(session, _store, installationId, _ids);
      _api = basicApi;
      _cache = basicCache;
      _notificationCache = notificationCache;
      _reportCache = reportCache;
      _login = LoginCoordinator(line, transport, session, _ids, installationId);
      _googleLogin = GoogleLoginCoordinator(
        google,
        transport,
        session,
        _ids,
        installationId,
      );
      _reviewCodeLogin =
          ReviewCodeLoginCoordinator(transport, session, _ids, installationId);
      if (apple != null) {
        _appleLogin = AppleLoginCoordinator(
          apple,
          transport,
          session,
          _ids,
          installationId,
        );
      }
      _login!.addListener(_onLoginStateChanged);
      _googleLogin!.addListener(_onGoogleLoginStateChanged);
      _appleLogin?.addListener(_onAppleLoginStateChanged);
      unawaited(_push?.listenOpened(_onPushOpened));
      if (await _store.containsKey('logout-pending:$installationId')) {
        setState(() {
          state = AuthViewState.logoutPending;
          cacheSessionAggregate = null;
        });
        final aggregate = await completeTerminalLogout(
          session: session,
          basicCache: _cache!,
          notificationCache: notificationCache,
          reportCache: _reportCache!,
          api: _api!,
          line: line,
        );
        if (aggregate == null || !mounted) return;
        setState(() {
          state = AuthViewState.loggedOut;
          cacheSessionAggregate = aggregate;
        });
        return;
      }
      await session.refresh();
      await _loadBasic();
    } on Object catch (error) {
      await _showFailure(error);
    }
  }

  Future<String> _installationId() async {
    return ensureInstallationId(_store, _ids);
  }

  Future<void> _signIn() async {
    _authEpoch++;
    _basicLoadOperation = null;
    _basicLoadInProgress = false;
    _retirePendingReview();
    final platform = nativePlatformName(Theme.of(context).platform);
    if (platform == null) {
      setState(() => state = AuthViewState.unavailable);
      return;
    }
    final login = _login!;
    await login.login(platform);
    if (login.state == LoginState.authenticated) {
      // A LINE login that goes straight in belongs to a teammate the team
      // already knew from LINE: show the moving-over tour once per device.
      final preferences = _preferences;
      _lineWelcomePending =
          preferences != null && !await preferences.lineWelcomeSeen();
      final loaded = await _loadBasic();
      if (_lineWelcomePending) await _showLineWelcome(loaded);
    }
  }

  Future<void> _showLineWelcome(bool loaded) async {
    final navigator = _navigatorKey.currentState;
    if (!loaded || !mounted || navigator == null) {
      _lineWelcomePending = false;
      return;
    }
    await showLineWelcome(navigator);
    await _preferences?.markLineWelcomeSeen();
    _lineWelcomePending = false;
    if (mounted) await _refreshPushPermission(prompt: true);
  }

  Future<void> _signInGoogle() async {
    _authEpoch++;
    _basicLoadOperation = null;
    _basicLoadInProgress = false;
    _retirePendingReview();
    final platform = nativePlatformName(Theme.of(context).platform);
    if (platform == null) {
      setState(() => state = AuthViewState.unavailable);
      return;
    }
    final login = _googleLogin!;
    await login.login(platform);
    if (login.state == LoginState.authenticated) await _loadBasic();
  }

  Future<void> _signInApple() async {
    _authEpoch++;
    _basicLoadOperation = null;
    _basicLoadInProgress = false;
    _retirePendingReview();
    final platform = nativePlatformName(Theme.of(context).platform);
    final login = _appleLogin;
    if (platform != 'ios' || login == null) {
      setState(() => state = AuthViewState.unavailable);
      return;
    }
    await login.login('ios', online: state != AuthViewState.offline);
    if (login.state == LoginState.authenticated) await _loadBasic();
  }

  Future<void> _signInReviewCode() async {
    final login = _reviewCodeLogin;
    final platform = nativePlatformName(Theme.of(context).platform);
    final navigator = _navigatorKey.currentState;
    if (login == null || platform == null || navigator == null) return;
    final outcome = await showDialog<ReviewCodeOutcome>(
      context: navigator.overlay!.context,
      builder: (_) => ReviewCodeDialog(
        onSubmit: (code) async {
          _authEpoch++;
          _basicLoadOperation = null;
          _basicLoadInProgress = false;
          _retirePendingReview(popRoutes: false);
          return login.login(code, platform);
        },
      ),
    );
    if (!mounted || outcome == null) return;
    switch (outcome) {
      case ReviewCodeOutcome.authenticated:
        await _loadBasic();
      case ReviewCodeOutcome.identityPending:
        setState(() => state = AuthViewState.identityPending);
        if (login.pendingReview != null) _openPendingReview();
      case ReviewCodeOutcome.accountUnavailable:
        setState(() => state = AuthViewState.accountUnavailable);
      default:
        break;
    }
  }

  void _onAppleLoginStateChanged() {
    final login = _appleLogin;
    if (!mounted || login == null) return;
    final next = switch (login.state) {
      LoginState.providerActive => AuthViewState.providerActive,
      LoginState.exchanging => AuthViewState.exchanging,
      LoginState.cancelled => AuthViewState.cancelled,
      LoginState.unavailable => AuthViewState.unavailable,
      LoginState.offline => AuthViewState.offline,
      LoginState.recoverableError ||
      LoginState.timeoutResolved =>
        AuthViewState.recoverableError,
      LoginState.timeoutUnresolved => AuthViewState.timeoutUnresolved,
      LoginState.identityPending => AuthViewState.identityPending,
      LoginState.accountUnavailable => AuthViewState.accountUnavailable,
      LoginState.authenticated || LoginState.idle => state,
      LoginState.error ||
      LoginState.stale ||
      LoginState.duplicate =>
        AuthViewState.contractError,
    };
    setState(() => state = next);
    if (next == AuthViewState.identityPending && login.pendingReview != null) {
      _openPendingReview();
    } else if (next != AuthViewState.identityPending) {
      _retirePendingReview();
    }
  }

  void _onGoogleLoginStateChanged() {
    final login = _googleLogin;
    if (!mounted || login == null) return;
    final next = googleLoginAuthViewState(login.state, state);
    setState(() => state = next);
    if (next == AuthViewState.identityPending && login.pendingReview != null) {
      _openPendingReview();
    } else if (next != AuthViewState.identityPending) {
      _retirePendingReview();
    }
  }

  void _onLoginStateChanged() {
    final login = _login;
    if (!mounted || login == null) return;
    final next = switch (login.state) {
      LoginState.providerActive => AuthViewState.providerActive,
      LoginState.exchanging => AuthViewState.exchanging,
      LoginState.cancelled => AuthViewState.cancelled,
      LoginState.unavailable => AuthViewState.unavailable,
      LoginState.timeoutUnresolved => AuthViewState.timeoutUnresolved,
      LoginState.timeoutResolved => AuthViewState.recoverableError,
      LoginState.identityPending => AuthViewState.identityPending,
      LoginState.accountUnavailable => AuthViewState.accountUnavailable,
      // _loadBasic owns the authenticated transition after /me and games load.
      LoginState.authenticated => state,
      LoginState.error ||
      LoginState.stale ||
      LoginState.duplicate =>
        AuthViewState.contractError,
      LoginState.idle => state,
      LoginState.recoverableError => AuthViewState.recoverableError,
      LoginState.offline => AuthViewState.offline,
    };
    setState(() => state = next);
    if (next == AuthViewState.identityPending && login.pendingReview != null) {
      _openPendingReview();
    } else if (next != AuthViewState.identityPending) {
      _retirePendingReview();
    }
  }

  /// The pending applicant's pushes: say what happened and lead to sign-in.
  void _onPushOpened(Map<String, String> data) {
    final notice = pendingPushNotice(data['type']);
    if (notice != null) _showPendingNotice(notice);
  }

  void _showPendingNotice(({String key, String title, String body}) notice) {
    if (!mounted || state == AuthViewState.authenticated) return;
    if (state == AuthViewState.identityPending) _retirePendingReview();
    final overlayContext = _navigatorKey.currentState?.overlay?.context;
    if (overlayContext == null || !overlayContext.mounted) return;
    unawaited(showDialog<void>(
      context: overlayContext,
      builder: (context) => AlertDialog(
        key: ValueKey(notice.key),
        title: Text(notice.title),
        content: Text(notice.body),
        actions: [
          FilledButton(
            key: ValueKey('${notice.key}-login'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('去登入'),
          ),
        ],
      ),
    ));
  }

  void _openPendingReview() {
    final credential = pendingReviewCredential(
      _login,
      _googleLogin,
      _appleLogin,
      _reviewCodeLogin,
    );
    if (credential == null || !mounted) return;
    final client = PendingReviewClient(
      HttpApiTransport(widget.config.apiBaseUrl!, _http),
      credential,
      _ids,
    );
    _pendingReviewClient = client;
    final push = _push;
    final platform = _permissionReporter.platform;
    _navigatorKey.currentState?.push(MaterialPageRoute<void>(
      builder: (_) => PendingReviewPage(
        client: client,
        onEnded: () => _showPendingNotice(pendingReviewEndedNotice),
        onLinkExistingLine:
            _appleLogin?.pendingAssertion == null || _identityLink == null
                ? null
                : _linkPendingAppleToLine,
        onNotifyMe: push == null || platform.isEmpty
            ? null
            : () async {
                final token = await push.activationToken();
                if (token == null) return false;
                final ok = await client.registerActivationPush(
                  installationId: await _installationId(),
                  platform: platform,
                  token: token,
                );
                if (ok) unawaited(push.listenOpened(_onPushOpened));
                return ok;
              },
      ),
    ));
  }

  /// A new Apple sign-in that belongs to someone who already uses LINE: one
  /// more LINE sign-in proves it, and the App opens as their own account.
  Future<String?> _linkPendingAppleToLine() async {
    const retry = '這次沒有完成，你的申請還在。可以再按一次；還是不行的話，先離開，再用 Apple 登入一次。';
    final controller = _identityLink;
    final assertion = _appleLogin?.pendingAssertion;
    if (controller == null || assertion == null) return retry;
    final epoch = _authEpoch;
    controller.retireLocalPresentation();
    await controller.begin(LoginProvider.apple,
        recovery: true, assertion: assertion);
    await controller.prove(LoginProvider.line);
    if (!mounted || epoch != _authEpoch) {
      await controller.cancel();
      return null;
    }
    if (controller.stage != IdentityLinkStage.proofReady) {
      return controller.failure == IdentityLinkFailure.accountNotFound
          ? '這個 LINE 帳號還沒對應到隊員資料。請在下面留言說你是誰，幹部會幫你處理。'
          : retry;
    }
    final name = controller.safeSummary?['display_name'];
    final overlayContext = _navigatorKey.currentState?.overlay?.context;
    if (overlayContext == null || !overlayContext.mounted) return retry;
    final confirmed = await showDialog<bool>(
      context: overlayContext,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('existing-member-confirm'),
        title: const Text('找到你的帳號了 🎉'),
        content: Text('要把 Apple 登入加到「$name」嗎？'),
        actions: [
          TextButton(
            key: const ValueKey('existing-member-confirm-no'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('這不是我'),
          ),
          FilledButton(
            key: const ValueKey('existing-member-confirm-yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('加上，開始使用'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || epoch != _authEpoch) {
      await controller.cancel();
      return null;
    }
    await controller.confirm(recovery: true, platform: 'ios');
    return controller.stage == IdentityLinkStage.completed ? null : retry;
  }

  void _retirePendingReview({bool popRoutes = true}) {
    _login?.retirePendingReview();
    _googleLogin?.retirePendingReview();
    _appleLogin?.retirePendingReview();
    _reviewCodeLogin?.retirePendingReview();
    _pendingReviewClient?.retire();
    _pendingReviewClient = null;
    if (popRoutes) {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
  }

  Future<void> _openIdentityRecovery() async {
    final controller = _identityLink;
    final platform = nativePlatformName(Theme.of(context).platform);
    if (controller == null || platform == null || !mounted) return;
    final result = await _navigatorKey.currentState?.push<IdentityLinkStage>(
      MaterialPageRoute<IdentityLinkStage>(
        builder: (_) => IdentityRecoveryPage(
          controller: controller,
          platform: platform,
        ),
      ),
    );
    if (mounted && result == IdentityLinkStage.reauthenticationRequired) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('登入方式已連結，請重新正常登入。')),
      );
    } else if (mounted && result == IdentityLinkStage.error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            controller.failure == IdentityLinkFailure.expired
                ? '連結流程已逾時，請重新開始。'
                : '連結流程失敗，請重新開始。',
          ),
        ),
      );
    }
  }

  Future<bool> _loadBasic() {
    final existingOperation = _basicLoadOperation;
    if (existingOperation != null) return existingOperation;

    _basicLoadInProgress = true;
    if (mounted) setState(() {});
    late final Future<bool> operation;
    operation = _loadBasicOnce().whenComplete(() {
      if (identical(_basicLoadOperation, operation)) {
        _basicLoadOperation = null;
        if (mounted) {
          setState(() => _basicLoadInProgress = false);
        } else {
          _basicLoadInProgress = false;
        }
      }
    });
    _basicLoadOperation = operation;
    return operation;
  }

  void _splitGamesByInvitation() {
    if (identical(_splitGames, games)) return;
    _splitGames = games;
    _invitedGames = [
      for (final game in games)
        if (game.invited) game
    ];
    _uninvitedGames = [
      for (final game in games)
        if (!game.invited) game
    ];
  }

  /// Reads the games again without any loading state. Unless the session has
  /// ended, a failure changes nothing on screen.
  Future<void> _refreshGames() async {
    final api = _api;
    final current = person;
    if (api == null ||
        current == null ||
        state != AuthViewState.authenticated ||
        _basicLoadOperation != null) {
      return;
    }
    final epoch = _authEpoch;
    final before = lastSyncedAt;
    // A full load that started or finished meanwhile is newer.
    bool stillCurrent() =>
        mounted &&
        epoch == _authEpoch &&
        state == AuthViewState.authenticated &&
        _basicLoadOperation == null &&
        lastSyncedAt == before;
    try {
      final loaded = await api.games();
      if (!stillCurrent()) return;
      final syncedAt = DateTime.now().toUtc();
      final committed = await _cache!.saveFenced(
        current,
        loaded,
        syncedAt,
        generation: epoch,
        isCurrent: () => epoch == _authEpoch,
      );
      if (!committed || !stillCurrent()) return;
      setState(() {
        if (jsonEncode(loaded) != jsonEncode(games)) games = loaded;
        lastSyncedAt = syncedAt;
      });
    } on Object catch (error) {
      if (isTerminalSessionFailure(error) && stillCurrent()) {
        await _handleProfileTerminalSession();
      }
    }
  }

  Future<bool> _loadBasicOnce() async {
    final epoch = _authEpoch;
    final operation = AuthOperationContext(epoch, person?.id);
    try {
      final loadedPerson = await _api!.me();
      if (!operation.matches(
        currentEpoch: _authEpoch,
        currentPersonId: person?.id,
      )) {
        return false;
      }
      final loadedGames = await _api!.games();
      if (epoch != _authEpoch) return false;
      final syncedAt = DateTime.now().toUtc();
      final previous = await _cache!.load();
      if (epoch != _authEpoch) return false;
      if ((person != null && person!.id != loadedPerson.id) ||
          (previous != null && previous.person.id != loadedPerson.id)) {
        await _identityLink?.personSwitch();
        _navigatorKey.currentState?.popUntil((route) => route.isFirst);
        if (epoch != _authEpoch) return false;
      }
      if (previous != null &&
          (previous.person.id != loadedPerson.id ||
              previous.person.accessLevel != loadedPerson.accessLevel ||
              previous.person.capabilities.length !=
                  loadedPerson.capabilities.length ||
              previous.person.capabilities.any((capability) =>
                  !loadedPerson.capabilities.contains(capability)))) {
        await _api!.clearPendingProfileIntents();
        if (epoch != _authEpoch) return false;
      }
      await reconcileFreshReportPrincipal(
        cache: _reportCache!,
        previous: previous?.person,
        current: loadedPerson,
      );
      if (epoch != _authEpoch) return false;
      await _notificationCache!.reconcileFreshPrincipal(
        previous?.person,
        loadedPerson,
      );
      if (epoch != _authEpoch) return false;
      if (_notificationController?.principal.id != loadedPerson.id) {
        await _notificationController?.invalidate();
        _notificationController = null;
      }
      if (!loadedPerson.canReadNotifications) {
        await _notificationController?.invalidate();
        _notificationController = null;
      }
      final committed = await _cache!.saveFenced(
        loadedPerson,
        loadedGames,
        syncedAt,
        generation: epoch,
        isCurrent: () => epoch == _authEpoch,
      );
      if (!committed) return false;
      final aggregate = await _observeCacheSessionAggregate();
      if (!mounted || epoch != _authEpoch) return false;
      setState(() {
        person = loadedPerson;
        games = loadedGames;
        lastSyncedAt = syncedAt;
        principalProvenance = PrincipalProvenance.freshServer;
        cacheSessionAggregate = aggregate;
        state = AuthViewState.authenticated;
      });
      if (_deletionCompleted) unawaited(_dismissDeletionCompleted());
      final push = _push;
      final session = _session;
      if (push != null && session != null) unawaited(push.attach(session));
      unawaited(_refreshPushPermission(prompt: true));
      return true;
    } on Object catch (error) {
      if (epoch != _authEpoch) return false;
      await _showFailure(error);
      return false;
    }
  }

  Future<void> _showFailure(Object error) async {
    final cached = _cache == null ? null : await _cache!.load();
    final classified = classifyFailure(error, hasCache: cached != null);
    if (classified == AuthViewState.sessionExpired) {
      _authEpoch++;
      _retirePendingReview();
      await _identityLink?.terminal();
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      await _api?.clearPendingProfileIntents();
      await _cache?.clear();
    }
    if (classified == AuthViewState.sessionExpired && cached != null) {
      await _reportCache?.clearPrincipal(cached.person.id);
    }
    if (classified == AuthViewState.sessionExpired) {
      await _notificationController?.invalidate();
      _notificationController = null;
      await _notificationCache?.clear();
    }
    final aggregate = await _observeCacheSessionAggregate();
    if (!mounted) return;
    setState(() {
      if (classified == AuthViewState.offline) {
        person = cached!.person;
        games = cached.games;
        lastSyncedAt = cached.lastSyncedAt;
        principalProvenance = PrincipalProvenance.offlineCache;
        state = AuthViewState.offline;
      } else {
        person = null;
        games = const [];
        lastSyncedAt = null;
        principalProvenance = null;
        state = classified;
      }
      cacheSessionAggregate = aggregate;
    });
    if (classified == AuthViewState.loggedOut) {
      unawaited(_confirmDeletionCompleted());
    }
  }

  /// Deletion signs this device out, so the sign-in screen confirms it.
  Future<void> _confirmDeletionCompleted() async {
    final id = await _preferences?.deletionRequestId();
    if (id == null || !mounted) return;
    final completed = await accountDeletionCompleted(
        HttpApiTransport(widget.config.apiBaseUrl!, _http), id);
    if (!completed || !mounted || state == AuthViewState.authenticated) return;
    setState(() => _deletionCompleted = true);
  }

  Future<void> _dismissDeletionCompleted() async {
    setState(() => _deletionCompleted = false);
    await _preferences?.clearDeletionRequestId();
  }

  Future<void> _logout() => runBasicLogoutIfAllowed(
        state: state,
        basicLoadInProgress: _basicLoadInProgress,
        logout: _performLogout,
      );

  Future<void> _performLogout() async {
    _authEpoch++;
    _retirePendingReview();
    await _identityLink?.terminal();
    await _notificationController?.invalidate();
    _notificationController = null;
    try {
      await _google?.logout();
    } on Object {
      // Local app-session terminal state must not be blocked by provider UI.
    }
    setState(() {
      state = AuthViewState.logoutPending;
      cacheSessionAggregate = null;
    });
    final aggregate = await completeTerminalLogout(
      session: _session!,
      basicCache: _cache!,
      notificationCache: _notificationCache!,
      reportCache: _reportCache!,
      api: _api!,
      line: _line!,
    );
    if (aggregate == null || !mounted) return;
    setState(() {
      person = null;
      games = const [];
      principalProvenance = null;
      cacheSessionAggregate = aggregate;
      state = AuthViewState.loggedOut;
    });
  }

  Future<CacheSessionAggregate?> _observeCacheSessionAggregate() {
    if (!DebugCacheSessionComposition.shouldRender(
      debugBuild: kDebugMode,
      diagnosticEnabled: widget.diagnosticEnabled,
      aggregatePresent: true,
    )) {
      return Future.value();
    }
    final session = _session;
    final basicCache = _cache;
    final reportCache = _reportCache;
    final api = _api;
    if (session == null ||
        basicCache == null ||
        reportCache == null ||
        api == null) {
      return Future.value();
    }
    return CacheSessionAggregateProducer.observe(
      session: session,
      basicCache: basicCache,
      reportCache: reportCache,
      api: api,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _login?.removeListener(_onLoginStateChanged);
    _login?.dispose();
    _googleLogin?.removeListener(_onGoogleLoginStateChanged);
    _googleLogin?.dispose();
    _appleLogin?.removeListener(_onAppleLoginStateChanged);
    _appleLogin?.dispose();
    unawaited(_push?.dispose());
    _http.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _splitGamesByInvitation();
    return _buildApp(context);
  }

  Widget _buildApp(BuildContext context) => MaterialApp(
        navigatorKey: _navigatorKey,
        title: '臺大校友比賽報你知',
        builder: (context, child) =>
            ReportReminderHost(child: child ?? const SizedBox.shrink()),
        locale: const Locale('zh', 'TW'),
        supportedLocales: const [Locale('zh', 'TW')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        themeMode: _themePreference.themeMode,
        home: _onboardingComplete == false
            ? OnboardingPage(
                onComplete: _completeOnboarding,
                supportAction: const SupportAppInfoAction(),
              )
            : state == AuthViewState.authenticated ||
                    state == AuthViewState.offline
                ? Scaffold(
                    appBar: AppBar(
                      title: const Text('隊務系統'),
                      actions: const [SupportAppInfoAction()],
                    ),
                    body: DebugCacheSessionComposition(
                      aggregate: cacheSessionAggregate,
                      diagnosticEnabled: widget.diagnosticEnabled,
                      child: BasicGamesView(
                        api: _api!,
                        person: person!,
                        games: _invitedGames,
                        uninvitedGames: _uninvitedGames,
                        online: state == AuthViewState.authenticated,
                        lastSyncedAt: lastSyncedAt!,
                        principalProvenance: principalProvenance,
                        reportCache: _reportCache,
                        notificationController:
                            _notificationControllerFor(person!),
                        onRefresh: _loadBasic,
                        onQuietRefresh: _refreshGames,
                        onPersonUpdated: _profileUpdateCallback(),
                        onProfileTerminalSession: _handleProfileTerminalSession,
                        onOpenSettings: _openSettings,
                        identityLink: _identityLink,
                        platform:
                            nativePlatformName(Theme.of(context).platform),
                        deletionClient: _deletionClientFor(),
                        onLogout: _logout,
                        pushPermission: _pushPermission,
                        onEnablePush: _push == null ? null : _enablePush,
                        notificationPreference:
                            SessionNotificationPreferenceClient(_api!.session),
                        attendancePause:
                            SessionAttendancePauseClient(_api!.session),
                        membershipAdmin:
                            SessionMembershipAdminClient(_api!.session),
                        eventManagement: SessionEventManagementClient(
                            _api!.session,
                            loadGames: _api!.games),
                        manualGames: SessionManualGameClient(_api!.session),
                      ),
                    ),
                  )
                : Scaffold(
                    backgroundColor: appBrandNavy,
                    appBar: AppBar(
                      backgroundColor: appBrandNavy,
                      foregroundColor: Colors.white,
                      surfaceTintColor: Colors.transparent,
                      actions: const [SupportAppInfoAction()],
                    ),
                    body: DebugCacheSessionComposition(
                      aggregate: cacheSessionAggregate,
                      diagnosticEnabled: widget.diagnosticEnabled,
                      child: SignInScreen(
                        status: _deletionCompleted &&
                                (state == AuthViewState.loggedOut ||
                                    state == AuthViewState.sessionExpired)
                            ? AccountDeletionCompletedNotice(
                                onDismiss: _dismissDeletionCompleted)
                            : AuthStatePanel(
                                state: state,
                                compact: true,
                                onRecoverIdentity: shouldOfferIdentityRecovery(
                                        state: state,
                                        pendingReviewCredential:
                                            pendingReviewCredential(
                                                _login,
                                                _googleLogin,
                                                _appleLogin,
                                                _reviewCodeLogin))
                                    ? _openIdentityRecovery
                                    : null,
                              ),
                        actions: LoginActionButton(
                          state: state,
                          onLogin: _login == null ? null : _signIn,
                          onGoogleLogin: _googleLogin == null ||
                                  !widget.config.googleSignInOffered
                              ? null
                              : _signInGoogle,
                          onAppleLogin:
                              _appleLogin == null ? null : _signInApple,
                          onReviewCodeLogin: _reviewCodeLogin == null
                              ? null
                              : _signInReviewCode,
                        ),
                      ),
                    ),
                  ),
      );

  Future<void> _completeOnboarding() async {
    await _preferences!.completeOnboarding();
    if (mounted) setState(() => _onboardingComplete = true);
  }

  void _openSettings() {
    // This state builds the MaterialApp, so its own context has no Navigator.
    _navigatorKey.currentState?.push(MaterialPageRoute<void>(
      builder: (_) => LocalPreferencesPage(
        preferences: _preferences!,
        crashQueue: _crashQueue,
        permissions: NotificationPermissionActions(
          _push == null
              ? widget.permissionPort
              : _RootPermissionPort(
                  request: () async {
                    final granted = await _push!.requestPermission();
                    await _refreshPushPermission();
                    return granted;
                  },
                  open: () async =>
                      widget.pushPermissionProbe?.openSystemSettings(),
                ),
        ),
        pushAvailable: _push != null,
        onThemeChanged: (value) => setState(() => _themePreference = value),
      ),
    ));
  }

  AccountDeletionPort? _deletionClientFor() {
    final session = _session;
    if (session == null) return null;
    final existing = _deletionClient;
    if (existing != null &&
        identical(existing.session, session) &&
        _deletionGeneration == session.generation) {
      return existing;
    }
    _deletionGeneration = session.generation;
    return _deletionClient = AccountDeletionClient(
      session,
      isOnline: () => mounted && state == AuthViewState.authenticated,
      onReceipt: (id) async => _preferences?.saveDeletionRequestId(id),
    );
  }

  NotificationCenterController? _notificationControllerFor(Person principal) {
    if (!principal.canReadNotifications ||
        _session == null ||
        _notificationCache == null) {
      return null;
    }
    final existing = _notificationController;
    if (existing != null && existing.principal.id == principal.id) {
      return existing;
    }
    return _notificationController = NotificationCenterController(
      client: NotificationApi(_session!),
      cache: _notificationCache!,
      principal: principal,
      onTerminalSession: _handleNotificationTerminalSession,
    );
  }

  Future<void> Function(Person) _profileUpdateCallback() {
    final epoch = _authEpoch;
    return (refreshed) => _applyProfileMutation(refreshed, epoch);
  }

  Future<void> _applyProfileMutation(Person refreshed, int epoch) async {
    final current = person;
    if (epoch != _authEpoch ||
        state != AuthViewState.authenticated ||
        current == null ||
        current.id != refreshed.id ||
        !mounted) {
      return;
    }
    // Reconcile the root projection and its principal-scoped cache together.
    await reconcileFreshReportPrincipal(
      cache: _reportCache!,
      previous: current,
      current: refreshed,
    );
    if (!_profileContextMatches(epoch, current.id)) return;
    await _notificationCache!.reconcileFreshPrincipal(current, refreshed);
    if (!_profileContextMatches(epoch, current.id)) return;
    final capabilityChanged = current.accessLevel != refreshed.accessLevel ||
        current.capabilities.length != refreshed.capabilities.length ||
        current.capabilities
            .any((capability) => !refreshed.capabilities.contains(capability));
    if (!refreshed.canReadNotifications || capabilityChanged) {
      await _api!.clearPendingProfileIntents();
      if (!_profileContextMatches(epoch, current.id)) return;
      await _notificationController?.invalidate();
      _notificationController = null;
      if (!_profileContextMatches(epoch, current.id)) return;
    }
    final committed = await _cache!.saveFenced(
      refreshed,
      games,
      lastSyncedAt!,
      generation: epoch,
      isCurrent: () => _profileContextMatches(epoch, current.id),
    );
    if (!committed) return;
    if (!mounted ||
        epoch != _authEpoch ||
        state != AuthViewState.authenticated ||
        person?.id != refreshed.id) {
      return;
    }
    setState(() => person = refreshed);
  }

  bool _profileContextMatches(int epoch, String personId) =>
      mounted &&
      AuthOperationContext(epoch, personId).matches(
        currentEpoch: _authEpoch,
        currentPersonId: person?.id,
      ) &&
      state == AuthViewState.authenticated &&
      person?.id == personId;

  void _handleNotificationTerminalSession() {
    _authEpoch++;
    _retirePendingReview();
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    _showFailure(const SessionExpiredException());
  }

  Future<void> _handleProfileTerminalSession() =>
      _showFailure(const SessionExpiredException());
}

class LoginActionButton extends StatelessWidget {
  const LoginActionButton({
    super.key,
    required this.state,
    required this.onLogin,
    this.onGoogleLogin,
    this.onAppleLogin,
    this.onReviewCodeLogin,
  });
  final AuthViewState state;
  final VoidCallback? onLogin;
  final VoidCallback? onGoogleLogin;
  final VoidCallback? onAppleLogin;

  /// A quiet entry for App Store review (described in the review notes).
  final VoidCallback? onReviewCodeLogin;

  static const _retryableStates = {
    AuthViewState.loggedOut,
    AuthViewState.cancelled,
    AuthViewState.identityPending,
    AuthViewState.accountUnavailable,
    AuthViewState.sessionExpired,
    AuthViewState.recoverableError,
  };

  static const _lineGreen = Color(0xff06c755);

  @override
  Widget build(BuildContext context) {
    if (!_retryableStates.contains(state)) return const SizedBox.shrink();
    final tokens = context.appTokens;
    const shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)));
    const size = Size.fromHeight(52);
    final outlined = OutlinedButton.styleFrom(
      minimumSize: size,
      shape: shape,
      foregroundColor: tokens.text,
      backgroundColor: tokens.surface,
      side: BorderSide(color: tokens.border),
    );
    return SizedBox(
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Tooltip(
            message: 'LINE 登入',
            child: FilledButton.icon(
              key: const ValueKey('line-login'),
              onPressed: onLogin,
              style: FilledButton.styleFrom(
                minimumSize: size,
                shape: shape,
                backgroundColor: _lineGreen,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.chat_bubble_rounded),
              label: const Text('使用 LINE 登入',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          if (onGoogleLogin != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('google-login'),
              onPressed: onGoogleLogin,
              style: outlined,
              icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
              label: const Text('Google 登入'),
            ),
          ],
          if (onAppleLogin != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('apple-login'),
              onPressed: onAppleLogin,
              style: outlined,
              icon: const Icon(Icons.apple),
              label: const Text('使用 Apple 登入'),
            ),
          ],
          if (onReviewCodeLogin != null) ...[
            const SizedBox(height: 4),
            TextButton(
              key: const ValueKey('review-code-login'),
              onPressed: onReviewCodeLogin,
              style: TextButton.styleFrom(foregroundColor: tokens.muted),
              child: const Text('審核碼登入'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Asks for a review code and signs in with it. The code stays in this
/// dialog's text field only; errors never repeat it.
class ReviewCodeDialog extends StatefulWidget {
  const ReviewCodeDialog({super.key, required this.onSubmit});

  final Future<ReviewCodeOutcome> Function(String code) onSubmit;

  @override
  State<ReviewCodeDialog> createState() => _ReviewCodeDialogState();
}

class _ReviewCodeDialogState extends State<ReviewCodeDialog> {
  final _code = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final outcome = await widget.onSubmit(_code.text);
    if (!mounted) return;
    final message = switch (outcome) {
      ReviewCodeOutcome.wrongCode => '審核碼不正確，請再確認一次。',
      ReviewCodeOutcome.notOffered => '目前未開放審核碼登入。',
      ReviewCodeOutcome.invalid => '審核碼格式不正確。',
      ReviewCodeOutcome.error => '暫時無法登入，請稍後再試。',
      _ => null,
    };
    if (message == null) {
      Navigator.of(context).pop(outcome);
      return;
    }
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('審核碼登入'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('供 App 審核使用。請輸入提供給你的審核碼。'),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('review-code-input'),
              controller: _code,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              maxLength: 256,
              decoration: InputDecoration(
                labelText: '審核碼',
                errorText: _error,
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (!_busy && _code.text.trim().isNotEmpty) _submit();
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('review-code-submit'),
            onPressed: _busy || _code.text.trim().isEmpty ? null : _submit,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.4))
                : const Text('登入'),
          ),
        ],
      );
}

/// The signed-out home: a navy scoreboard band with the crest, and a sheet
/// holding the auth status and the sign-in buttons.
class SignInScreen extends StatelessWidget {
  const SignInScreen({super.key, required this.status, required this.actions});

  final Widget status;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    return ColoredBox(
      color: appBrandNavy,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Column(children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const AppTeamLogo(size: 168),
                        const SizedBox(height: 18),
                        Text('臺大校友比賽報你知',
                            key: const ValueKey('sign-in-title'),
                            textAlign: TextAlign.center,
                            style: textTheme.headlineSmall?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text('賽程、出席回覆與隊務通知，都在這裡。',
                            textAlign: TextAlign.center,
                            style: textTheme.bodyMedium
                                ?.copyWith(color: tokens.heroMuted)),
                      ],
                    ),
                  ),
                ),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: tokens.canvas,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(28)),
                    border: const Border(
                        top: BorderSide(color: appBrandGold, width: 3)),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
                  child: SafeArea(
                    top: false,
                    child: Column(children: [
                      status,
                      const SizedBox(height: 18),
                      actions,
                      const SizedBox(height: 14),
                      Text('限球隊成員使用；第一次登入需等待幹部確認身分。',
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall
                              ?.copyWith(color: tokens.muted)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class DisplayNamePage extends StatefulWidget {
  const DisplayNamePage({
    super.key,
    required this.api,
    required this.person,
    this.onUpdated,
    this.onTerminalSession,
  });
  final BasicApi api;
  final Person person;
  final Future<void> Function(Person person)? onUpdated;
  final Future<void> Function()? onTerminalSession;
  @override
  State<DisplayNamePage> createState() => _DisplayNamePageState();
}

class _DisplayNamePageState extends State<DisplayNamePage> {
  late final TextEditingController _name =
      TextEditingController(text: widget.person.displayName);
  bool _saving = false;
  String? _message;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = _name.text.trim();
    if (value.isEmpty || value.length > 120) {
      setState(() => _message = '顯示名稱必須為 1 到 120 個字元。');
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final result = await widget.api.updateDisplayName(
        value,
        personId: widget.person.id,
      );
      await widget.onUpdated?.call(result.person);
      if (mounted) Navigator.of(context).pop();
    } on ProfileMutationUncertainException {
      if (mounted) setState(() => _message = '結果尚未確認；請使用相同名稱重試。');
    } on SessionExpiredException {
      await widget.onTerminalSession?.call();
    } on ApiError catch (error) {
      if (error.code == ApiErrorCode.unauthenticated ||
          error.code == ApiErrorCode.sessionExpired) {
        await widget.onTerminalSession?.call();
      } else if (mounted) {
        setState(() => _message = '無法更新顯示名稱，請稍後重試。');
      }
    } on Object {
      if (mounted) setState(() => _message = '無法更新顯示名稱，請稍後重試。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('編輯顯示名稱')),
        body: Padding(
          padding: const EdgeInsets.all(AppSpacing.regular),
          child: Column(children: [
            TextField(
                controller: _name,
                maxLength: 120,
                autofocus: true,
                decoration: const InputDecoration(labelText: '顯示名稱')),
            if (_message != null) Text(_message!),
            const SizedBox(height: AppSpacing.regular),
            FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '儲存中…' : '儲存')),
          ]),
        ),
      );
}

class _RootPermissionPort implements NotificationPermissionPort {
  const _RootPermissionPort({required this.request, required this.open});

  final Future<bool> Function() request;
  final Future<void> Function() open;

  @override
  Future<bool> requestPermission() => request();

  @override
  Future<void> openSystemSettings() => open();
}

class BasicGamesView extends StatefulWidget {
  const BasicGamesView({
    super.key,
    required this.api,
    required this.person,
    required this.games,
    required this.online,
    required this.lastSyncedAt,
    this.principalProvenance,
    this.reportCache,
    this.publishingClient,
    this.notificationController,
    this.onRefresh,
    this.onQuietRefresh,
    this.refreshClock = DateTime.now,
    this.onPersonUpdated,
    this.onProfileTerminalSession,
    this.onOpenSettings,
    this.identityLink,
    this.platform,
    this.diagnosticEnabled = true,
    this.deletionClient,
    this.memberActionClock,
    this.onLogout,
    this.pushPermission,
    this.onEnablePush,
    this.pushPermissionClient,
    this.recipientDirectory,
    this.membershipAdmin,
    this.eventManagement,
    this.manualGames,
    this.uninvitedGames = const [],
    this.notificationPreference,
    this.attendancePause,
  });
  final BasicApi api;
  final Person person;
  final List<Game> games;
  final bool online;
  final DateTime lastSyncedAt;
  final PrincipalProvenance? principalProvenance;
  final PrincipalOfficerReportCache? reportCache;
  final NotificationPublishingClient? publishingClient;
  final NotificationCenterController? notificationController;
  final Future<bool> Function()? onRefresh;

  /// Reads the games again in the background, keeping them on failure.
  final Future<void> Function()? onQuietRefresh;
  final DateTime Function() refreshClock;
  final Future<void> Function(Person person)? onPersonUpdated;
  final Future<void> Function()? onProfileTerminalSession;
  final VoidCallback? onOpenSettings;
  final IdentityLinkController? identityLink;
  final String? platform;
  final AccountDeletionPort? deletionClient;
  final DateTime Function()? memberActionClock;
  final Future<void> Function()? onLogout;
  final PushPermissionStatus? pushPermission;
  final Future<void> Function()? onEnablePush;
  final PushPermissionOverviewClient? pushPermissionClient;
  final NotificationRecipientDirectory? recipientDirectory;

  /// Administrator membership tools; asked once, when 我的 is first opened.
  final MembershipAdminClient? membershipAdmin;

  /// Officer event management; shown to officers and administrators.
  final EventManagementClient? eventManagement;

  /// Shown in the calendar only; kept apart from [games] so nothing else
  /// offers to open or reply to them.
  final List<Game> uninvitedGames;

  /// Adding games the league site does not list; same people as events.
  final ManualGameClient? manualGames;

  /// Where game invitations should reach this person. Null hides it.
  final NotificationPreferenceClient? notificationPreference;

  /// This person's own attendance reminder pause. Null hides it.
  final AttendancePauseClient? attendancePause;

  /// Test injection can disable the diagnostic, but cannot enable it in a
  /// release build because rendering is always additionally gated by
  /// [kDebugMode].
  final bool diagnosticEnabled;

  @override
  State<BasicGamesView> createState() => _BasicGamesViewState();
}

enum _HomeTab { home, schedule, reports, notifications, account }

class GameOfficerTools {
  const GameOfficerTools(this.person, this.cache, this.openLineup);

  final Person person;
  final PrincipalOfficerReportCache? cache;
  final void Function(Game game, LineupPlanningMode mode) openLineup;
}

class _BasicGamesViewState extends State<BasicGamesView>
    with WidgetsBindingObserver {
  static const _quietRefreshInterval = Duration(seconds: 15);
  late DateTime _gamesReadAt = widget.refreshClock();
  // Per tab, because each one reads its own list of events.
  late final Map<_HomeTab, DateTime> _eventsReadAt = {
    _HomeTab.home: _gamesReadAt
  };
  final Map<_HomeTab, int> _eventsRefresh = {};

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) _quietRefresh();
  }

  /// Brings the open tab up to date after it was away, at most once per
  /// interval.
  void _quietRefresh() {
    if (!widget.online) return;
    final now = widget.refreshClock();
    bool due(DateTime last) => now.difference(last) >= _quietRefreshInterval;
    if (due(_gamesReadAt)) {
      _gamesReadAt = now;
      unawaited(widget.onQuietRefresh?.call());
    }
    final tab = _selectedTab;
    if (tab != _HomeTab.home && tab != _HomeTab.schedule) return;
    final last = _eventsReadAt[tab];
    // The first visit reads the events by itself.
    if (last == null) {
      _eventsReadAt[tab] = now;
    } else if (due(last)) {
      _eventsReadAt[tab] = now;
      setState(() => _eventsRefresh[tab] = (_eventsRefresh[tab] ?? 0) + 1);
    }
  }

  GameOfficerTools? get _gameReportOpener =>
      widget.person.accessLevel != AccessLevel.basic &&
              widget.person.canReadAttendanceReport
          ? GameOfficerTools(widget.person, widget.reportCache, _openGameLineup)
          : null;

  void _openGameLineup(Game game, LineupPlanningMode mode) {
    if (!mounted || _gameReportOpener == null) return;
    Navigator.of(context).push(MaterialPageRoute<LineupDraft>(
        builder: (_) => CanonicalManagementReportsPage(
              api: widget.api,
              person: widget.person,
              games: [game],
              online: widget.online,
              cache: widget.reportCache,
              initialGameId: game.id,
              initialLineupMode: mode,
            )));
  }

  final _scrollController = ScrollController();
  late final _memberActionKey = GlobalKey<_MemberActionHomeState>();
  _HomeTab _selectedTab = _HomeTab.home;

  bool _isAdmin = false;
  bool _adminChecked = false;

  Future<void> _checkAdmin() async {
    final client = widget.membershipAdmin;
    if (_adminChecked || client == null || !widget.online) return;
    _adminChecked = true;
    try {
      final admin = await client.isAdmin();
      if (mounted && admin) setState(() => _isAdmin = true);
    } catch (_) {
      // Not knowing is the same as not being an administrator.
    }
  }

  NotificationPreference? _preference;
  bool _preferenceBusy = false;
  bool _appFirstAsked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Fixes the starting time now rather than at the first refresh.
    _eventsReadAt;
    widget.api.storedReplies.addListener(_askAppFirst);
  }

  bool? _attendancePaused;
  bool _attendancePauseBusy = false;

  Future<void> _loadAttendancePause() async {
    final client = widget.attendancePause;
    if (client == null || !widget.online) return;
    final personId = widget.person.id;
    try {
      final paused = await client.load();
      if (mounted && !_attendancePauseBusy && widget.person.id == personId) {
        setState(() => _attendancePaused = paused);
      }
    } on Object {
      // An older backend or a lost connection simply shows no switch.
    }
  }

  Future<void> _switchAttendancePause(bool value) async {
    final personId = widget.person.id;
    setState(() => _attendancePauseBusy = true);
    try {
      final paused = await widget.attendancePause!.choose(value);
      if (mounted && widget.person.id == personId) {
        setState(() => _attendancePaused = paused);
      }
    } on Object {
      _showPreferenceMessage('暫時沒辦法儲存，請稍後再試。');
    } finally {
      if (mounted) setState(() => _attendancePauseBusy = false);
    }
  }

  Future<void> _loadPreference() async {
    final client = widget.notificationPreference;
    if (client == null || !widget.online) return;
    final personId = widget.person.id;
    try {
      final loaded = await client.load();
      if (mounted && !_preferenceBusy && widget.person.id == personId) {
        setState(() => _preference = loaded);
      }
    } on Object {
      // An older backend or a lost connection simply shows no switch.
    }
  }

  /// Stores a choice and reports whether the server has it.
  Future<bool> _choosePreference(NotificationPreferenceChoice choice) async {
    final client = widget.notificationPreference;
    if (client == null || _preferenceBusy) return false;
    final personId = widget.person.id;
    setState(() => _preferenceBusy = true);
    try {
      final stored = await client.choose(choice);
      if (mounted && widget.person.id == personId) {
        setState(() => _preference = stored);
      }
      return true;
    } on Object {
      return false;
    } finally {
      if (mounted) setState(() => _preferenceBusy = false);
    }
  }

  void _showPreferenceMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// After a stored game reply, offers App-first invitations to people whose
  /// notifications are on. Never touches the reply itself.
  Future<void> _askAppFirst() async {
    if (_appFirstAsked ||
        widget.notificationPreference == null ||
        widget.pushPermission != PushPermissionStatus.granted) {
      return;
    }
    _appFirstAsked = true;
    final personId = widget.person.id;
    await _loadPreference();
    // Let the reply sheet close first, or it would close this question.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || widget.person.id != personId) return;
    final preference = _preference;
    if (preference == null) {
      // Not known this time; the next reply may try again.
      _appFirstAsked = false;
      return;
    }
    if (!preference.shouldAsk) return;
    final accepted = await showAppFirstQuestion(context);
    if (!mounted || widget.person.id != personId) return;
    final stored = await _choosePreference(accepted
        ? NotificationPreferenceChoice.appFirst
        : NotificationPreferenceChoice.later);
    if (accepted) {
      _showPreferenceMessage(
          stored ? '設定好了 👌 想改回來，到「我的」就可以。' : '暫時沒辦法儲存，請稍後到「我的」再試。');
    }
  }

  Future<void> _switchAppFirst(bool value) async {
    final stored = await _choosePreference(value
        ? NotificationPreferenceChoice.appFirst
        : NotificationPreferenceChoice.line);
    if (!stored) _showPreferenceMessage('暫時沒辦法儲存，請稍後再試。');
  }

  Widget? _appFirstTile(BuildContext context) {
    final preference = _preference;
    final permission = widget.pushPermission;
    if (preference == null || !widget.online) return null;
    final granted = permission == PushPermissionStatus.granted;
    final needsPush = permission?.needsAttention ?? false;
    // A phone that cannot receive pushes can only turn the choice off.
    if (!granted && !needsPush && !preference.appFirst) return null;
    final tokens = context.appTokens;
    return ListTile(
      key: const ValueKey('app-first-entry'),
      contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: tokens.canvas,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.notifications_active_outlined,
            size: 21, color: tokens.hero),
      ),
      title: Text('比賽邀請以 App 為主',
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(color: tokens.text, fontWeight: FontWeight.w700)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              needsPush
                  ? '要先開啟通知，才能以 App 為主。'
                  : '開啟後，會慢慢減少重複的 LINE 邀請。App 收不到通知時，會改用 LINE 提醒你。',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: tokens.muted)),
          if (needsPush && widget.onEnablePush != null)
            TextButton(
              key: const ValueKey('app-first-enable-push'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => widget.onEnablePush!(),
              child: const Text('開啟通知'),
            ),
        ],
      ),
      trailing: Switch(
        key: const ValueKey('app-first-switch'),
        value: preference.appFirst,
        onChanged: _preferenceBusy || (!granted && !preference.appFirst)
            ? null
            : _switchAppFirst,
      ),
    );
  }

  void _selectTab(_HomeTab tab) {
    if (tab == _HomeTab.account) {
      _checkAdmin();
      unawaited(_loadPreference());
      unawaited(_loadAttendancePause());
    }
    final firstVisit = !_visitedTabs.contains(tab);
    setState(() {
      _selectedTab = tab;
      _visitedTabs.add(tab);
    });
    if (tab == _HomeTab.home || tab == _HomeTab.schedule) _quietRefresh();
    if (tab == _HomeTab.notifications && firstVisit) {
      widget.notificationController!.load(online: widget.online);
    }
  }

  final Set<_HomeTab> _visitedTabs = {_HomeTab.home};
  bool _refreshInProgress = false;
  String? _refreshResult;

  Future<void> _refresh() async {
    final refresh = widget.onRefresh;
    if (!widget.online || refresh == null || _refreshInProgress) return;
    setState(() {
      _refreshInProgress = true;
      _refreshResult = null;
    });
    try {
      final succeeded = await refresh();
      if (!mounted) return;
      if (succeeded) {
        _gamesReadAt = _eventsReadAt[_HomeTab.home] = widget.refreshClock();
        setState(() => _eventsRefresh[_HomeTab.home] =
            (_eventsRefresh[_HomeTab.home] ?? 0) + 1);
        await _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } else {
        setState(() => _refreshResult = '重新整理失敗，先顯示上次的資料');
      }
    } on Object {
      if (mounted) {
        setState(() => _refreshResult = '重新整理失敗，先顯示上次的資料');
      }
    } finally {
      if (mounted) setState(() => _refreshInProgress = false);
    }
  }

  ReminderLauncherSlot? _reminderHost;

  void _syncReminderLauncher() {
    final host = _reminderHost;
    if (host == null) return;
    final launcher = widget.online && widget.person.canPublishNotifications
        ? _launchReminder
        : null;
    // Listeners rebuild, so never change the host while a frame is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) host.offer(launcher);
    });
  }

  NotificationRecipientDirectory get _recipientDirectory =>
      widget.recipientDirectory ??
      SessionNotificationRecipientDirectory(widget.api.session);

  void _openPublishing() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => OfficerNotificationPublishingPage(
          client: widget.publishingClient ??
              OfficerNotificationPublisher(widget.api.session, widget.person),
          games: widget.games,
          recipients: _recipientDirectory,
        ),
      ));

  void _openPushPermissions() =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PushPermissionOverviewPage(
          client: widget.pushPermissionClient ??
              SessionPushPermissionOverviewClient(widget.api.session),
        ),
      ));

  void _launchReminder(BuildContext context, ReminderRequest request) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => OfficerNotificationPublishingPage(
        client: widget.publishingClient ??
            OfficerNotificationPublisher(widget.api.session, widget.person),
        games: widget.games,
        reminder: request,
        recipients: _recipientDirectory,
      ),
    ));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = ReportReminderHost.maybeOf(context);
    if (!identical(host, _reminderHost)) {
      _reminderHost = host;
      _syncReminderLauncher();
    }
  }

  @override
  void didUpdateWidget(covariant BasicGamesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      oldWidget.api.storedReplies.removeListener(_askAppFirst);
      widget.api.storedReplies.addListener(_askAppFirst);
    }
    if (oldWidget.person.id != widget.person.id) {
      _preference = null;
      _attendancePaused = null;
      _appFirstAsked = false;
    }
    if (oldWidget.online != widget.online ||
        oldWidget.person != widget.person) {
      _syncReminderLauncher();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.storedReplies.removeListener(_askAppFirst);
    final host = _reminderHost;
    if (host != null) {
      final launcher = _launchReminder;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => host.withdraw(launcher));
    }
    _scrollController.dispose();
    super.dispose();
  }

  /// A personal reminder about an upcoming game shows that game inline, so
  /// the member can reply without leaving the notification list.
  Widget? _notificationAttachment(MobileNotification item) {
    if (!widget.online ||
        item.destination.type != NotificationDestinationType.game) {
      return null;
    }
    Game? game;
    for (final candidate in widget.games) {
      if (candidate.id == item.destination.id) game = candidate;
    }
    if (game == null) return null;
    final target = game;
    return KeyedSubtree(
      key: ValueKey('notification-game-${item.id}'),
      child: NextAuthorizedGameCard(
        api: widget.api,
        game: target,
        online: widget.online,
        inline: true,
        wrapInCard: false,
        actionKey: ValueKey('notification-reply-${item.id}'),
        onOpen: () => _openNotificationDestination(item),
        onReplySaved: () async {
          if (!item.isRead) {
            await widget.notificationController
                ?.markRead(item.id, online: widget.online);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final orderedGames = List<Game>.of(widget.games)
      ..sort((left, right) {
        final byStart = left.startAt.compareTo(right.startAt);
        return byStart != 0 ? byStart : left.id.compareTo(right.id);
      });
    final appFirstTile = _appFirstTile(context);
    final preferenceTiles = <Widget>[
      if (appFirstTile != null) appFirstTile,
      if (_attendancePaused case final paused? when widget.online)
        AttendancePauseTile(
          key: const ValueKey('attendance-pause-entry'),
          paused: paused,
          onChanged: _attendancePauseBusy ? null : _switchAttendancePause,
        ),
      if (widget.onOpenSettings != null)
        _AccountMenuTile(
          key: const ValueKey('local-preferences-entry'),
          icon: Icons.settings_outlined,
          title: 'App 偏好設定',
          subtitle: '主題、通知權限與系統設定',
          onTap: widget.onOpenSettings,
        ),
      if (widget.online)
        _AccountMenuTile(
          key: const ValueKey('edit-display-name-entry'),
          icon: Icons.edit_outlined,
          title: '編輯顯示名稱',
          subtitle: '只會更新目前登入帳號的顯示名稱',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DisplayNamePage(
                api: widget.api,
                person: widget.person,
                onUpdated: widget.onPersonUpdated,
                onTerminalSession: widget.onProfileTerminalSession,
              ),
            ),
          ),
        ),
    ];
    final isManager =
        widget.online && widget.person.accessLevel != AccessLevel.basic;
    final canManageEvents = isManager && widget.eventManagement != null;
    final canAddGames = isManager && widget.manualGames != null;
    final accountEntries = <Widget>[
      _AccountProfileHeader(
        person: widget.person,
        lastSyncedAt: widget.lastSyncedAt,
        online: widget.online,
      ),
      if ((_isAdmin && widget.membershipAdmin != null) ||
          canManageEvents ||
          canAddGames)
        _AccountMenuGroup(label: '管理', children: [
          if (canAddGames)
            _AccountMenuTile(
              key: const ValueKey('manual-game-entry'),
              icon: Icons.sports_baseball_outlined,
              title: '新增比賽',
              subtitle: '友誼賽，或官網還沒登的聯盟臨時賽',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ManualGamePage(
                    client: widget.manualGames!,
                    eventManagement: widget.eventManagement,
                    onCreated: () => unawaited(widget.onRefresh?.call())),
              )),
            ),
          if (canManageEvents)
            _AccountMenuTile(
              key: const ValueKey('event-management-entry'),
              icon: Icons.event_note_outlined,
              title: '活動管理',
              subtitle: '新增活動、排行程、發布與通知隊友',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) =>
                    EventManagementPage(client: widget.eventManagement!),
              )),
            ),
          if (_isAdmin && widget.membershipAdmin != null)
            _AccountMenuTile(
              key: const ValueKey('membership-admin-entry'),
              icon: Icons.manage_accounts_outlined,
              title: '成員資格管理',
              subtitle: '人員資格、客座球員、待審核申請',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) =>
                    MembershipAdminPage(client: widget.membershipAdmin!),
              )),
            ),
        ]),
      if (preferenceTiles.isNotEmpty)
        _AccountMenuGroup(label: '偏好與帳號', children: preferenceTiles),
      _AccountMenuGroup(label: '說明與資料', children: [
        _AccountMenuTile(
          key: const ValueKey('support-app-info-entry'),
          icon: Icons.support_agent_outlined,
          title: '支援與 App 資訊',
          subtitle: '帳號協助、資料使用與版本資訊',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SupportAppInfoPage(
                deletionClient: widget.deletionClient,
              ),
            ),
          ),
        ),
        _AccountMenuTile(
          key: const ValueKey('account-data-status-entry'),
          icon: Icons.account_circle_outlined,
          title: '帳號與資料狀態',
          subtitle: '查看目前顯示的帳號與資料來源',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AccountDataStatusPage(
                person: widget.person,
                lastSyncedAt: widget.lastSyncedAt,
                provenance: widget.principalProvenance,
                identityLink: widget.online ? widget.identityLink : null,
                platform: widget.platform,
              ),
            ),
          ),
        ),
      ]),
      if (widget.online && widget.onLogout != null)
        _AccountMenuGroup(children: [
          _AccountMenuTile(
            key: const ValueKey('logout-entry'),
            icon: Icons.logout,
            title: '登出',
            subtitle: '登出這台裝置，不會刪除帳號或伺服器資料',
            danger: true,
            onTap: widget.onLogout,
          ),
        ]),
      if (DebugPrincipalProjection.shouldRender(
        debugBuild: kDebugMode,
        diagnosticEnabled: widget.diagnosticEnabled,
      ))
        DebugPrincipalProjection(
          person: widget.person,
          provenance: widget.principalProvenance,
        ),
    ];
    final refreshButton = Semantics(
      key: const ValueKey('games-last-sync'),
      label:
          '最後成功同步：${localizations.formatFullDate(widget.lastSyncedAt.toLocal())} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(widget.lastSyncedAt.toLocal()))}',
      child: IconButton(
        key: const ValueKey('games-refresh'),
        tooltip: '重新整理賽事',
        onPressed:
            widget.online && widget.onRefresh != null && !_refreshInProgress
                ? _refresh
                : null,
        icon: _refreshInProgress
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
      ),
    );
    final syncWidgets = <Widget>[
      if (_refreshInProgress || _refreshResult != null)
        Semantics(
          key: const ValueKey('games-refresh-result'),
          label: _refreshInProgress ? '正在重新整理賽事' : _refreshResult,
          liveRegion: true,
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: AppSpacing.compact,
              ),
              child: Row(
                children: [
                  if (_refreshInProgress)
                    const SizedBox(
                      key: ValueKey('games-refresh-progress'),
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    const Icon(Icons.error_outline),
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(
                    child: Text(
                      _refreshInProgress ? '正在重新整理賽事…' : _refreshResult!,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
    final content = Material(
      color: context.appTokens.canvas,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.all(AppSpacing.regular),
        children: [
          if (!widget.online)
            Semantics(
              key: const ValueKey('offline-read-only'),
              label: '目前離線，暫時不能回覆出席',
              child: const AppStatusPanel(
                icon: Icons.cloud_off,
                title: '目前離線',
                message: '顯示的是上次的資料；連上網路後才能重新整理或回覆。',
              ),
            ),
          Row(
            children: [
              Expanded(
                child: AppPageTitle(title: '嗨，${widget.person.displayName}'),
              ),
              refreshButton,
            ],
          ),
          const SizedBox(height: AppSpacing.regular),
          if (widget.onEnablePush != null &&
              widget.pushPermission?.needsAttention == true)
            PushPermissionBanner(
              status: widget.pushPermission!,
              onEnable: () => widget.onEnablePush!(),
            ),
          if (widget.person.canReadAttendanceReport) ...[
            _OfficerReportEntry(
              key: const ValueKey('management-report-entry'),
              gameCount: orderedGames.length,
              onTap: () => _gameReportOpener != null
                  ? _selectTab(_HomeTab.reports)
                  : Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => CanonicalManagementReportsPage(
                          api: widget.api,
                          person: widget.person,
                          games: widget.games,
                          online: widget.online,
                          cache: widget.reportCache,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: AppSpacing.compact),
          ],
          MemberActionHome(
            key: _memberActionKey,
            api: widget.api,
            clock: widget.memberActionClock,
            principalScope: widget.person.id,
            games: orderedGames,
            showNextGameDay: true,
            online: widget.online,
            onOpenGame: (game) async => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => widget.online
                    ? GameDetailPage(
                        api: widget.api,
                        gameId: game.id,
                        onOpenReport: _gameReportOpener)
                    : CachedGameDetailPage(
                        game: game, onOpenReport: _gameReportOpener),
              ),
            ),
          ),
          if (orderedGames.isEmpty) const SizedBox(height: AppSpacing.regular),
          if (orderedGames.isEmpty)
            Semantics(
              key: const ValueKey('games-empty'),
              label: '目前沒有可顯示的賽事',
              child: const AppStatusPanel(
                icon: Icons.event_busy,
                title: '目前沒有賽事',
                message: '有新賽事時會顯示在這裡。',
              ),
            ),
          if (widget.online && widget.person.canPublishNotifications)
            _OfficerNotificationEntries(
              onPublish: _openPublishing,
              onPushPermissions: _openPushPermissions,
            ),
          for (final day in ScheduleCalendarProjection.groupByLocalDay(
              orderedGames.skipWhile((game) => DateUtils.isSameDay(
                    game.startAt.toLocal(),
                    orderedGames.first.startAt.toLocal(),
                  ))).entries) ...[
            _AgendaDateHeading(day: day.key),
            AppSurfaceCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (final game in day.value)
                  NextAuthorizedGameCard(
                    key: ValueKey('home-upcoming-${game.id}'),
                    api: widget.api,
                    game: game,
                    online: widget.online,
                    showDate: false,
                    wrapInCard: false,
                    onReplySaved: () async {
                      await _memberActionKey.currentState?._refreshGame(game);
                    },
                    onOpen: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => widget.online
                              ? GameDetailPage(
                                  api: widget.api,
                                  gameId: game.id,
                                  onOpenReport: _gameReportOpener)
                              : CachedGameDetailPage(
                                  game: game, onOpenReport: _gameReportOpener)),
                    ),
                  ),
              ]),
            ),
          ],
          if (widget.person.canReadEvents)
            EventListPage(
              embedded: true,
              refreshCount: _eventsRefresh[_HomeTab.home] ?? 0,
              api: widget.api,
              online: widget.online,
              principalScope: widget.person.id,
              visibleGames: widget.games,
              onOpenReport: _gameReportOpener,
              onTerminalSession: widget.onProfileTerminalSession,
            ),
        ],
      ),
    );
    final homeScrollBehavior = ScrollConfiguration.of(context);
    final scrollableGamesView = ScrollConfiguration(
      behavior: homeScrollBehavior.copyWith(
        physics: AlwaysScrollableScrollPhysics(
          parent: homeScrollBehavior.getScrollPhysics(context),
        ),
      ),
      child: content,
    );
    final home = !widget.online || widget.onRefresh == null
        ? scrollableGamesView
        : RefreshIndicator(
            key: const ValueKey('games-pull-refresh'),
            semanticsLabel: '下拉重新整理賽事',
            onRefresh: _refresh,
            child: scrollableGamesView,
          );
    final tabs = [
      _HomeTab.home,
      _HomeTab.schedule,
      if (_gameReportOpener != null) _HomeTab.reports,
      if (widget.person.canReadNotifications &&
          widget.notificationController != null)
        _HomeTab.notifications,
      _HomeTab.account,
    ];
    final activeTab =
        tabs.contains(_selectedTab) ? _selectedTab : _HomeTab.home;
    return Material(
        child: Column(
      children: [
        Expanded(
          child: IndexedStack(
            key: ValueKey('home-pages-${widget.person.id}'),
            index: tabs.indexOf(activeTab),
            children: [
              for (final tab in tabs)
                if (!_visitedTabs.contains(tab))
                  const SizedBox.shrink()
                else
                  switch (tab) {
                    _HomeTab.home => home,
                    _HomeTab.schedule => ScheduleDiscoveryPage(
                        onOpenReport: _gameReportOpener,
                        principalScope: widget.person.id,
                        includeEvents: widget.person.canReadEvents,
                        onTerminalSession: widget.onProfileTerminalSession,
                        api: widget.api,
                        games: widget.games,
                        uninvitedGames: widget.uninvitedGames,
                        refreshCount: _eventsRefresh[_HomeTab.schedule] ?? 0,
                        clock: widget.memberActionClock,
                        online: widget.online),
                    _HomeTab.reports => AttendanceOverviewPage(
                        api: widget.api,
                        online: widget.online,
                        person: widget.person,
                        cache: widget.reportCache,
                        games: orderedGames,
                        onOpenGame: (game) => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => CanonicalManagementReportsPage(
                              api: widget.api,
                              person: widget.person,
                              games: [game],
                              online: widget.online,
                              cache: widget.reportCache,
                              initialGameId: game.id,
                            ),
                          ),
                        ),
                      ),
                    _HomeTab.notifications => NotificationCenter(
                        controller: widget.notificationController!,
                        online: widget.online,
                        onOpen: _openNotificationDestination,
                        attachmentBuilder: _notificationAttachment),
                    _HomeTab.account => Material(
                        color: context.appTokens.canvas,
                        child: ListView(
                          key: const ValueKey('my-account-list'),
                          padding: const EdgeInsets.all(AppSpacing.regular),
                          children: [
                            const AppPageTitle(title: '我的'),
                            const SizedBox(height: AppSpacing.regular),
                            ...accountEntries,
                          ],
                        ),
                      ),
                  },
            ],
          ),
        ),
        if (activeTab == _HomeTab.home && syncWidgets.isNotEmpty)
          ColoredBox(
            color: context.appTokens.canvas,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSpacing.regular),
              child: Column(children: syncWidgets),
            ),
          ),
        NavigationBar(
          selectedIndex: tabs.indexOf(activeTab),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (index) => _selectTab(tabs[index]),
          destinations: [
            for (final tab in tabs)
              switch (tab) {
                _HomeTab.home => const NavigationDestination(
                    key: ValueKey('home-tab-games'),
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home),
                    label: '首頁',
                  ),
                _HomeTab.schedule => const NavigationDestination(
                    key: ValueKey('home-tab-schedule'),
                    icon: Icon(Icons.calendar_month_outlined),
                    selectedIcon: Icon(Icons.calendar_month),
                    label: '行事曆'),
                _HomeTab.reports => const NavigationDestination(
                    key: ValueKey('home-tab-reports'),
                    icon: Icon(Icons.assessment_outlined),
                    selectedIcon: Icon(Icons.assessment),
                    label: '出席報表'),
                _HomeTab.notifications => NavigationDestination(
                    key: const ValueKey('home-tab-notifications'),
                    icon: ListenableBuilder(
                        listenable: widget.notificationController!,
                        builder: (context, _) => Badge(
                            isLabelVisible:
                                widget.notificationController!.unreadCount > 0,
                            label: Text(
                                '${widget.notificationController!.unreadCount}'),
                            child: const Icon(Icons.notifications_outlined))),
                    selectedIcon: ListenableBuilder(
                        listenable: widget.notificationController!,
                        builder: (context, _) => Badge(
                            isLabelVisible:
                                widget.notificationController!.unreadCount > 0,
                            label: Text(
                                '${widget.notificationController!.unreadCount}'),
                            child: const Icon(Icons.notifications))),
                    label: '通知'),
                _HomeTab.account => const NavigationDestination(
                    key: ValueKey('home-tab-account'),
                    icon: Icon(Icons.person_outline),
                    selectedIcon: Icon(Icons.person),
                    label: '我的',
                  ),
              }
          ],
        ),
      ],
    ));
  }

  void _openNotificationDestination(MobileNotification item) {
    switch (item.destination.type) {
      case NotificationDestinationType.notification:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => NotificationDetailPage(notification: item),
          ),
        );
      case NotificationDestinationType.game:
        Game? game;
        for (final candidate in widget.games) {
          if (candidate.id == item.destination.id) {
            game = candidate;
            break;
          }
        }
        if (game == null) {
          _showDestinationFeedback('找不到這場賽事。');
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => widget.online
                ? GameDetailPage(
                    api: widget.api,
                    gameId: game!.id,
                    onOpenReport: _gameReportOpener)
                : CachedGameDetailPage(
                    game: game!, onOpenReport: _gameReportOpener),
          ),
        );
      case NotificationDestinationType.event:
        if (!widget.online) {
          _showDestinationFeedback('目前離線，無法開啟活動。');
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => EventDetailPage(
              onOpenReport: _gameReportOpener,
              api: widget.api,
              eventId: item.destination.id!,
              principalScope: widget.person.id,
              visibleGames: widget.games,
              onTerminalSession: widget.onProfileTerminalSession,
            ),
          ),
        );
      case NotificationDestinationType.notificationList:
        _showDestinationFeedback('這則通知沒有可以開啟的內容。');
    }
  }

  void _showDestinationFeedback(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

enum SchedulePresentationFilter { all, withLocation, withoutLocation }

enum SchedulePresentation { month, week, agenda }

class ScheduleCalendarProjection {
  static DateTime dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static DateTime localGameDay(Game game) => dateOnly(game.startAt.toLocal());

  static bool eventOverlapsDay(TeamEvent event, DateTime day) {
    final start = event.startAt.toLocal();
    final end = event.endAt?.toLocal();
    final tomorrow = DateTime(day.year, day.month, day.day + 1);
    return start.isBefore(tomorrow) &&
        (!start.isBefore(day) || (end?.isAfter(day) ?? false));
  }

  static DateTime weekStart(DateTime day) {
    final localDay = dateOnly(day);
    return localDay.subtract(Duration(days: localDay.weekday - 1));
  }

  static List<DateTime> weekDays(DateTime day) {
    final start = weekStart(day);
    return List.generate(7, (index) => start.add(Duration(days: index)));
  }

  static List<DateTime> monthGrid(DateTime month, {bool compact = false}) {
    final first = DateTime(month.year, month.month);
    final start = weekStart(first);
    final last = DateTime(month.year, month.month + 1, 0);
    final days = first.weekday - 1 + last.day;
    final cellCount = compact ? ((days + 6) ~/ 7) * 7 : 42;
    return List.generate(cellCount,
        (index) => DateTime(start.year, start.month, start.day + index));
  }

  static Map<DateTime, List<Game>> groupByLocalDay(Iterable<Game> games) {
    final groups = <DateTime, List<Game>>{};
    for (final game in games) {
      groups.putIfAbsent(localGameDay(game), () => []).add(game);
    }
    for (final values in groups.values) {
      values.sort((left, right) => left.startAt.compareTo(right.startAt));
    }
    return groups;
  }
}

class EventListPage extends StatefulWidget {
  const EventListPage({
    super.key,
    required this.api,
    required this.online,
    required this.principalScope,
    required this.visibleGames,
    this.onTerminalSession,
    this.onOpenReport,
    this.embedded = false,
    this.refreshCount = 0,
  });

  final BasicApi api;
  final bool online;
  final String principalScope;
  final List<Game> visibleGames;
  final GameOfficerTools? onOpenReport;
  final Future<void> Function()? onTerminalSession;
  final bool embedded;

  /// A higher number reads the events again behind the ones on screen.
  final int refreshCount;

  @override
  State<EventListPage> createState() => _EventListPageState();
}

class _EventListPageState extends State<EventListPage> {
  List<TeamEvent>? _events;
  Object? _error;
  bool _replyBusy = false;

  Future<void> _replyFromCard(TeamEvent event) async {
    if (_replyBusy || !widget.online || event.cancelled) return;
    final api = widget.api;
    final operation =
        AuthOperationContext(api.session.generation, widget.principalScope);
    setState(() => _replyBusy = true);
    try {
      EventAttendanceReply? selected;
      final reply = await showDialog<EventAttendanceReply>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('回覆出席'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_eventMetadata(context, event),
                    style: Theme.of(context).textTheme.titleMedium),
                Text(event.title, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
                Wrap(spacing: 8, children: [
                  for (final option in EventAttendanceReply.values)
                    ChoiceChip(
                      label: Text(_eventReplyLabel(option)),
                      selected: selected == option,
                      onSelected: (_) => update(() => selected = option),
                    ),
                ]),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(dialogContext, selected),
                child: const Text('確認回覆'),
              ),
            ],
          ),
        ),
      );
      if (reply == null ||
          !_matches(operation) ||
          !widget.online ||
          widget.api != api) {
        return;
      }
      final saved = await api.replyToEvent(event.id, reply,
          applyToActivities: false, online: true);
      if (!_matches(operation) || !widget.online || widget.api != api) return;
      setState(() {
        _events = _events
            ?.map((item) => item.id == event.id ? saved.event : item)
            .toList();
      });
    } on Object catch (error) {
      if (!mounted || widget.api != api) return;
      if (isTerminalSessionFailure(error) && _samePrincipal(operation)) {
        await widget.onTerminalSession?.call();
      } else if (_matches(operation)) {
        final message = switch (error) {
          EventMutationUncertainException() ||
          MutationUncertainException() ||
          MutationPendingException() =>
            '回覆結果待確認，請開啟活動詳情確認。',
          _ => '回覆未能更新，請稍後重試。',
        };
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1600),
        ));
      }
    } finally {
      if (mounted) setState(() => _replyBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.online) _load();
  }

  @override
  void didUpdateWidget(covariant EventListPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.principalScope != widget.principalScope ||
        !identical(oldWidget.api, widget.api) ||
        oldWidget.online != widget.online) {
      if (widget.online) {
        _load();
      } else {
        setState(() {
          _events = null;
          _error = null;
        });
      }
    } else if (oldWidget.refreshCount != widget.refreshCount && widget.online) {
      _refreshQuietly();
    }
  }

  Future<void> _refreshQuietly() async {
    final shown = _events;
    if (shown == null) {
      // Still loading, or it failed before.
      if (_error != null) await _load();
      return;
    }
    final operation = AuthOperationContext(
      widget.api.session.generation,
      widget.principalScope,
    );
    try {
      final events = await widget.api.events();
      // A reply or reload made meanwhile is newer than this answer.
      if (!_matches(operation) || _replyBusy || !identical(shown, _events)) {
        return;
      }
      setState(() => _events = events);
    } on Object catch (error) {
      if (isTerminalSessionFailure(error) && _samePrincipal(operation)) {
        await widget.onTerminalSession?.call();
      }
    }
  }

  bool _matches(AuthOperationContext operation) =>
      mounted &&
      operation.matches(
        currentEpoch: widget.api.session.generation,
        currentPersonId: widget.principalScope,
      );

  bool _samePrincipal(AuthOperationContext operation) =>
      mounted &&
      operation.personId == widget.principalScope &&
      (widget.api.session.generation == operation.epoch ||
          widget.api.session.generation == operation.epoch + 1);

  Future<void> _load() async {
    final operation = AuthOperationContext(
      widget.api.session.generation,
      widget.principalScope,
    );
    setState(() {
      _events = null;
      _error = null;
    });
    try {
      final events = await widget.api.events();
      if (!_matches(operation)) return;
      setState(() => _events = events);
    } on Object catch (error) {
      if (isTerminalSessionFailure(error)) {
        if (_samePrincipal(operation)) await widget.onTerminalSession?.call();
      } else if (_matches(operation)) {
        setState(() => _error = error);
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.embedded
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.regular),
            Text('球隊活動', style: Theme.of(context).textTheme.titleLarge),
            _eventList(),
          ],
        )
      : Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: AppPageTitle(
                  title: '球隊活動',
                  subtitle: _events == null
                      ? '查看行程並回覆出席。'
                      : '共 ${_events!.length} 項活動・查看行程並回覆出席',
                ),
              ),
              Expanded(child: _eventList()),
            ],
          ),
        );

  Widget _eventList() => !widget.online
      ? const Padding(
          padding: EdgeInsets.all(AppSpacing.regular),
          child: AppStatusPanel(
            key: ValueKey('events-offline-unavailable'),
            icon: Icons.cloud_off,
            title: '離線無法查看活動',
            message: '活動不會儲存在此裝置；連線後再試一次。',
          ),
        )
      : _error != null
          ? Padding(
              padding: const EdgeInsets.all(AppSpacing.regular),
              child: Column(
                children: [
                  const AppStatusPanel(
                    key: ValueKey('events-error'),
                    icon: Icons.error_outline,
                    title: '無法載入活動',
                    message: '請確認網路連線後再試一次。',
                  ),
                  const SizedBox(height: AppSpacing.regular),
                  FilledButton(
                    key: const ValueKey('events-retry'),
                    onPressed: _load,
                    child: const Text('重試'),
                  ),
                ],
              ),
            )
          : _events == null
              ? const Center(
                  child: CircularProgressIndicator(
                    key: ValueKey('events-loading'),
                  ),
                )
              : _events!.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(AppSpacing.regular),
                      child: AppStatusPanel(
                        key: ValueKey('events-empty'),
                        icon: Icons.event_available_outlined,
                        title: '目前沒有活動',
                        message: '受邀且已發布的活動會顯示在這裡。',
                      ),
                    )
                  : widget.embedded
                      ? Column(children: [
                          for (var index = 0; index < _events!.length; index++)
                            _eventTile(context, index),
                        ])
                      : ListView.builder(
                          padding: const EdgeInsets.all(AppSpacing.regular),
                          itemCount: _events!.length,
                          itemBuilder: _eventTile,
                        );

  Widget _eventTile(BuildContext context, int index) {
    final event = _events![index];
    final venues = event.activities
        .map((activity) =>
            visibleLinkedGame(activity.linkedGameId, widget.visibleGames)
                ?.location)
        .whereType<String>()
        .where((location) => location.trim().isNotEmpty)
        .toSet();
    final startsDay = index == 0 ||
        !DateUtils.isSameDay(
          _events![index - 1].startAt.toLocal(),
          event.startAt.toLocal(),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (startsDay && !widget.embedded)
          _AgendaDateHeading(day: event.startAt.toLocal())
        else if (startsDay)
          const SizedBox(height: AppSpacing.compact),
        AppSurfaceCard(
          child: ListTile(
            key: ValueKey('event-${event.id}'),
            contentPadding: const EdgeInsets.fromLTRB(
                AppSpacing.compact, 12, AppSpacing.compact, 12),
            leading: widget.embedded
                ? _GameDateBlock(start: event.startAt.toLocal())
                : null,
            minLeadingWidth: 52,
            title: Text(event.title,
                style: Theme.of(context).textTheme.titleMedium),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.compact),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_eventMetadata(context, event, includeDate: false),
                      style: Theme.of(context).textTheme.bodySmall),
                  if (venues.isNotEmpty) Text('賽事場地：${venues.join('・')}'),
                  const SizedBox(height: AppSpacing.compact),
                  if (event.cancelled)
                    const AppStatusBadge(
                        label: '已取消', tone: AppStatusTone.danger)
                  else if (event.attendance != null)
                    _EventReplyBadge(
                        large: widget.embedded,
                        onTap: widget.embedded && widget.online && !_replyBusy
                            ? () => _replyFromCard(event)
                            : null,
                        reply: event.attendance!.ownReply)
                  else
                    const AppStatusBadge(label: '查看出席狀態'),
                ],
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => EventDetailPage(
                    onOpenReport: widget.onOpenReport,
                    api: widget.api,
                    eventId: event.id,
                    principalScope: widget.principalScope,
                    visibleGames: widget.visibleGames,
                    onTerminalSession: widget.onTerminalSession,
                  ),
                ),
              );
              if (mounted && widget.online) await _load();
            },
          ),
        ),
      ],
    );
  }
}

class EventDetailPage extends StatefulWidget {
  const EventDetailPage({
    super.key,
    required this.api,
    required this.eventId,
    required this.principalScope,
    required this.visibleGames,
    this.onTerminalSession,
    this.onOpenReport,
  });

  final BasicApi api;
  final String eventId;
  final String principalScope;
  final List<Game> visibleGames;
  final GameOfficerTools? onOpenReport;
  final Future<void> Function()? onTerminalSession;

  @override
  State<EventDetailPage> createState() => _EventDetailPageState();
}

class _EventDetailPageState extends State<EventDetailPage> {
  TeamEvent? _event;
  Object? _error;
  bool _saving = false;
  String? _mutationMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant EventDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.principalScope != widget.principalScope ||
        oldWidget.eventId != widget.eventId ||
        !identical(oldWidget.api, widget.api)) {
      _load();
    }
  }

  bool _matches(AuthOperationContext operation) =>
      mounted &&
      operation.matches(
        currentEpoch: widget.api.session.generation,
        currentPersonId: widget.principalScope,
      );

  bool _samePrincipal(AuthOperationContext operation) =>
      mounted &&
      operation.personId == widget.principalScope &&
      (widget.api.session.generation == operation.epoch ||
          widget.api.session.generation == operation.epoch + 1);

  Future<void> _load() async {
    final operation = AuthOperationContext(
      widget.api.session.generation,
      widget.principalScope,
    );
    setState(() {
      _event = null;
      _error = null;
      _mutationMessage = null;
    });
    try {
      final event = await widget.api.event(widget.eventId);
      if (!_matches(operation)) return;
      setState(() => _event = event);
    } on Object catch (error) {
      if (isTerminalSessionFailure(error)) {
        if (_samePrincipal(operation)) await widget.onTerminalSession?.call();
      } else if (_matches(operation)) {
        setState(() => _error = error);
      }
    }
  }

  Future<bool> _confirm(String target, String reply, {String? current}) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('確認出席回覆'),
          content: Text([
            target,
            if (current != null) '目前回覆：$current',
            '這次選擇：$reply',
          ].join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('確認回覆'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _save(Future<void> Function() operation) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _mutationMessage = null;
    });
    try {
      await operation();
      await _load();
      if (mounted) setState(() => _mutationMessage = '出席回覆已儲存。');
    } on EventMutationUncertainException catch (_) {
      if (mounted) {
        setState(() => _mutationMessage = '還不確定有沒有送出，請重新整理看看，先不要改選其他選項。');
      }
    } on MutationUncertainException catch (_) {
      if (mounted) {
        setState(() => _mutationMessage = '還不確定有沒有送出，請重新整理看看，先不要改選其他選項。');
      }
    } on Object catch (error) {
      if (isTerminalSessionFailure(error)) {
        await widget.onTerminalSession?.call();
      } else if (mounted) {
        setState(() => _mutationMessage = '回覆未儲存，請稍後重試。');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _replyEvent(EventAttendanceReply reply, bool applyAll) async {
    final event = _event;
    if (event == null ||
        !await _confirm(event.title, _eventReplyLabel(reply),
            current: _eventReplyLabel(event.attendance?.ownReply))) {
      return;
    }
    await _save(() async {
      await widget.api.replyToEvent(
        event.id,
        reply,
        applyToActivities: applyAll,
        online: true,
      );
    });
  }

  Future<void> _replyActivity(
    EventActivity activity,
    EventAttendanceReply reply,
  ) async {
    final event = _event;
    if (event == null ||
        !await _confirm(activity.title, _eventReplyLabel(reply),
            current: _eventReplyLabel(activity.attendance?.ownReply))) {
      return;
    }
    await _save(() async {
      await widget.api.replyToActivity(
        event.id,
        activity.id,
        reply,
        online: true,
      );
    });
  }

  Future<void> _replyLinkedGame(Game game, AttendanceReply reply) async {
    if (!await _confirm('這場比賽', _replyLabel(reply))) return;
    await _save(() async {
      await widget.api.reply(game.id, reply, online: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final event = _event;
    return Scaffold(
      appBar: AppBar(title: const Text('活動詳情')),
      body: _error != null
          ? Padding(
              padding: const EdgeInsets.all(AppSpacing.regular),
              child: Column(
                children: [
                  const AppStatusPanel(
                    key: ValueKey('event-detail-error'),
                    icon: Icons.error_outline,
                    title: '無法載入活動詳情',
                    message: '請確認網路連線後再試一次。',
                  ),
                  const SizedBox(height: AppSpacing.regular),
                  FilledButton(onPressed: _load, child: const Text('重試')),
                ],
              ),
            )
          : event == null
              ? const Center(
                  child: CircularProgressIndicator(
                    key: ValueKey('event-detail-loading'),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(AppSpacing.regular),
                  children: [
                    _EventHeader(event: event),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: GameDayTools(
                          id: event.id,
                          title: event.title,
                          start: event.startAt,
                          end: event.endAt),
                    ),
                    if (event.cancelled) ...[
                      const SizedBox(height: AppSpacing.compact),
                      const AppStatusPanel(
                        key: ValueKey('event-cancelled'),
                        icon: Icons.event_busy,
                        title: '活動已取消',
                        message: '此活動與行程僅供查看。',
                      ),
                    ],
                    if (event.attendance != null) ...[
                      const SizedBox(height: AppSpacing.compact),
                      _eventReplyCard(context, event),
                    ],
                    if (_mutationMessage != null) ...[
                      const SizedBox(height: AppSpacing.compact),
                      AppNoticePanel(
                        key: const ValueKey('event-mutation-message'),
                        title: '出席回覆',
                        message: _mutationMessage!,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.generous),
                    Row(children: [
                      Text('行程',
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(width: 8),
                      if (event.activities.isNotEmpty)
                        Text('${event.activities.length} 項',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: context.appTokens.muted)),
                    ]),
                    const SizedBox(height: AppSpacing.compact),
                    if (event.activities.isEmpty)
                      Padding(
                        key: const ValueKey('activities-empty'),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('這個活動沒有分行程，回覆上面的整體活動即可。',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: context.appTokens.muted)),
                      ),
                    for (final activity in event.activities) ...[
                      _activityTile(context, activity),
                      const SizedBox(height: AppSpacing.compact),
                    ],
                  ],
                ),
    );
  }

  bool _applyToActivities = false;

  Widget _eventReplyCard(BuildContext context, TeamEvent event) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final ordinary = event.activities
        .where((activity) =>
            activity.attendance != null && activity.linkedGameId == null)
        .length;
    return AppSurfaceCard(
      padding: const EdgeInsets.all(AppSpacing.regular),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('整體活動出席',
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ),
          _EventReplyBadge(reply: event.attendance!.ownReply),
        ]),
        if (event.activities
            .any((activity) => activity.linkedGameId != null)) ...[
          const SizedBox(height: 4),
          Text('比賽出席請在下方行程另外回覆。',
              style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
        ],
        const SizedBox(height: 12),
        _eventReplyOptions(
          keyPrefix: 'event-reply',
          selected: event.attendance!.ownReply,
          onReply: _saving
              ? null
              : (reply) => _replyEvent(reply, _applyToActivities),
        ),
        if (ordinary > 0) ...[
          const SizedBox(height: 4),
          SwitchListTile(
            key: const ValueKey('event-apply-all'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _applyToActivities,
            onChanged: _saving
                ? null
                : (value) => setState(() => _applyToActivities = value),
            title: Text('同時套用到 $ordinary 個一般行程'),
            subtitle: const Text('比賽不會被一起改。'),
          ),
        ],
      ]),
    );
  }

  Widget _activityTile(BuildContext context, EventActivity activity) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final game = visibleLinkedGame(activity.linkedGameId, widget.visibleGames);
    final start = activity.startAt.toLocal();
    // The server leaves the link out until this game's invitation is sent.
    final notInvitedYet = activity.type == 'game' &&
        activity.linkedGameId == null &&
        activity.attendance == null &&
        _event?.cancelled == false &&
        _event?.participationCategory ==
            EventParticipationCategory.teamPlayer &&
        activity.startAt.isAfter(DateTime.now()) &&
        !activity.title.endsWith('（已取消）');
    void openGame() => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => GameDetailPage(
              onOpenReport: widget.onOpenReport,
              api: widget.api,
              gameId: game!.id,
            ),
          ),
        );
    return AppSurfaceCard(
      padding: const EdgeInsets.all(AppSpacing.regular),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('activity-${activity.id}'),
            onTap: game == null ? null : openGame,
            borderRadius: BorderRadius.circular(12),
            child: Row(children: [
              Container(
                width: 56,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: game == null ? tokens.canvas : tokens.hero,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(children: [
                  Text(
                      '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}',
                      style: appNumericStyle(
                          size: 18,
                          color: game == null ? tokens.text : Colors.white)),
                  Icon(
                      game == null
                          ? Icons.schedule_outlined
                          : Icons.sports_baseball_outlined,
                      size: 16,
                      color: game == null ? tokens.muted : appBrandGold),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(activity.title,
                          style: textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                          _activityMetadata(context, activity,
                              eventDate: _event?.startAt),
                          style: textTheme.bodySmall
                              ?.copyWith(color: tokens.muted)),
                      if (notInvitedYet)
                        Text('還沒開放回覆，發邀請時會通知你',
                            style: textTheme.bodySmall
                                ?.copyWith(color: tokens.muted)),
                    ]),
              ),
              if (activity.attendance != null)
                _EventReplyBadge(reply: activity.attendance!.ownReply)
              else if (game != null)
                Icon(Icons.chevron_right, color: tokens.muted),
            ]),
          ),
          if (activity.attendance != null) ...[
            const SizedBox(height: 12),
            _eventReplyOptions(
              keyPrefix: 'activity-${activity.id}-reply',
              selected: activity.attendance!.ownReply,
              compact: true,
              onReply:
                  _saving ? null : (reply) => _replyActivity(activity, reply),
            ),
          ],
          if (game != null) ...[
            const SizedBox(height: 12),
            Text('比賽出席（另外回覆）',
                style: textTheme.labelMedium?.copyWith(color: tokens.muted)),
            const SizedBox(height: 6),
            _attendanceReplyOptions(
              keyPrefix: 'activity-${activity.id}-game-reply',
              selected: null,
              onReply: (reply) {
                if (!_saving) _replyLinkedGame(game, reply);
              },
            ),
          ],
        ],
      ),
    );
  }
}

String _eventReplyEmoji(EventAttendanceReply reply) => switch (reply) {
      EventAttendanceReply.attending => '⭕',
      EventAttendanceReply.notAttending => '❌',
      EventAttendanceReply.maybe => '🤔',
    };

Widget _eventReplyOptions({
  required String keyPrefix,
  required EventAttendanceReply? selected,
  required ValueChanged<EventAttendanceReply>? onReply,
  bool compact = false,
}) =>
    Builder(builder: (context) {
      final tokens = context.appTokens;
      final scheme = Theme.of(context).colorScheme;
      return Row(children: [
        for (final (index, reply) in EventAttendanceReply.values.indexed) ...[
          if (index > 0) const SizedBox(width: 6),
          Expanded(
            child: ChoiceChip(
              key: ValueKey('$keyPrefix-${reply.wire}'),
              label: SizedBox(
                width: double.infinity,
                child: Text(
                    '${_eventReplyLabel(reply)}${_eventReplyEmoji(reply)}',
                    textAlign: TextAlign.center),
              ),
              labelStyle: TextStyle(
                fontSize: compact ? 14 : 16,
                fontWeight: FontWeight.w700,
                color: selected == reply ? scheme.onPrimary : tokens.text,
              ),
              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
              padding: EdgeInsets.symmetric(vertical: compact ? 6 : 10),
              showCheckmark: false,
              selectedColor: scheme.primary,
              backgroundColor: tokens.surface,
              side: BorderSide(
                  color: selected == reply ? scheme.primary : tokens.border),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(compact ? 12 : 14)),
              selected: selected == reply,
              onSelected: onReply == null ? null : (_) => onReply(reply),
            ),
          ),
        ],
      ]);
    });

/// Navy event banner: name, when it happens and who is invited.
class _EventHeader extends StatelessWidget {
  const _EventHeader({required this.event});
  final TeamEvent event;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  static String _day(DateTime local) =>
      '${local.month}/${local.day} 週${_weekdays[local.weekday - 1]}';

  static String _clock(DateTime local) =>
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final start = event.startAt.toLocal();
    final end = event.endAt?.toLocal();
    final sameDay = end == null || DateUtils.isSameDay(start, end);
    final dayLine = sameDay ? _day(start) : '${_day(start)} → ${_day(end)}';
    final timeLine = end == null
        ? '${_clock(start)} 開始'
        : sameDay
            ? '${_clock(start)}–${_clock(end)}'
            : '${_clock(start)} 開始・${_clock(end)} 結束';
    return Container(
      key: const ValueKey('event-header'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: tokens.hero,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.groups_2_outlined, size: 16, color: appBrandGold),
          const SizedBox(width: 6),
          Text('球隊活動',
              style: textTheme.labelMedium
                  ?.copyWith(color: appBrandGold, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 8),
        Text(event.title,
            style: textTheme.headlineSmall
                ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        Divider(height: 1, color: tokens.heroBorder),
        const SizedBox(height: 12),
        Semantics(
          label: _eventMetadata(context, event),
          excludeSemantics: true,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.calendar_today_outlined,
                size: 18, color: appBrandGold),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dayLine,
                        style: appNumericStyle(size: 22, color: Colors.white)),
                    Text(timeLine,
                        style: textTheme.bodyMedium
                            ?.copyWith(color: tokens.heroMuted)),
                  ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.heroBorder),
          ),
          child: Text(
              '受邀身分：${_participationCategoryLabel(event.participationCategory)}',
              style: textTheme.labelMedium?.copyWith(color: Colors.white)),
        ),
      ]),
    );
  }
}

class _EventReplyBadge extends StatelessWidget {
  const _EventReplyBadge({required this.reply, this.large = false, this.onTap});
  final EventAttendanceReply? reply;
  final bool large;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final badge = AppStatusBadge(
      label: '我的回覆：${_eventReplyLabel(reply)}',
      large: large,
      tone: switch (reply) {
        EventAttendanceReply.attending => AppStatusTone.success,
        EventAttendanceReply.notAttending => AppStatusTone.danger,
        EventAttendanceReply.maybe => AppStatusTone.warning,
        null => AppStatusTone.danger,
      },
    );
    return onTap == null
        ? badge
        : InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: badge,
          );
  }
}

String _eventReplyLabel(EventAttendanceReply? reply) => switch (reply) {
      EventAttendanceReply.attending => '參加',
      EventAttendanceReply.notAttending => '不參加',
      EventAttendanceReply.maybe => '可能參加',
      null => '尚未回覆',
    };

String _participationCategoryLabel(EventParticipationCategory category) =>
    switch (category) {
      EventParticipationCategory.teamPlayer => '正式球員',
      EventParticipationCategory.guestPlayer => '客座球員',
      EventParticipationCategory.affiliate => '關係成員',
      EventParticipationCategory.staff => '工作人員',
      EventParticipationCategory.other => '其他',
    };

Game? visibleLinkedGame(String? linkedGameId, Iterable<Game> visibleGames) {
  if (linkedGameId == null) return null;
  for (final game in visibleGames) {
    if (game.id == linkedGameId) return game;
  }
  return null;
}

String _eventMetadata(BuildContext context, TeamEvent event,
    {bool includeDate = true}) {
  final localizations = MaterialLocalizations.of(context);
  final localStart = event.startAt.toLocal();
  final localEnd = event.endAt?.toLocal();
  final start =
      localizations.formatTimeOfDay(TimeOfDay.fromDateTime(localStart));
  final end = localEnd == null
      ? ''
      : '–${DateUtils.isSameDay(localStart, localEnd) ? '' : '${localizations.formatFullDate(localEnd)} '}${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(localEnd))}';
  return '${includeDate ? '${localizations.formatFullDate(localStart)} ' : ''}$start$end';
}

class _AgendaDateHeading extends StatelessWidget {
  const _AgendaDateHeading({required this.day});
  final DateTime day;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
        child: Semantics(
          header: true,
          child: Text(MaterialLocalizations.of(context).formatFullDate(day),
              style: Theme.of(context).textTheme.titleMedium),
        ),
      );
}

String _activityMetadata(BuildContext context, EventActivity activity,
    {DateTime? eventDate}) {
  final localizations = MaterialLocalizations.of(context);
  final start = activity.startAt.toLocal();
  final end = activity.endAt?.toLocal();
  final endLabel = end == null
      ? ''
      : '–${DateUtils.isSameDay(start, end) ? '' : '${localizations.formatFullDate(end)} '}${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(end))}';
  final dateLabel =
      eventDate != null && DateUtils.isSameDay(eventDate.toLocal(), start)
          ? ''
          : '${localizations.formatFullDate(start)} ';
  return '$dateLabel'
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(start))}$endLabel';
}

class ScheduleDiscoveryPage extends StatefulWidget {
  const ScheduleDiscoveryPage({
    super.key,
    required this.api,
    required this.games,
    required this.online,
    this.onOpenReport,
    this.principalScope,
    this.onTerminalSession,
    this.includeEvents = true,
    this.clock,
    this.uninvitedGames = const [],
    this.refreshCount = 0,
  });

  final BasicApi api;
  final List<Game> games;

  /// A higher number reads the events again behind the ones on screen.
  final int refreshCount;

  /// Listed in grey: not open for replies until their invitation is sent.
  final List<Game> uninvitedGames;
  final GameOfficerTools? onOpenReport;
  final bool online;
  final String? principalScope;
  final Future<void> Function()? onTerminalSession;
  final bool includeEvents;
  final DateTime Function()? clock;

  @override
  State<ScheduleDiscoveryPage> createState() => _ScheduleDiscoveryPageState();
}

class _ScheduleDiscoveryPageState extends State<ScheduleDiscoveryPage> {
  DateTime _now() => (widget.clock ?? DateTime.now)();
  bool _filtersExpanded = true;
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  SchedulePresentationFilter _filter = SchedulePresentationFilter.all;
  late SchedulePresentation _presentation;
  String _query = '';
  late DateTime _selectedDay;
  List<TeamEvent> _events = const [];
  bool _loadingEvents = false;
  bool _eventsFailed = false;
  int _eventLoad = 0;
  bool get _combined => widget.principalScope != null;

  @override
  void initState() {
    super.initState();
    _presentation =
        _combined ? SchedulePresentation.month : SchedulePresentation.agenda;
    _selectedDay = widget.games.isEmpty
        ? ScheduleCalendarProjection.dateOnly(_now())
        : ScheduleCalendarProjection.localGameDay(
            (List<Game>.of(widget.games)
                  ..sort(
                      (left, right) => left.startAt.compareTo(right.startAt)))
                .first,
          );
    if (_combined && widget.includeEvents && widget.online) _loadEvents();
  }

  @override
  void didUpdateWidget(covariant ScheduleDiscoveryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api == widget.api &&
        oldWidget.online == widget.online &&
        oldWidget.principalScope == widget.principalScope &&
        oldWidget.includeEvents == widget.includeEvents) {
      if (oldWidget.refreshCount != widget.refreshCount &&
          _combined &&
          widget.includeEvents &&
          widget.online &&
          !_loadingEvents) {
        _loadEvents(quiet: true);
      }
      return;
    }
    if (_combined && widget.includeEvents && widget.online) {
      _loadEvents();
    } else {
      _eventLoad++;
      _events = const [];
      _loadingEvents = false;
      _eventsFailed = false;
    }
  }

  /// [quiet] keeps the events on screen until new ones arrive.
  Future<void> _loadEvents({bool quiet = false}) async {
    final request = ++_eventLoad;
    final session = widget.api.session;
    final epoch = session.generation;
    if (!quiet) {
      setState(() {
        _events = const [];
        _loadingEvents = true;
        _eventsFailed = false;
      });
    }
    try {
      final events = await widget.api.events();
      if (!mounted || request != _eventLoad || epoch != session.generation) {
        return;
      }
      setState(() {
        _events = events;
        _loadingEvents = false;
        _eventsFailed = false;
      });
    } on Object catch (error) {
      if (!mounted || request != _eventLoad) return;
      if (isTerminalSessionFailure(error)) {
        if (session.generation == epoch || session.generation == epoch + 1) {
          await widget.onTerminalSession?.call();
        }
      } else if (session.generation == epoch && !quiet) {
        setState(() {
          _loadingEvents = false;
          _eventsFailed = true;
        });
      }
    }
  }

  List<TeamEvent> _eventsOnDay(DateTime day) {
    final query = _query.trim().toLowerCase();
    return _events.where((event) {
      return ScheduleCalendarProjection.eventOverlapsDay(event, day) &&
          event.title.toLowerCase().contains(query);
    }).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<Game> get _listedGames => [...widget.games, ...widget.uninvitedGames];

  List<Game> get _visibleGames {
    final query = _query.trim().toLowerCase();
    final games = _listedGames.where((game) {
      if (_filter == SchedulePresentationFilter.withLocation &&
          (game.location == null || game.location!.trim().isEmpty)) {
        return false;
      }
      if (_filter == SchedulePresentationFilter.withoutLocation &&
          game.location != null &&
          game.location!.trim().isNotEmpty) {
        return false;
      }
      if (query.isEmpty) return true;
      return [game.homeTeam, game.awayTeam, game.location]
          .whereType<String>()
          .any((value) => value.toLowerCase().contains(query));
    }).toList()
      ..sort((left, right) => left.startAt.compareTo(right.startAt));
    return games;
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final games = _visibleGames;
    final groups = <DateTime, List<Game>>{};
    groups.addAll(ScheduleCalendarProjection.groupByLocalDay(games));
    return Scaffold(
      appBar: _combined ? null : AppBar(title: const Text('賽程探索')),
      body: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.all(AppSpacing.regular),
        children: [
          if (_combined)
            const AppPageTitle(
              title: '行事曆',
              subtitle: '選擇日期，查看當天的比賽和活動。',
            ),
          if (!widget.online)
            const AppStatusPanel(
              icon: Icons.cloud_off,
              title: '目前離線',
              message: '目前顯示已載入的賽事，活動需連線查看。',
            ),
          if (!_combined)
            const AppPageTitle(
              title: '球隊賽程',
              subtitle: '查看賽事，安排下一次上場。',
            ),
          if (_loadingEvents) const LinearProgressIndicator(),
          if (_eventsFailed)
            TextButton.icon(
              onPressed: _loadEvents,
              icon: const Icon(Icons.refresh),
              label: const Text('活動載入失敗，點此重試'),
            ),
          if (!_combined) const SizedBox(height: AppSpacing.regular),
          if (!_combined)
            Wrap(spacing: 8, children: [
              TextButton.icon(
                  key: const ValueKey('schedule-jump-today'),
                  icon: const Icon(Icons.today),
                  label: const Text('今天'),
                  onPressed: () => setState(() {
                        _selectedDay =
                            ScheduleCalendarProjection.dateOnly(_now());
                        _presentation = SchedulePresentation.week;
                      })),
              TextButton.icon(
                  key: const ValueKey('schedule-jump-next'),
                  icon: const Icon(Icons.skip_next),
                  label: const Text('下一場'),
                  onPressed: games
                          .where((game) =>
                              game.invited && game.startAt.isAfter(_now()))
                          .isEmpty
                      ? null
                      : () => setState(() {
                            _selectedDay =
                                ScheduleCalendarProjection.localGameDay(
                                    games.firstWhere((game) =>
                                        game.invited &&
                                        game.startAt.isAfter(_now())));
                            _presentation = SchedulePresentation.week;
                          })),
              TextButton.icon(
                  key: const ValueKey('schedule-toggle-filters'),
                  icon: Icon(_filtersExpanded ? Icons.expand_less : Icons.tune),
                  label: Text(_filtersExpanded
                      ? '收合篩選'
                      : '篩選・${_filterLabel(_filter)}・${games.length} 場'),
                  onPressed: () =>
                      setState(() => _filtersExpanded = !_filtersExpanded)),
            ]),
          if (!_combined && !_filtersExpanded && _query.trim().isNotEmpty)
            Text('搜尋：${_query.trim()}',
                style: Theme.of(context).textTheme.bodySmall),
          if (!_combined && _filtersExpanded)
            AppSurfaceCard(
              key: const ValueKey('schedule-filter-panel'),
              padding: const EdgeInsets.all(AppSpacing.regular),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    key: const ValueKey('schedule-search'),
                    controller: _searchController,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: '搜尋球隊或場地',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.compact),
                  Wrap(
                    spacing: AppSpacing.compact,
                    children: [
                      for (final filter in SchedulePresentationFilter.values)
                        ChoiceChip(
                          key: ValueKey('schedule-filter-${filter.name}'),
                          label: Text(_filterLabel(filter)),
                          selectedColor: Theme.of(context).colorScheme.primary,
                          labelStyle: TextStyle(
                              color: _filter == filter
                                  ? Theme.of(context).colorScheme.onPrimary
                                  : context.appTokens.text),
                          checkmarkColor:
                              Theme.of(context).colorScheme.onPrimary,
                          selected: _filter == filter,
                          onSelected: (_) => setState(() => _filter = filter),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.compact),
                  Wrap(
                    spacing: AppSpacing.compact,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AppStatusBadge(
                        key: const ValueKey('schedule-result-count'),
                        label: '符合條件：${games.length} 場',
                      ),
                      if (_query.isNotEmpty ||
                          _filter != SchedulePresentationFilter.all)
                        TextButton.icon(
                          key: const ValueKey('schedule-reset-filters'),
                          onPressed: () => setState(() {
                            _searchController.clear();
                            _query = '';
                            _filter = SchedulePresentationFilter.all;
                          }),
                          icon: const Icon(Icons.filter_alt_off_outlined),
                          label: const Text('清除篩選'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.compact),
          if (!_combined)
            SegmentedButton<SchedulePresentation>(
              key: const ValueKey('schedule-presentation-switch'),
              segments: [
                const ButtonSegment(
                    value: SchedulePresentation.month,
                    icon: Icon(Icons.calendar_month_outlined),
                    label: Text('月')),
                const ButtonSegment(
                    value: SchedulePresentation.week,
                    icon: Icon(Icons.view_week_outlined),
                    label: Text('週')),
                if (!_combined)
                  const ButtonSegment(
                      value: SchedulePresentation.agenda,
                      icon: Icon(Icons.view_agenda_outlined),
                      label: Text('列表')),
              ],
              selected: {_presentation},
              onSelectionChanged: (selection) =>
                  setState(() => _presentation = selection.single),
            ),
          const SizedBox(height: AppSpacing.compact),
          if (_presentation != SchedulePresentation.agenda)
            SizedBox(
              height: 48,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        key: const ValueKey('schedule-previous-period'),
                        tooltip: '上一期間',
                        onPressed: () => setState(() => _movePeriod(-1)),
                        icon: const Icon(Icons.chevron_left),
                      )),
                  Text(
                    _periodLabel(localizations),
                    textAlign: TextAlign.center,
                    key: const ValueKey('schedule-period-label'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Align(
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            key: const ValueKey('schedule-today'),
                            onPressed: () => setState(() {
                              _selectedDay =
                                  ScheduleCalendarProjection.dateOnly(_now());
                            }),
                            child: const Text('今天'),
                          ),
                          IconButton(
                            key: const ValueKey('schedule-next-period'),
                            tooltip: '下一期間',
                            onPressed: () => setState(() => _movePeriod(1)),
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      )),
                ],
              ),
            ),
          ..._presentationContents(localizations, games, groups),
        ],
      ),
    );
  }

  List<Widget> _presentationContents(
    MaterialLocalizations localizations,
    List<Game> games,
    Map<DateTime, List<Game>> groups,
  ) {
    final listed = _listedGames;
    final allGroups = ScheduleCalendarProjection.groupByLocalDay(listed);
    if (listed.isEmpty && !_combined) {
      return const [
        AppStatusPanel(
          key: ValueKey('schedule-empty'),
          icon: Icons.event_busy,
          title: '目前沒有賽事',
          message: '有新賽事時會顯示在這裡。',
        ),
      ];
    }
    if (_presentation == SchedulePresentation.agenda) {
      if (games.isEmpty) return [_noMatchPanel()];
      return [
        for (final entry in groups.entries)
          ..._daySection(localizations, entry.key, entry.value)
      ];
    }
    if (_presentation == SchedulePresentation.week) {
      return [
        for (final day in ScheduleCalendarProjection.weekDays(_selectedDay))
          ..._daySection(
            localizations,
            day,
            groups[day] ?? const [],
            events: _eventsOnDay(day),
            compactEmpty: true,
            emptyState:
                allGroups[day]?.isNotEmpty ?? false ? 'no-match' : 'no-games',
          ),
      ];
    }
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: AppSurfaceCard(
            padding: const EdgeInsets.all(AppSpacing.compact),
            child: Column(
              children: [
                if (_combined)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Wrap(
                      spacing: 14,
                      children: [
                        _calendarMarker(
                            Icons.sports_baseball, appStitchRed, '比賽'),
                        if (widget.uninvitedGames.isNotEmpty)
                          _calendarMarker(Icons.sports_baseball,
                              context.appTokens.muted, '還沒邀請'),
                        _calendarMarker(Icons.event_note_outlined,
                            context.appTokens.success, '活動'),
                      ],
                    ),
                  ),
                Padding(
                  key: const ValueKey('schedule-weekday-labels'),
                  padding:
                      const EdgeInsets.symmetric(vertical: AppSpacing.compact),
                  child: Row(
                    children: [
                      for (final weekday in const [
                        '一',
                        '二',
                        '三',
                        '四',
                        '五',
                        '六',
                        '日'
                      ])
                        Expanded(
                            child: Text(weekday,
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                        color: context.appTokens.muted))),
                    ],
                  ),
                ),
                if (_combined)
                  _combinedMonthGrid(localizations, groups)
                else
                  GridView.count(
                    key: const ValueKey('schedule-month-grid'),
                    crossAxisCount: 7,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      for (final (day, gameCount) in [
                        for (final day in ScheduleCalendarProjection.monthGrid(
                            _selectedDay))
                          (
                            day,
                            groups[day]?.length ?? 0,
                          ),
                      ])
                        Semantics(
                          selected: day == _selectedDay,
                          label:
                              '${localizations.formatFullDate(day)}，$gameCount 場符合賽事',
                          child: TextButton(
                            key: ValueKey('schedule-day-${_dayToken(day)}'),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.all(2),
                              backgroundColor: day == _selectedDay
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              foregroundColor: day == _selectedDay
                                  ? Theme.of(context).colorScheme.onPrimary
                                  : null,
                              side: day == _selectedDay
                                  ? BorderSide(
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                      width: 2,
                                    )
                                  : null,
                            ),
                            onPressed: () => setState(() => _selectedDay = day),
                            child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('${day.day}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800)),
                                  if (gameCount > 0)
                                    Text('$gameCount 場',
                                        style: const TextStyle(fontSize: 10)),
                                ]),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
      if (_combined)
        if (groups[_selectedDay]?.isNotEmpty == true ||
            _eventsOnDay(_selectedDay).isNotEmpty)
          ..._daySection(
              localizations, _selectedDay, groups[_selectedDay] ?? const [],
              events: _eventsOnDay(_selectedDay))
        else
          AppStatusPanel(
            key: ValueKey(_query.trim().isEmpty
                ? 'schedule-day-no-games'
                : 'schedule-day-no-match'),
            icon: Icons.event_busy,
            title: '這一天沒有符合的比賽或活動',
          )
      else if (!(allGroups[_selectedDay]?.isNotEmpty ?? false))
        const AppStatusPanel(
          key: ValueKey('schedule-day-no-games'),
          icon: Icons.event_busy,
          title: '這一天沒有賽事',
          message: '請選擇其他日期。',
        )
      else if (!(groups[_selectedDay]?.isNotEmpty ?? false))
        _noMatchPanel(key: const ValueKey('schedule-day-no-match'))
      else
        ..._daySection(localizations, _selectedDay, groups[_selectedDay]!),
    ];
  }

  Widget _calendarMarker(IconData icon, Color color, String label) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: color, size: 13),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(color: color, fontSize: 11)),
      ]);

  Widget _combinedMonthGrid(
      MaterialLocalizations localizations, Map<DateTime, List<Game>> games) {
    final days =
        ScheduleCalendarProjection.monthGrid(_selectedDay, compact: true);
    final colors = Theme.of(context).colorScheme;
    final tokens = context.appTokens;
    return Column(
      key: const ValueKey('schedule-month-grid'),
      children: [
        for (var start = 0; start < days.length; start += 7)
          _calendarWeek(days.sublist(start, start + 7), games, localizations,
              colors, tokens),
      ],
    );
  }

  Widget _calendarWeek(
    List<DateTime> days,
    Map<DateTime, List<Game>> games,
    MaterialLocalizations localizations,
    ColorScheme colors,
    AppVisualTokens tokens,
  ) {
    final activities = days.map(_eventsOnDay).toList();
    final today = ScheduleCalendarProjection.dateOnly(_now());
    final spans = <TeamEvent, List<int>>{};
    for (final (index, events) in activities.indexed) {
      for (final event in events) {
        spans.putIfAbsent(event, () => []).add(index);
      }
    }
    bool crossesMidnight(TeamEvent event) {
      final start = event.startAt.toLocal();
      final nextDay = DateTime(start.year, start.month, start.day + 1);
      return event.endAt?.isAfter(nextDay) ?? false;
    }

    final laneEnds = <int>[];
    final lines = <({TeamEvent event, int first, int last, int lane})>[];
    for (final entry in spans.entries.where((e) => crossesMidnight(e.key))) {
      final first = entry.value.first;
      final last = entry.value.last;
      var lane = laneEnds.indexWhere((end) => end < first);
      if (lane == -1) {
        lane = laneEnds.length;
        laneEnds.add(last);
      } else {
        laneEnds[lane] = last;
      }
      lines.add((event: entry.key, first: first, last: last, lane: lane));
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: LayoutBuilder(builder: (context, constraints) {
        final cellWidth = constraints.maxWidth / days.length;
        return Stack(
          children: [
            Row(
              children: [
                for (final (index, day) in days.indexed)
                  Expanded(
                    child: Semantics(
                      selected: day == _selectedDay,
                      label: '${localizations.formatFullDate(day)}，'
                          '${games[day]?.length ?? 0} 場比賽，${activities[index].length} 項活動',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: TextButton(
                          key: ValueKey('schedule-day-${_dayToken(day)}'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            padding:
                                EdgeInsets.only(bottom: laneEnds.length * 3.0),
                            backgroundColor: day == _selectedDay
                                ? tokens.hero
                                : games[day]?.isNotEmpty == true ||
                                        activities[index].isNotEmpty
                                    ? tokens.canvas
                                    : Colors.transparent,
                            foregroundColor: day == _selectedDay
                                ? Colors.white
                                : day.month != _selectedDay.month
                                    ? tokens.muted.withValues(alpha: 0.55)
                                    : games[day]?.isNotEmpty == true ||
                                            activities[index].isNotEmpty
                                        ? tokens.text
                                        : tokens.muted,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: day == today && day != _selectedDay
                                  ? BorderSide(color: tokens.hero, width: 1.5)
                                  : BorderSide.none,
                            ),
                          ),
                          onPressed: () => setState(() => _selectedDay = day),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('${day.day}',
                                  style: appNumericStyle(size: 19)),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  children: [
                                    for (final (invited, color) in [
                                      (true, appStitchRed),
                                      (false, tokens.muted),
                                    ])
                                      if (games[day]
                                              ?.where((game) =>
                                                  game.invited == invited)
                                              .length
                                          case final count? when count > 0)
                                        _calendarMarker(
                                            Icons.sports_baseball,
                                            day == _selectedDay
                                                ? Colors.white
                                                : color,
                                            '$count'),
                                    if (activities[index].length
                                        case final count when count > 0)
                                      _calendarMarker(
                                          Icons.event_note_outlined,
                                          day == _selectedDay
                                              ? Colors.white
                                              : tokens.success,
                                          '$count'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            for (final line in lines)
              _calendarEventUnderline(line.event, days, line.first, line.last,
                  line.lane, cellWidth),
          ],
        );
      }),
    );
  }

  Widget _calendarEventUnderline(TeamEvent event, List<DateTime> days,
      int first, int last, int lane, double cellWidth) {
    final tokens = context.appTokens;
    final startsHere =
        DateUtils.isSameDay(event.startAt.toLocal(), days[first]);
    final lastDay = days[last];
    final continues = ScheduleCalendarProjection.eventOverlapsDay(
        event, DateTime(lastDay.year, lastDay.month, lastDay.day + 1));
    return PositionedDirectional(
      start: (first + (startsHere ? .25 : 0)) * cellWidth,
      end: (days.length - last - 1 + (continues ? 0 : .25)) * cellWidth,
      bottom: 5.0 + lane * 3,
      height: 2,
      child: IgnorePointer(
        child: DecoratedBox(
          key: ValueKey('calendar-span-${event.id}-${_dayToken(days.first)}'),
          decoration: BoxDecoration(
            color: tokens.success,
            borderRadius: const BorderRadius.all(Radius.circular(1)),
          ),
          child: Stack(clipBehavior: Clip.none, children: [
            if (!startsHere)
              PositionedDirectional(
                  start: 0,
                  top: -3,
                  child:
                      Icon(Icons.arrow_right, size: 8, color: tokens.success)),
            if (continues)
              PositionedDirectional(
                  end: 0,
                  top: -3,
                  child:
                      Icon(Icons.arrow_right, size: 8, color: tokens.success)),
          ]),
        ),
      ),
    );
  }

  List<Widget> _daySection(
    MaterialLocalizations localizations,
    DateTime day,
    List<Game> games, {
    List<TeamEvent> events = const [],
    bool compactEmpty = false,
    String emptyState = 'no-match',
  }) =>
      [
        Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.only(
                top: AppSpacing.regular, bottom: AppSpacing.compact),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    localizations.formatFullDate(day),
                    key: ValueKey('schedule-date-${day.toIso8601String()}'),
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(color: context.appTokens.text),
                  ),
                ),
                if (games.isNotEmpty || events.isNotEmpty)
                  AppStatusBadge(
                    label: [
                      if (games.isNotEmpty) '${games.length} 場比賽',
                      if (events.isNotEmpty) '${events.length} 項活動',
                    ].join('・'),
                  ),
              ],
            ),
          ),
        ),
        if (games.isEmpty && events.isEmpty && compactEmpty)
          Padding(
            key: ValueKey('schedule-week-${_dayToken(day)}-$emptyState'),
            padding: const EdgeInsets.only(bottom: AppSpacing.compact),
            child: Text(_combined
                ? '這一天沒有符合的比賽或活動'
                : emptyState == 'no-games'
                    ? '沒有賽事'
                    : '沒有符合賽事'),
          ),
        for (final (_, tile) in [
          for (final game in games)
            (
              game.startAt,
              game.invited ? _gameTile(game) : _uninvitedTile(game)
            ),
          for (final event in events) (event.startAt, _eventTile(event, day)),
        ]..sort((a, b) => a.$1.compareTo(b.$1)))
          tile,
      ];

  Widget _eventTile(TeamEvent event, DateTime day) {
    final localizations = MaterialLocalizations.of(context);
    final start = event.startAt.toLocal();
    final end = event.endAt?.toLocal();
    final startsToday = DateUtils.isSameDay(start, day);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(start));
    final continued = end != null &&
        ScheduleCalendarProjection.eventOverlapsDay(
            event, DateTime(day.year, day.month, day.day + 1));
    final timing =
        startsToday ? (continued ? '$time 開始・跨日活動' : '$time 開始') : '跨日活動・接續';
    final endLabel = end == null
        ? ''
        : ' ・${localizations.formatShortDate(end)} '
            '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(end))} 結束';
    final dateRange = end != null && !DateUtils.isSameDay(start, end)
        ? '${start.month}/${start.day}–${end.month}/${end.day}\n'
        : '';
    return AppSurfaceCard(
      child: ListTile(
        key: ValueKey('calendar-event-${event.id}-${_dayToken(day)}'),
        leading: const Icon(Icons.event_note_outlined),
        title: Text(event.title),
        subtitle: Text('$dateRange${continued ? timing : '$timing$endLabel'}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openCalendarEvent(event),
      ),
    );
  }

  void _openCalendarEvent(TeamEvent event) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => EventDetailPage(
          api: widget.api,
          eventId: event.id,
          principalScope: widget.principalScope!,
          visibleGames: widget.games,
          onOpenReport: widget.onOpenReport,
          onTerminalSession: widget.onTerminalSession,
        ),
      ));

  Widget _uninvitedTile(Game game) {
    final muted = context.appTokens.muted;
    final time = MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(game.startAt.toLocal()));
    final location = game.location?.trim() ?? '';
    return AppSurfaceCard(
      child: ListTile(
        key: ValueKey('schedule-uninvited-${game.id}'),
        leading: Icon(Icons.sports_baseball, color: muted),
        title: Text('${game.homeTeam ?? '主隊'} vs ${game.awayTeam ?? '客隊'}',
            style: TextStyle(color: muted)),
        subtitle: Text(
            '$time${location.isEmpty ? '' : '・$location'}\n'
            '還沒開放回覆，發邀請時會通知你',
            style: TextStyle(color: muted)),
      ),
    );
  }

  Widget _gameTile(Game game) => NextAuthorizedGameCard(
        key: ValueKey('schedule-game-card-${game.id}'),
        tileKey: ValueKey('schedule-game-${game.id}'),
        api: widget.api,
        game: game,
        online: widget.online,
        showDate: false,
        allowOfflineOpen: true,
        onOpen: () async => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => widget.online
                ? GameDetailPage(
                    api: widget.api,
                    gameId: game.id,
                    onOpenReport: widget.onOpenReport)
                : CachedGameDetailPage(
                    game: game, onOpenReport: widget.onOpenReport),
          ),
        ),
      );

  AppStatusPanel _noMatchPanel({Key? key}) => AppStatusPanel(
        key: key ?? const ValueKey('schedule-no-match'),
        icon: Icons.manage_search_outlined,
        title: '找不到符合的賽事',
        message: '請調整搜尋文字或篩選條件。',
      );

  void _movePeriod(int delta) {
    _selectedDay = switch (_presentation) {
      SchedulePresentation.month =>
        DateTime(_selectedDay.year, _selectedDay.month + delta, 1),
      SchedulePresentation.week => _selectedDay.add(Duration(days: 7 * delta)),
      SchedulePresentation.agenda => DateTime(
          _selectedDay.year, _selectedDay.month + delta, _selectedDay.day),
    };
  }

  String _periodLabel(MaterialLocalizations localizations) =>
      switch (_presentation) {
        SchedulePresentation.month =>
          '${_selectedDay.year} 年 ${_selectedDay.month} 月',
        SchedulePresentation.week =>
          '${localizations.formatShortDate(ScheduleCalendarProjection.weekStart(_selectedDay))} – ${localizations.formatShortDate(ScheduleCalendarProjection.weekDays(_selectedDay).last)}',
        SchedulePresentation.agenda => '依日期排列',
      };

  String _dayToken(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  String _filterLabel(SchedulePresentationFilter filter) {
    switch (filter) {
      case SchedulePresentationFilter.all:
        return '全部';
      case SchedulePresentationFilter.withLocation:
        return '有場地';
      case SchedulePresentationFilter.withoutLocation:
        return '未定場地';
    }
  }
}

class MemberActionHome extends StatefulWidget {
  const MemberActionHome(
      {super.key,
      required this.api,
      required this.principalScope,
      required this.games,
      required this.online,
      required this.onOpenGame,
      this.showNextGameDay = false,
      this.controller,
      this.clock});
  final BasicApi api;
  final String principalScope;
  final List<Game> games;
  final bool online;
  final Future<void> Function(Game) onOpenGame;
  final bool showNextGameDay;
  final MemberActionController? controller;
  final DateTime Function()? clock;
  @override
  State<MemberActionHome> createState() => _MemberActionHomeState();
}

class _MemberActionHomeState extends State<MemberActionHome> {
  late final MemberActionController _controller;
  late final bool _ownsController;
  bool _replyBusy = false;

  Future<void> _refreshGame(Game game) =>
      _controller.refreshGame(game, online: widget.online);

  Future<void> _replyToTask(Game game) async {
    if (_replyBusy || !widget.online) return;
    final principal = widget.principalScope;
    final api = widget.api;
    setState(() => _replyBusy = true);
    try {
      await _showHomeReply(
        context: context,
        game: game,
        api: api,
        canSubmit: () =>
            mounted &&
            widget.online &&
            widget.principalScope == principal &&
            widget.api == api,
        onSaved: () => _controller.refreshGame(game, online: widget.online),
      );
    } finally {
      if (mounted) setState(() => _replyBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ??
        MemberActionController(widget.api.attendance, clock: widget.clock);
    _controller.load(
      principalScope: widget.principalScope,
      games: widget.games,
      online: widget.online,
    );
  }

  @override
  void didUpdateWidget(covariant MemberActionHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.games != widget.games ||
        oldWidget.online != widget.online ||
        oldWidget.principalScope != widget.principalScope) {
      _controller.load(
        principalScope: widget.principalScope,
        games: widget.games,
        online: widget.online,
      );
    }
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  Widget _countPill(BuildContext context,
      {required bool countKnown, required int count}) {
    final tokens = context.appTokens;
    final (label, foreground, background) = !countKnown
        ? ('待確認', tokens.muted, tokens.border)
        : count == 0
            ? ('都回覆了', tokens.success, tokens.successSoft)
            : ('$count 場待回覆', tokens.danger, tokens.dangerSoft);
    return Semantics(
      key: const ValueKey('action-home-count'),
      container: true,
      label: countKnown ? '已確認 $count 場待回覆' : '待回覆數量尚未確認',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(label,
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final tokens = context.appTokens;
          final pending = _controller.pending;
          final game = _controller.nearestAction;
          final nextDay = widget.showNextGameDay && widget.games.isNotEmpty
              ? widget.games.first.startAt.toLocal()
              : null;
          final nextGames = nextDay == null
              ? const <Game>[]
              : widget.games
                  .where((item) =>
                      DateUtils.isSameDay(item.startAt.toLocal(), nextDay))
                  .toList();
          final countKnown = pending.isNotEmpty ||
              _controller.state == MemberActionState.resolved ||
              _controller.state == MemberActionState.empty;
          final status = Wrap(
            spacing: AppSpacing.compact,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _countPill(context,
                  countKnown: countKnown, count: pending.length),
              Text(_controller.message(online: widget.online),
                  key: ValueKey('action-home-${_controller.state.name}'),
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: tokens.muted)),
              if (_controller.state == MemberActionState.retryableError)
                FilledButton.icon(
                  key: const ValueKey('action-home-retry'),
                  onPressed: () => _controller.load(
                    principalScope: widget.principalScope,
                    games: widget.games,
                    online: widget.online,
                  ),
                  icon: const Icon(Icons.refresh),
                  label: const Text('重新確認'),
                ),
            ],
          );
          final hero = nextDay == null
              ? null
              : Material(
                  key: const ValueKey('home-next-game-day'),
                  color: tokens.hero,
                  borderRadius: BorderRadius.circular(22),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Semantics(
                                header: true,
                                label: nextGames.length > 1
                                    ? '下一個比賽日，${nextGames.length} 場'
                                    : '下一場賽事',
                                child: ExcludeSemantics(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          nextGames.length > 1
                                              ? '下一個比賽日'
                                              : '下一場賽事',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(
                                                  color: tokens.heroMuted)),
                                      const SizedBox(height: 2),
                                      Text.rich(
                                        TextSpan(children: [
                                          TextSpan(
                                              text:
                                                  '${nextDay.month}/${nextDay.day} ',
                                              style: appNumericStyle(
                                                  size: 42,
                                                  color: Colors.white)),
                                          TextSpan(
                                              text: _weekdayLabel(nextDay),
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium
                                                  ?.copyWith(
                                                      color: tokens.heroMuted)),
                                        ]),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (nextGames.length > 1)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: tokens.highlight,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text('雙重賽',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(
                                            color: appBrandNavy,
                                            fontWeight: FontWeight.w700)),
                              ),
                          ],
                        ),
                        for (final item in nextGames) ...[
                          Divider(height: 24, color: tokens.heroBorder),
                          NextAuthorizedGameCard(
                            key: ValueKey('home-next-${item.id}'),
                            api: widget.api,
                            game: item,
                            online: widget.online,
                            hero: true,
                            sameDay: nextGames,
                            wrapInCard: false,
                            replyOverride: _controller.window
                                    .any((entry) => entry.id == item.id)
                                ? (
                                    known:
                                        _controller._known.containsKey(item.id),
                                    reply: _controller._known[item.id]
                                  )
                                : null,
                            actionKey: item.id == game?.id
                                ? const ValueKey('action-home-open-nearest')
                                : ValueKey('home-reply-${item.id}'),
                            onReplySaved: () => _controller.refreshGame(item,
                                online: widget.online),
                            onOpen: () async {
                              await widget.onOpenGame(item);
                              if (!mounted) return;
                              await _controller.refreshGame(item,
                                  online: widget.online);
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                );
          final others = pending
              .where((item) => !nextGames.any((next) => next.id == item.id))
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              status,
              if (hero != null) ...[
                const SizedBox(height: AppSpacing.regular),
                hero,
              ],
              if (others.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.generous),
                Text('其他待回覆', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: AppSpacing.compact),
                AppSurfaceCard(
                  child: Column(
                    children: [
                      for (final (index, item) in others.indexed) ...[
                        if (index > 0) Divider(height: 1, color: tokens.border),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              _GameDateBlock(start: item.startAt.toLocal()),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                        '${item.homeTeam ?? '主隊'} vs ${item.awayTeam ?? '客隊'}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall),
                                    Text(_formatGameDateTime(context, item),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                key: item.id == game?.id
                                    ? const ValueKey('action-home-open-nearest')
                                    : ValueKey('action-home-reply-${item.id}'),
                                onPressed: _replyBusy
                                    ? null
                                    : widget.online
                                        ? () => _replyToTask(item)
                                        : () => widget.onOpenGame(item),
                                child: Text(widget.online ? '回覆' : '查看'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      );
}

enum MemberActionState {
  loading,
  actionable,
  resolved,
  partialUnknown,
  empty,
  retryableError
}

class MemberActionController extends ChangeNotifier {
  MemberActionController(this._read, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final Future<AttendanceSnapshot> Function(String) _read;
  final DateTime Function() _clock;
  final Map<String, AttendanceReply?> _known = {};
  final Map<String, Future<void>> _inFlight = {};
  String? _principalScope;
  String? _contextKey;
  int _generation = 0;
  List<Game> window = const [];
  MemberActionState state = MemberActionState.loading;
  List<Game> get pending => window
      .where((game) =>
          _known.containsKey(game.id) &&
          (_known[game.id] == null ||
              _known[game.id] == AttendanceReply.undecided))
      .toList();
  List<Game> get unknown =>
      window.where((game) => !_known.containsKey(game.id)).toList();
  Game? get nearestAction => pending.isEmpty ? null : pending.first;
  static List<Game> selectWindow(List<Game> games, DateTime now) =>
      (List<Game>.of(games)..sort((a, b) => a.startAt.compareTo(b.startAt)))
          .where((game) => game.startAt.isAfter(now.toUtc()))
          .take(5)
          .toList(growable: false);
  Future<void> load({
    required String principalScope,
    required List<Game> games,
    required bool online,
  }) async {
    final nextWindow = selectWindow(games, _clock());
    final nextContext =
        '$principalScope|$online|${nextWindow.map((game) => game.id).join(',')}';
    if (_contextKey != nextContext) {
      _generation++;
      _contextKey = nextContext;
      if (_principalScope != principalScope) {
        _known.clear();
        _inFlight.clear();
        _principalScope = principalScope;
      }
    }
    final generation = _generation;
    window = nextWindow;
    if (window.isEmpty) {
      state = MemberActionState.empty;
      notifyListeners();
      return;
    }
    if (!online) {
      _project(online: false);
      return;
    }
    state = MemberActionState.loading;
    notifyListeners();
    var failed = false;
    final missing =
        window.where((game) => !_known.containsKey(game.id)).toList();
    for (var start = 0; start < missing.length; start += 3) {
      try {
        await Future.wait(
          missing.skip(start).take(3).map(
                (game) => _readOnce(game, generation),
              ),
        );
      } on Object {
        failed = true;
      }
    }
    if (generation != _generation) return;
    if (failed && unknown.isNotEmpty) {
      state = MemberActionState.retryableError;
      notifyListeners();
    } else {
      _project(online: true);
    }
  }

  Future<void> _readOnce(Game game, int generation) {
    final key = '$generation:${game.id}';
    return _inFlight.putIfAbsent(key, () async {
      try {
        final reply = (await _read(game.id)).ownReply;
        if (generation == _generation) _known[game.id] = reply;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  Future<void> refreshGame(Game game, {required bool online}) async {
    if (!online || !window.any((item) => item.id == game.id)) return;
    _known.remove(game.id);
    try {
      final generation = _generation;
      await _readOnce(game, generation);
      if (generation != _generation) return;
      _project(online: true);
    } on Object {
      state = MemberActionState.retryableError;
      notifyListeners();
    }
  }

  void remember(String gameId, AttendanceReply? reply) {
    _known[gameId] = reply;
  }

  void _project({required bool online}) {
    state = unknown.isNotEmpty
        ? MemberActionState.partialUnknown
        : pending.isNotEmpty
            ? MemberActionState.actionable
            : MemberActionState.resolved;
    notifyListeners();
  }

  String message({required bool online}) => switch (state) {
        MemberActionState.loading => '正在確認出席回覆，請稍候…',
        MemberActionState.actionable => '還有出席回覆等你確認，先從下一場開始。',
        MemberActionState.resolved => '近期賽事都已回覆，謝謝你！',
        MemberActionState.partialUnknown => online
            ? '另有 ${unknown.length} 場尚待確認，這裡只計算已確認的待回覆賽事。'
            : '目前離線，還有 ${unknown.length} 場回覆尚待確認；連線後再查看。',
        MemberActionState.empty => '目前沒有近期賽事，有新賽程時再來看看。',
        MemberActionState.retryableError => '部分出席回覆暫時無法確認，請重新確認或稍後再試。',
      };
}

class NextAuthorizedGameCard extends StatefulWidget {
  const NextAuthorizedGameCard(
      {super.key,
      required this.api,
      required this.game,
      required this.online,
      required this.onOpen,
      this.showDate = true,
      this.taskDateFirst = false,
      this.wrapInCard = true,
      this.allowOfflineOpen = false,
      this.tileKey,
      this.actionKey,
      this.onReplySaved,
      this.replyOverride,
      this.hero = false,
      this.inline = false,
      this.sameDay = const []});
  final BasicApi api;
  final Game game;
  final bool online;
  final FutureOr<void> Function() onOpen;
  final bool showDate, wrapInCard;
  final bool taskDateFirst;
  final bool allowOfflineOpen;
  final Key? tileKey, actionKey;
  final Future<void> Function()? onReplySaved;
  final ({bool known, AttendanceReply? reply})? replyOverride;

  /// Renders on the navy next-game-day card with inline reply options.
  final bool hero;

  /// Light date-and-reply block, used inside a notification card.
  final bool inline;

  /// Other games on the same day, named in the reply confirmation.
  final List<Game> sameDay;
  @override
  State<NextAuthorizedGameCard> createState() => _NextAuthorizedGameCardState();
}

class _NextAuthorizedGameCardState extends State<NextAuthorizedGameCard> {
  Future<AttendanceSnapshot>? _attendance;
  bool _replyBusy = false;
  bool _replySaving = false;

  /// The reply the server just stored, shown until the re-read lands.
  AttendanceReply? _storedReply;
  @override
  void initState() {
    super.initState();
    _loadAttendance();
  }

  void _loadAttendance() {
    _attendance = widget.online && widget.replyOverride == null
        ? widget.api.attendance(widget.game.id)
        : null;
  }

  @override
  void didUpdateWidget(covariant NextAuthorizedGameCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game.id != widget.game.id ||
        oldWidget.api != widget.api ||
        oldWidget.online != widget.online ||
        (oldWidget.replyOverride == null) != (widget.replyOverride == null)) {
      _loadAttendance();
    }
  }

  Widget _replyBadge(AttendanceReply? reply) {
    final badge = AppStatusBadge(
      label: _replyLabel(reply),
      large: true,
      tone: switch (reply) {
        AttendanceReply.attending => AppStatusTone.success,
        AttendanceReply.notAttending => AppStatusTone.danger,
        null => AppStatusTone.danger,
        _ => AppStatusTone.warning,
      },
    );
    if (!widget.online) return badge;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: _replyBusy ? null : _replyFromHome,
      child: badge,
    );
  }

  Future<void> _open() async {
    await widget.onOpen();
    if (mounted && widget.online && widget.replyOverride == null) {
      setState(_loadAttendance);
    }
  }

  Future<void> _replyFromHome([AttendanceReply? initial]) async {
    if (_replyBusy || !widget.online) return;
    final game = widget.game;
    final api = widget.api;
    setState(() => _replyBusy = true);
    try {
      await _showHomeReply(
        context: context,
        game: game,
        api: api,
        initial: initial,
        sameDay: widget.sameDay,
        canSubmit: () =>
            mounted &&
            widget.online &&
            widget.game.id == game.id &&
            widget.api == api,
        onSubmitting: (saving) {
          if (mounted) setState(() => _replySaving = saving);
        },
        onStored: (reply) {
          if (mounted) setState(() => _storedReply = reply);
        },
        onSaved: () async {
          final stored = _storedReply;
          try {
            await widget.onReplySaved?.call();
            if (mounted && widget.replyOverride == null) {
              setState(_loadAttendance);
              await _attendance;
            }
            if (mounted && _storedReply == stored) {
              setState(() => _storedReply = null);
            }
          } on Object {
            // The stored reply stays on the card; the server already has it.
          }
        },
      );
    } finally {
      if (mounted) setState(() => _replyBusy = false);
    }
  }

  /// Dims the reply options and says the reply is being updated while the
  /// confirmation sheet is saving it.
  Widget _savingOverlay({required bool onHero, required Widget child}) {
    if (!_replySaving) return child;
    final tokens = context.appTokens;
    final color = onHero ? Colors.white : tokens.text;
    return Stack(alignment: Alignment.center, children: [
      Opacity(opacity: 0.35, child: IgnorePointer(child: child)),
      Semantics(
        liveRegion: true,
        child: Row(
          key: ValueKey('home-reply-updating-${widget.game.id}'),
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: color),
            ),
            const SizedBox(width: 10),
            Text('出席回覆更新中…',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(color: color, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    ]);
  }

  Widget _replyAction({required bool unanswered}) {
    final label = Text(_replyBusy
        ? '處理中'
        : unanswered
            ? '回覆出席'
            : '變更回覆');
    final onPressed = _replyBusy ? null : _replyFromHome;
    return unanswered
        ? FilledButton(
            key: widget.actionKey, onPressed: onPressed, child: label)
        : TextButton(key: widget.actionKey, onPressed: onPressed, child: label);
  }

  /// Resolves the current reply from the override or the attendance read.
  Widget _withReply(
      Widget Function(bool known, AttendanceReply? reply, String? pending)
          builder) {
    if (!widget.online) return builder(false, null, '離線・非最新');
    if (_storedReply case final stored?) return builder(true, stored, null);
    if (widget.replyOverride case final status?) {
      return status.known
          ? builder(true, status.reply, null)
          : builder(false, null, '暫時未確認');
    }
    return FutureBuilder<AttendanceSnapshot>(
      future: _attendance,
      builder: (_, snapshot) {
        if (snapshot.hasError) return builder(false, null, '暫時無法確認');
        if (!snapshot.hasData) return builder(false, null, '正在確認出席');
        return builder(true, snapshot.data!.ownReply, null);
      },
    );
  }

  Widget _buildHero(BuildContext context) {
    final tokens = context.appTokens;
    final start = widget.game.startAt.toLocal();
    final location = widget.game.location?.trim();
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(start),
        alwaysUse24HourFormat: true);
    return _withReply((known, reply, pending) {
      final badge = _replySaving
          ? const AppStatusBadge(label: '更新中', large: true)
          : pending != null
              ? AppStatusBadge(label: pending, large: true)
              : KeyedSubtree(
                  key: widget.actionKey ??
                      ValueKey('home-reply-${widget.game.id}'),
                  child: _replyBadge(reply),
                );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: widget.tileKey ?? ValueKey('game-${widget.game.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: widget.online || widget.allowOfflineOpen ? _open : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(time,
                      style: appNumericStyle(size: 30, color: Colors.white)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.game.homeTeam ?? '主隊'} vs ${widget.game.awayTeam ?? '客隊'}',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            location == null || location.isEmpty
                                ? '場地未定'
                                : location,
                            if (widget.game.durationMinutes != null)
                              '${widget.game.durationMinutes} 分鐘',
                          ].join('・'),
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: tokens.heroMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topRight,
                      child: badge,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _savingOverlay(
            onHero: true,
            child: _attendanceReplyOptions(
              keyPrefix: 'home-option-${widget.game.id}',
              onHero: true,
              selected: reply,
              isEnabled: (_) => widget.online && known && !_replyBusy,
              onReply: (option) => _replyFromHome(option),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildInline(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final start = widget.game.startAt.toLocal();
    final location = widget.game.location?.trim();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final clock =
        '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
    return _withReply((known, reply, pending) {
      final badge = _replySaving
          ? const AppStatusBadge(label: '更新中', large: true)
          : pending != null
              ? AppStatusBadge(label: pending, large: true)
              : KeyedSubtree(
                  key: widget.actionKey ??
                      ValueKey('home-reply-${widget.game.id}'),
                  child: _replyBadge(reply),
                );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: widget.tileKey ?? ValueKey('game-${widget.game.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: widget.online || widget.allowOfflineOpen ? _open : null,
            child: Row(children: [
              Container(
                width: 58,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: tokens.hero,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(children: [
                  Text('${start.month}/${start.day}',
                      style: appNumericStyle(size: 20, color: Colors.white)),
                  Text('週${weekdays[start.weekday - 1]}',
                      style: textTheme.labelSmall
                          ?.copyWith(color: tokens.heroMuted)),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '${widget.game.homeTeam ?? '主隊'} vs ${widget.game.awayTeam ?? '客隊'}',
                        style: textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                        [
                          clock,
                          location == null || location.isEmpty
                              ? '場地未定'
                              : location,
                        ].join('・'),
                        style:
                            textTheme.bodySmall?.copyWith(color: tokens.muted)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: badge,
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          _savingOverlay(
            onHero: false,
            child: _attendanceReplyOptions(
              keyPrefix: 'home-option-${widget.game.id}',
              selected: reply,
              isEnabled: (_) => widget.online && known && !_replyBusy,
              onReply: (option) => _replyFromHome(option),
            ),
          ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hero) return _buildHero(context);
    if (widget.inline) return _buildInline(context);
    final tile = ListTile(
      key: widget.tileKey ?? ValueKey('game-${widget.game.id}'),
      contentPadding: widget.showDate
          ? const EdgeInsets.all(AppSpacing.regular)
          : const EdgeInsets.fromLTRB(16, 10, 12, 10),
      leading: widget.showDate
          ? Container(
              key: const ValueKey('next-game-date'),
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('${widget.game.startAt.toLocal().month}月',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onPrimary)),
                  Text('${widget.game.startAt.toLocal().day}',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(
                              color: Theme.of(context).colorScheme.onPrimary)),
                ],
              ),
            )
          : SizedBox(
              width: 56,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  MaterialLocalizations.of(context).formatTimeOfDay(
                      TimeOfDay.fromDateTime(widget.game.startAt.toLocal()),
                      alwaysUse24HourFormat: true),
                  style: appNumericStyle(
                      size: 24, color: Theme.of(context).colorScheme.primary),
                ),
              ),
            ),
      title: Text(
        widget.taskDateFirst
            ? _formatGameDateTime(context, widget.game)
            : '${widget.game.homeTeam ?? '主隊'} vs ${widget.game.awayTeam ?? '客隊'}',
        style: widget.showDate
            ? Theme.of(context).textTheme.titleLarge
            : Theme.of(context).textTheme.titleMedium,
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: AppSpacing.compact),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.online)
              const AppStatusBadge(label: '離線・非最新', large: true)
            else if (_storedReply case final stored?)
              _replyBadge(stored)
            else if (widget.replyOverride case final status?)
              status.known
                  ? _replyBadge(status.reply)
                  : const AppStatusBadge(label: '暫時未確認', large: true)
            else
              FutureBuilder<AttendanceSnapshot>(
                future: _attendance,
                builder: (_, snapshot) {
                  if (snapshot.hasError) {
                    return const AppStatusBadge(label: '暫時無法確認', large: true);
                  }
                  if (!snapshot.hasData) {
                    return const AppStatusBadge(label: '正在確認出席', large: true);
                  }
                  return _replyBadge(snapshot.data!.ownReply);
                },
              ),
            const SizedBox(height: AppSpacing.compact),
            Text(
              widget.taskDateFirst
                  ? '${widget.game.homeTeam ?? '主隊'} vs ${widget.game.awayTeam ?? '客隊'}'
                  : widget.showDate
                      ? _formatGameMetadata(
                          MaterialLocalizations.of(context), widget.game)
                      : [
                          widget.game.location?.trim().isNotEmpty == true
                              ? widget.game.location!.trim()
                              : '場地未定',
                          if (widget.game.durationMinutes != null)
                            '${widget.game.durationMinutes} 分鐘',
                        ].join('・'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      trailing: widget.actionKey == null || !widget.online
          ? const Icon(Icons.chevron_right)
          : switch (widget.replyOverride) {
              final status? =>
                _replyAction(unanswered: !status.known || status.reply == null),
              null => FutureBuilder<AttendanceSnapshot>(
                  future: _attendance,
                  builder: (_, snapshot) =>
                      _replyAction(unanswered: snapshot.data?.ownReply == null),
                ),
            },
      onTap: widget.online || widget.allowOfflineOpen ? _open : null,
    );
    return widget.wrapInCard ? AppSurfaceCard(child: tile) : tile;
  }
}

Future<void> _showHomeReply({
  required BuildContext context,
  required Game game,
  required BasicApi api,
  required bool Function() canSubmit,
  required Future<void> Function() onSaved,
  AttendanceReply? initial,
  List<Game> sameDay = const [],
  ValueChanged<bool>? onSubmitting,
  ValueChanged<AttendanceReply>? onStored,
}) async {
  AttendanceReply? selected = initial;
  final others = sameDay.where((other) => other.id != game.id).toList();
  var saving = false;
  Object? failure;

  // The sheet stays open with a spinner until the server has stored the
  // reply, so a slow server never looks like a lost tap. The stored reply is
  // shown at once; the follow-up re-reads run in the background.
  Future<void> submit(
      BuildContext sheetContext, void Function(VoidCallback) update) async {
    final reply = selected;
    if (saving || reply == null || !context.mounted || !canSubmit()) return;
    update(() => saving = true);
    onSubmitting?.call(true);
    try {
      final result = await api.reply(game.id, reply, online: true);
      if (context.mounted && canSubmit()) {
        onStored?.call(result.reply);
        unawaited(Future<void>(onSaved).then((_) {}, onError: (Object _) {}));
      }
    } on Object catch (error) {
      failure = error;
    } finally {
      onSubmitting?.call(false);
      if (sheetContext.mounted) Navigator.pop(sheetContext);
    }
  }

  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: !saving,
          child: SafeArea(
            child: SingleChildScrollView(
              key: const ValueKey('home-reply-sheet'),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text('確認出席回覆',
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  const SizedBox(height: 14),
                  _GameReplyHeading(game: game),
                  const SizedBox(height: 14),
                  _attendanceReplyOptions(
                    keyPrefix: 'home-reply-option',
                    dialog: true,
                    selected: selected,
                    isEnabled: (_) => !saving,
                    onReply: (option) => update(() => selected = option),
                  ),
                  for (final other in others) ...[
                    const SizedBox(height: 12),
                    AppNoticePanel(
                      key: ValueKey('home-reply-same-day-${other.id}'),
                      title: '同一天還有比賽',
                      message:
                          '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(other.startAt.toLocal()))}'
                          ' ${other.homeTeam ?? '主隊'} vs ${other.awayTeam ?? '客隊'}'
                          '需要另外回覆。',
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                            onPressed: saving
                                ? null
                                : () => Navigator.pop(sheetContext),
                            style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(52)),
                            child: const Text('取消')),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                            key: const ValueKey('home-reply-confirm'),
                            onPressed: selected == null || saving
                                ? null
                                : () => submit(sheetContext, update),
                            style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52)),
                            child: saving
                                ? const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox.square(
                                        key: ValueKey('home-reply-saving'),
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2.4),
                                      ),
                                      SizedBox(width: 10),
                                      Text('送出中'),
                                    ],
                                  )
                                : const Text('確認回覆')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  } on Object catch (error) {
    failure = error;
  }
  final error = failure;
  if (error != null) {
    if (!context.mounted || !canSubmit()) return;
    final message = switch (error) {
      MutationPendingException() ||
      MutationUncertainException() =>
        '回覆結果待確認。請開啟這場賽事確認或重試。',
      _ => '回覆未能更新，請稍後重試。',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

const _weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

String _weekdayLabel(DateTime local) => '週${_weekdayLabels[local.weekday - 1]}';

/// Compact month/day block with condensed numerals.
class _GameDateBlock extends StatelessWidget {
  const _GameDateBlock({required this.start});
  final DateTime start;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return SizedBox(
      width: 52,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${start.month}/${start.day}',
                style: appNumericStyle(
                    size: 24, color: Theme.of(context).colorScheme.primary)),
            const SizedBox(height: 2),
            Text(_weekdayLabel(start),
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: tokens.muted)),
          ],
        ),
      ),
    );
  }
}

class _GameReplyHeading extends StatelessWidget {
  const _GameReplyHeading({required this.game});

  final Game game;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final start = game.startAt.toLocal();
    final date = localizations.formatFullDate(start);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(start));
    final location = game.location?.trim();
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.appTokens;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.canvas,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$date $time', style: textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(location == null || location.isEmpty ? '場地未定' : location,
              style: textTheme.bodyMedium?.copyWith(color: tokens.muted)),
          const SizedBox(height: 6),
          Text('${game.homeTeam ?? '主隊'} vs ${game.awayTeam ?? '客隊'}',
              style: textTheme.bodySmall),
        ],
      ),
    );
  }
}

enum PublishingAudience { individual, game, team }

/// Searchable teammate list, most responsive first.  Pops the chosen
/// [NotificationRecipient], or `false` to fall back to typing an ID.
class _RecipientPickerSheet extends StatefulWidget {
  const _RecipientPickerSheet({required this.load, required this.rateLabel});

  final Future<List<NotificationRecipient>> Function() load;
  final String Function(NotificationRecipient) rateLabel;

  @override
  State<_RecipientPickerSheet> createState() => _RecipientPickerSheetState();
}

class _RecipientPickerSheetState extends State<_RecipientPickerSheet> {
  late final Future<List<NotificationRecipient>> _recipients = widget.load();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            16, 0, 16, MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('選擇隊員',
              style:
                  textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('依近 12 場比賽的回覆率排序，常回覆的在前面。',
              style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('recipient-search'),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜尋名字',
              isDense: true,
            ),
            onChanged: (value) => setState(() => _query = value.trim()),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<NotificationRecipient>>(
              future: _recipients,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Column(children: [
                    const SizedBox(height: 24),
                    const Text('讀不到隊員名單。'),
                    TextButton(
                      key: const ValueKey('recipient-manual'),
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('改為輸入 Person ID'),
                    ),
                  ]);
                }
                final all = snapshot.data;
                if (all == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                final shown = _query.isEmpty
                    ? all
                    : all
                        .where((recipient) => recipient.displayName
                            .toLowerCase()
                            .contains(_query.toLowerCase()))
                        .toList();
                if (shown.isEmpty) {
                  return const Center(child: Text('沒有符合的隊員'));
                }
                return ListView.separated(
                  itemCount: shown.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final recipient = shown[index];
                    return ListTile(
                      key: ValueKey('recipient-${recipient.personId}'),
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor: tokens.hero,
                        child: Text(
                            recipient.displayName.isEmpty
                                ? '?'
                                : recipient.displayName.characters.first,
                            style: const TextStyle(
                                color: appBrandGold,
                                fontWeight: FontWeight.w700)),
                      ),
                      title: Text(recipient.displayName),
                      subtitle: recipient.observedGames == 0
                          ? null
                          : Text('近 ${recipient.observedGames} 場回 '
                              '${recipient.observedReplies} 場'),
                      trailing: Text(widget.rateLabel(recipient),
                          style: textTheme.labelLarge
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      onTap: () => Navigator.pop(context, recipient),
                    );
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class OfficerNotificationPublishingPage extends StatefulWidget {
  const OfficerNotificationPublishingPage({
    super.key,
    required this.client,
    required this.games,
    this.ids,
    this.reminder,
    this.recipients,
  });
  final NotificationPublishingClient client;
  final List<Game> games;
  final SecureIds? ids;

  /// Lets officers pick a teammate by name; without it, Person ID is typed.
  final NotificationRecipientDirectory? recipients;

  /// Prefills a personal notification that opens [ReminderRequest.gameId].
  final ReminderRequest? reminder;
  @override
  State<OfficerNotificationPublishingPage> createState() =>
      _OfficerNotificationPublishingPageState();
}

/// Mirrors `shared_module.settings.current_team_aliases`.
const currentTeamAliases = {'臺大', '台大', 'NTUBTOB'};

/// Fixed title for a notification about one game: date, time and the
/// opponent only.  Falls back to both teams when neither is ours.
String gameNotificationTitle(Game game) {
  const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  final local = game.startAt.toLocal();
  final time = '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  final home = game.homeTeam?.trim();
  final away = game.awayTeam?.trim();
  final opponent = currentTeamAliases.contains(home)
      ? away
      : currentTeamAliases.contains(away)
          ? home
          : null;
  final matchup = opponent != null && opponent.isNotEmpty
      ? 'vs $opponent'
      : '${home ?? '主隊'} vs ${away ?? '客隊'}';
  return '${local.month}/${local.day}（${weekdays[local.weekday - 1]}）'
      '$time $matchup';
}

class _OfficerNotificationPublishingPageState
    extends State<OfficerNotificationPublishingPage> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _personId = TextEditingController();
  var _armed = false;
  PublishingAudience audience = PublishingAudience.team;
  String? gameId;

  /// Game a personal notification opens; null opens the notification itself.
  String? linkedGameId;
  NotificationRecipient? _recipient;
  bool _manualPersonId = false;
  Map<String, dynamic>? preview;
  Map<String, dynamic>? draft;
  String? commandKey;
  String? outcome;
  bool busy = false;
  late final SecureIds _ids;

  @override
  void initState() {
    super.initState();
    _ids = widget.ids ?? SecureIds();
    if (widget.games.isNotEmpty) gameId = widget.games.first.id;
    final reminder = widget.reminder;
    if (reminder != null) {
      audience = PublishingAudience.individual;
      _personId.text = reminder.personId;
      linkedGameId = reminder.gameId;
      _body.text = _clip(
          '${reminder.displayName}，${reminder.gameLabel} 還沒收到你的出席回覆，'
          '點這則通知就能直接回覆。',
          500);
    }
  }

  /// The game this notification is about, which fixes its title.
  String? get _titleGameId => switch (audience) {
        PublishingAudience.game => gameId,
        PublishingAudience.individual => linkedGameId,
        PublishingAudience.team => null,
      };

  String? get _fixedTitle {
    final id = _titleGameId;
    if (id == null) return null;
    for (final game in widget.games) {
      if (game.id == id) return _clip(gameNotificationTitle(game), 120);
    }
    // A report reminder can name a game the composer was not given.
    final reminder = widget.reminder;
    if (reminder != null && reminder.gameId == id) {
      return _clip(reminder.gameLabel, 120);
    }
    return null;
  }

  String get _effectiveTitle => _fixedTitle ?? _title.text.trim();

  static String _clip(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);

  // Same wording as the fixed title, so doubleheaders differ by time.
  static String _gameOption(Game game) => gameNotificationTitle(game);

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _personId.dispose();
    super.dispose();
  }

  Map<String, dynamic> _draft() {
    final audienceValue = switch (audience) {
      PublishingAudience.individual => {
          'type': 'individual',
          'person_id': _personId.text.trim(),
        },
      PublishingAudience.game => {'type': 'game', 'game_id': gameId},
      PublishingAudience.team => {'type': 'team'},
    };
    return {
      'type': switch (audience) {
        PublishingAudience.individual => 'officer_personal',
        PublishingAudience.game => 'officer_game_broadcast',
        PublishingAudience.team => 'officer_team_broadcast',
      },
      'title': _effectiveTitle,
      'body': _body.text.trim(),
      'audience': audienceValue,
      'destination': audience == PublishingAudience.game
          ? {'type': 'game', 'game_id': gameId}
          : audience == PublishingAudience.individual && linkedGameId != null
              ? {'type': 'game', 'game_id': linkedGameId}
              : {'type': 'notification'},
    };
  }

  Future<void> _preview() async {
    if (busy) return;
    setState(() {
      busy = true;
      preview = null;
      commandKey = null;
      outcome = null;
    });
    try {
      final nextDraft = _draft();
      final nextPreview = await widget.client.preview(nextDraft);
      if (!mounted) return;
      setState(() {
        draft = nextDraft;
        preview = nextPreview;
        commandKey = _ids.next();
        _armed = false;
      });
    } on Object {
      if (mounted) setState(() => outcome = '預覽失敗，通知還沒預約');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _confirm() async {
    final currentPreview = preview;
    final currentDraft = draft;
    final currentKey = commandKey;
    if (busy ||
        currentPreview == null ||
        currentDraft == null ||
        currentKey == null) {
      return;
    }
    if (!_armed) return;
    setState(() => busy = true);
    try {
      await widget.client.confirm(currentDraft, currentPreview, currentKey);
      if (!mounted) return;
      setState(() {
        preview = null;
        draft = null;
        commandKey = null;
        _armed = false;
        outcome = '已預約成功';
      });
    } on Object {
      if (mounted) setState(() => outcome = '預約失敗；請重新預覽收件人');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  InputDecoration _field(String label, {String? hint}) {
    final tokens = context.appTokens;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color));
    return InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: tokens.canvas,
      border: border(tokens.border),
      enabledBorder: border(tokens.border),
      focusedBorder: border(Theme.of(context).colorScheme.primary),
    );
  }

  Widget _section(String title, List<Widget> children, {String? note}) {
    final textTheme = Theme.of(context).textTheme;
    return AppSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        if (note != null) ...[
          const SizedBox(height: 2),
          Text(note,
              style: textTheme.bodySmall
                  ?.copyWith(color: context.appTokens.muted)),
        ],
        const SizedBox(height: 12),
        ...children,
      ]),
    );
  }

  static String _rateLabel(NotificationRecipient recipient) =>
      recipient.responseRate == null
          ? '尚無紀錄'
          : '回覆率 ${recipient.responseRate}%';

  Widget _recipientPicker() {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final selected = _recipient;
    return Material(
      key: const ValueKey('publishing-recipient-picker'),
      color: tokens.canvas,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : _pickRecipient,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: tokens.hero,
              child: selected == null
                  ? const Icon(Icons.person_search_outlined,
                      color: appBrandGold, size: 20)
                  : Text(
                      selected.displayName.isEmpty
                          ? '?'
                          : selected.displayName.characters.first,
                      style: const TextStyle(
                          color: appBrandGold, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: selected == null
                  ? Text('選擇隊員',
                      style:
                          textTheme.titleSmall?.copyWith(color: tokens.muted))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Text(selected.displayName,
                              style: textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          Text(_rateLabel(selected),
                              style: textTheme.bodySmall
                                  ?.copyWith(color: tokens.muted)),
                        ]),
            ),
            Icon(Icons.unfold_more, color: tokens.muted),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickRecipient() async {
    final directory = widget.recipients;
    if (directory == null) return;
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RecipientPickerSheet(
        load: directory.load,
        rateLabel: _rateLabel,
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      preview = null;
      if (picked is NotificationRecipient) {
        _recipient = picked;
        _personId.text = picked.personId;
      } else {
        // The list could not load; let the officer type a Person ID.
        _manualPersonId = true;
      }
    });
  }

  Widget _pushPreview() {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final title = _effectiveTitle;
    final body = _body.text.trim();
    return Container(
      key: const ValueKey('publishing-push-preview'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.hero,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const AppTeamLogo(size: 36),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('臺大校友比賽報你知',
                    style: textTheme.labelSmall
                        ?.copyWith(color: tokens.heroMuted)),
              ),
              Text('現在',
                  style:
                      textTheme.labelSmall?.copyWith(color: tokens.heroMuted)),
            ]),
            const SizedBox(height: 2),
            Text(title.isEmpty ? '標題' : title,
                style: textTheme.titleSmall?.copyWith(
                    color: title.isEmpty ? tokens.heroMuted : Colors.white,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(body.isEmpty ? '通知內容會顯示在這裡' : body,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                    color: body.isEmpty ? tokens.heroMuted : Colors.white)),
          ]),
        ),
      ]),
    );
  }

  void _setAudience(PublishingAudience value) => setState(() {
        audience = value;
        preview = null;
      });

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final reminder = widget.reminder;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: Text(reminder == null ? '預約隊務通知' : '提醒回覆'),
        backgroundColor: tokens.canvas,
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.regular),
        children: [
          _section('寄給誰', [
            SegmentedButton<PublishingAudience>(
              key: const ValueKey('publishing-audience'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                    value: PublishingAudience.individual,
                    icon: Icon(Icons.person_outline),
                    label: Text('個人')),
                ButtonSegment(
                    value: PublishingAudience.game,
                    icon: Icon(Icons.sports_baseball_outlined),
                    label: Text('賽事成員')),
                ButtonSegment(
                    value: PublishingAudience.team,
                    icon: Icon(Icons.groups_outlined),
                    label: Text('全隊')),
              ],
              selected: {audience},
              onSelectionChanged:
                  busy ? null : (value) => _setAudience(value.single),
            ),
            if (audience != PublishingAudience.individual) ...[
              const SizedBox(height: 8),
              Text(
                audience == PublishingAudience.game
                    ? '正式球員，加上這場比賽時仍在期限內的客座球員'
                    : '所有正式球員（不含客座）',
                key: const ValueKey('publishing-audience-scope'),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: tokens.muted),
              ),
            ],
            const SizedBox(height: 12),
            if (audience == PublishingAudience.individual && reminder != null)
              Container(
                key: const ValueKey('publishing-recipient'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.canvas,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: tokens.hero,
                    child: Text(
                        reminder.displayName.isEmpty
                            ? '?'
                            : reminder.displayName.characters.first,
                        style: const TextStyle(
                            color: appBrandGold, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(reminder.displayName,
                              style: textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          Text('這場還沒回覆',
                              style: textTheme.bodySmall
                                  ?.copyWith(color: tokens.muted)),
                        ]),
                  ),
                ]),
              )
            else if (audience == PublishingAudience.individual &&
                widget.recipients != null &&
                !_manualPersonId)
              _recipientPicker()
            else if (audience == PublishingAudience.individual)
              TextField(
                key: const ValueKey('publishing-person-id'),
                controller: _personId,
                decoration: _field('Person ID', hint: 'person_123'),
              )
            else if (audience == PublishingAudience.game)
              DropdownButtonFormField<String>(
                key: const ValueKey('publishing-game-id'),
                initialValue: gameId,
                isExpanded: true,
                decoration: _field('賽事'),
                items: [
                  for (final game in widget.games)
                    DropdownMenuItem(
                        value: game.id, child: Text(_gameOption(game))),
                ],
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                          gameId = value;
                          preview = null;
                        }),
              )
            else
              Text('所有可收通知的隊員。',
                  style: textTheme.bodyMedium?.copyWith(color: tokens.muted)),
            if (audience == PublishingAudience.individual) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                key: const ValueKey('publishing-linked-game'),
                initialValue: linkedGameId,
                isExpanded: true,
                decoration: _field('點開後前往'),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text('通知內容')),
                  if (linkedGameId != null &&
                      !widget.games.any((game) => game.id == linkedGameId))
                    DropdownMenuItem<String?>(
                        value: linkedGameId,
                        child: Text(reminder?.gameLabel ?? '指定賽事')),
                  for (final game in widget.games)
                    DropdownMenuItem<String?>(
                        value: game.id, child: Text(_gameOption(game))),
                ],
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                          linkedGameId = value;
                          preview = null;
                        }),
              ),
            ],
          ]),
          const SizedBox(height: AppSpacing.compact),
          _section('內容', [
            if (_fixedTitle case final fixed?)
              InputDecorator(
                key: const ValueKey('publishing-fixed-title'),
                decoration: _field('標題').copyWith(
                  helperText: '選定比賽時，標題固定為日期時間與對手',
                  suffixIcon: const Icon(Icons.lock_outline, size: 18),
                ),
                child: Text(fixed,
                    style: textTheme.bodyLarge
                        ?.copyWith(fontWeight: FontWeight.w700)),
              )
            else
              TextField(
                key: const ValueKey('publishing-title'),
                controller: _title,
                maxLength: 120,
                onChanged: (_) => setState(() => preview = null),
                decoration: _field('標題'),
              ),
            const SizedBox(height: 12),
            const SizedBox(height: 4),
            TextField(
              key: const ValueKey('publishing-body'),
              controller: _body,
              maxLength: 500,
              minLines: 3,
              maxLines: 6,
              onChanged: (_) => setState(() => preview = null),
              decoration: _field('內容', hint: '純文字，最多 500 字'),
            ),
            const SizedBox(height: 4),
            Text('推播看起來會像這樣',
                style: textTheme.labelMedium?.copyWith(color: tokens.muted)),
            const SizedBox(height: 6),
            _pushPreview(),
          ]),
          const SizedBox(height: AppSpacing.regular),
          FilledButton.icon(
            key: const ValueKey('publishing-preview'),
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: busy ? null : _preview,
            icon: const Icon(Icons.groups_outlined),
            label: const Text('預覽收件人'),
          ),
          if (preview != null) ...[
            const SizedBox(height: AppSpacing.regular),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.warningSoft,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: tokens.warning),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      key: const ValueKey('publishing-preview-result'),
                      liveRegion: true,
                      label: '預覽收件人 ${preview!['recipient_count']} 人',
                      child: ExcludeSemantics(
                        child: Text.rich(
                            TextSpan(children: [
                              const TextSpan(text: '將寄給 '),
                              TextSpan(
                                  text: '${preview!['recipient_count']}',
                                  style: appNumericStyle(
                                      size: 26, color: tokens.text)),
                              const TextSpan(text: ' 人'),
                            ]),
                            style: textTheme.titleMedium),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('預約後會依序推播與寄出，無法收回。請確認收件人無誤。',
                        style: textTheme.bodySmall),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      key: const ValueKey('publishing-confirmation'),
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48)),
                      onPressed: !busy && !_armed
                          ? () => setState(() => _armed = true)
                          : null,
                      child: Text(_armed
                          ? '收件人已確認'
                          : '預約通知給 ${preview!['recipient_count']} 人'),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const ValueKey('publishing-confirm'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48)),
                      onPressed: !busy && _armed ? _confirm : null,
                      child: const Text('再次確認，送出預約'),
                    ),
                  ]),
            ),
          ],
          if (outcome != null) ...[
            const SizedBox(height: AppSpacing.regular),
            Semantics(
              key: const ValueKey('publishing-outcome'),
              liveRegion: true,
              child: AppStatusBadge(
                label: outcome!,
                tone: outcome == '已預約成功'
                    ? AppStatusTone.success
                    : AppStatusTone.danger,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _formatGameMetadata(MaterialLocalizations localizations, Game game,
    {bool includeDate = true}) {
  final localStart = game.startAt.toLocal();
  final date = localizations.formatFullDate(localStart);
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(localStart),
  );
  final details = <String>[includeDate ? '$date $time' : time];
  if (game.location != null && game.location!.isNotEmpty) {
    details.add(game.location!);
  }
  if (game.durationMinutes != null) {
    details.add('${game.durationMinutes} 分鐘');
  }
  return details.join('・');
}

String _formatGameDateTime(BuildContext context, Game game) {
  final localizations = MaterialLocalizations.of(context);
  final start = game.startAt.toLocal();
  return '${localizations.formatShortMonthDay(start)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(start))}';
}

class AccountDataStatusPage extends StatefulWidget {
  const AccountDataStatusPage({
    super.key,
    required this.person,
    required this.lastSyncedAt,
    this.provenance,
    this.identityLink,
    this.platform,
  });

  final Person person;
  final DateTime lastSyncedAt;
  final PrincipalProvenance? provenance;
  final IdentityLinkController? identityLink;
  final String? platform;

  @override
  State<AccountDataStatusPage> createState() => _AccountDataStatusPageState();
}

class _AccountDataStatusPageState extends State<AccountDataStatusPage> {
  @override
  void initState() {
    super.initState();
    widget.identityLink?.loadLinkedMethods();
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final localLastSyncedAt = widget.lastSyncedAt.toLocal();
    final source = switch (widget.provenance) {
      PrincipalProvenance.freshServer => '資料已是最新',
      PrincipalProvenance.offlineCache => '目前離線，顯示上次的資料',
      null => '資料可能不是最新',
    };
    final description = switch (widget.provenance) {
      PrincipalProvenance.freshServer => '這是從伺服器取得的最新資料。',
      PrincipalProvenance.offlineCache => '目前離線，顯示的是上次存在這台裝置的內容，只能查看。',
      null => '暫時無法確認資料是否為最新，只能查看。',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('帳號與資料狀態')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const AppPageTitle(title: '帳號與資料狀態', subtitle: '查看目前帳號、使用身分與資料同步情況。'),
          const SizedBox(height: 16),
          AppSurfaceCard(
              child: ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: const Text('使用身分'),
            subtitle: Text(DebugPrincipalProjection.localizedRole(
                widget.person.accessLevel)),
          )),
          Semantics(
            key: const ValueKey('account-display-name'),
            label: '目前帳號：${widget.person.displayName}',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_outline),
              title: Text(widget.person.displayName),
              subtitle: const Text('目前顯示的帳號'),
            ),
          ),
          const Divider(),
          Semantics(
            key: const ValueKey('account-last-sync'),
            label:
                '最後同步：${localizations.formatFullDate(localLastSyncedAt)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(localLastSyncedAt))}',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_outlined),
              title: const Text('最後同步'),
              subtitle: Text(
                '${localizations.formatFullDate(localLastSyncedAt)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(localLastSyncedAt))}',
              ),
            ),
          ),
          const Divider(),
          Semantics(
            key: const ValueKey('account-data-provenance'),
            label: '$source $description',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                widget.provenance == PrincipalProvenance.freshServer
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off,
              ),
              title: Text(switch (widget.provenance) {
                PrincipalProvenance.freshServer => '已同步的帳號資料',
                PrincipalProvenance.offlineCache => '正在查看離線資料',
                null => '資料來源待確認',
              }),
              subtitle: Text(switch (widget.provenance) {
                PrincipalProvenance.freshServer => '資料已從伺服器取得，可依最後同步時間確認新舊。',
                PrincipalProvenance.offlineCache =>
                  '顯示上次儲存在這台裝置的內容，僅供查看；連線後請重新整理。',
                null => '目前無法確認資料是否為最新，請連線後重新整理。',
              }),
            ),
          ),
          if (widget.identityLink != null && widget.platform != null) ...[
            const Divider(),
            IdentityLinkPanel(
              controller: widget.identityLink!,
              platform: widget.platform!,
            ),
          ],
        ],
      ),
    );
  }
}

class DebugPrincipalProjection extends StatelessWidget {
  const DebugPrincipalProjection({
    super.key,
    required this.person,
    required this.provenance,
  });

  final Person person;
  final PrincipalProvenance? provenance;

  static bool shouldRender({
    required bool debugBuild,
    required bool diagnosticEnabled,
  }) =>
      debugBuild && diagnosticEnabled;

  static String localizedRole(AccessLevel accessLevel) => switch (accessLevel) {
        AccessLevel.basic => '一般使用者',
        AccessLevel.officer => '幹部',
        AccessLevel.admin => '系統管理者',
      };

  static (String, String) localizedProvenance(
    PrincipalProvenance? provenance,
  ) =>
      switch (provenance) {
        PrincipalProvenance.freshServer => ('fresh_server', '伺服器最新驗證'),
        PrincipalProvenance.offlineCache => ('offline_cache', '離線快取，非權威'),
        null => ('unknown', '來源未確認，非權威'),
      };

  @override
  Widget build(BuildContext context) {
    final role = localizedRole(person.accessLevel);
    final reportRead = person.canReadAttendanceReport ? '啟用' : '停用';
    final (provenanceToken, provenanceLabel) = localizedProvenance(provenance);
    return Semantics(
      key: const ValueKey('debug-principal-projection'),
      label:
          '偵錯權限投影：$role；報表讀取：$reportRead；來源：$provenanceToken（$provenanceLabel）',
      child: ListTile(
        leading: const Icon(Icons.bug_report_outlined),
        title: Text(role),
        subtitle: Text(
          '報表讀取：$reportRead；來源：$provenanceToken（$provenanceLabel）',
        ),
      ),
    );
  }
}

enum DetailViewState {
  loading,
  ready,
  mutating,
  error,
  mutationError,
  uncertain,
  contractError,
  sessionExpired,
}

class DebugCacheSessionProjection extends StatelessWidget {
  const DebugCacheSessionProjection({
    super.key,
    required this.aggregate,
    this.diagnosticEnabled = true,
  });

  final CacheSessionAggregate aggregate;
  final bool diagnosticEnabled;

  static bool shouldRender({
    required bool debugBuild,
    required bool diagnosticEnabled,
  }) =>
      debugBuild && diagnosticEnabled;

  static String _presence(bool present) => present ? 'present' : 'absent';

  @override
  Widget build(BuildContext context) {
    if (!shouldRender(
      debugBuild: kDebugMode,
      diagnosticEnabled: diagnosticEnabled,
    )) {
      return const SizedBox.shrink();
    }
    return Semantics(
      key: const ValueKey('debug-cache-session-projection'),
      label: '偵錯本機狀態：session ${_presence(aggregate.sessionPresent)}；'
          'basic_cache ${_presence(aggregate.basicCachePresent)}；'
          'officer_report_cache '
          '${_presence(aggregate.officerReportCachePresent)}；'
          'pending_attendance_intent '
          '${_presence(aggregate.pendingAttendanceIntentPresent)}',
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          'session ${_presence(aggregate.sessionPresent)}；'
          'basic_cache ${_presence(aggregate.basicCachePresent)}；'
          'officer_report_cache '
          '${_presence(aggregate.officerReportCachePresent)}；'
          'pending_attendance_intent '
          '${_presence(aggregate.pendingAttendanceIntentPresent)}',
        ),
      ),
    );
  }
}

class DebugCacheSessionComposition extends StatelessWidget {
  const DebugCacheSessionComposition({
    super.key,
    required this.aggregate,
    required this.child,
    this.diagnosticEnabled = true,
  });

  final CacheSessionAggregate? aggregate;
  final Widget child;
  final bool diagnosticEnabled;

  static bool shouldRender({
    required bool debugBuild,
    required bool diagnosticEnabled,
    required bool aggregatePresent,
  }) =>
      debugBuild && diagnosticEnabled && aggregatePresent;

  @override
  Widget build(BuildContext context) {
    final showDiagnostic = shouldRender(
      debugBuild: kDebugMode,
      diagnosticEnabled: diagnosticEnabled,
      aggregatePresent: aggregate != null,
    );
    if (!showDiagnostic) return child;
    return Column(
      children: [
        DebugCacheSessionProjection(aggregate: aggregate!),
        Expanded(child: child),
      ],
    );
  }
}

enum AuthoritativeOwnReplySource { freshServerGet, mutationReadback }

enum CanonicalOwnReplyObservation {
  none('none'),
  undecided('undecided'),
  attending('attending'),
  notAttending('not_attending'),
  arrivingLate('arriving_late'),
  leavingEarly('leaving_early');

  const CanonicalOwnReplyObservation(this.token);

  final String token;

  static CanonicalOwnReplyObservation fromReply(
    AttendanceReply? reply,
  ) =>
      switch (reply) {
        null => CanonicalOwnReplyObservation.none,
        AttendanceReply.undecided => CanonicalOwnReplyObservation.undecided,
        AttendanceReply.attending => CanonicalOwnReplyObservation.attending,
        AttendanceReply.notAttending =>
          CanonicalOwnReplyObservation.notAttending,
        AttendanceReply.arrivingLate =>
          CanonicalOwnReplyObservation.arrivingLate,
        AttendanceReply.leavingEarly =>
          CanonicalOwnReplyObservation.leavingEarly,
      };
}

/// Navy officer panel on a game: lineup shortcuts and section jumps.
class _GameOfficerPanel extends StatelessWidget {
  const _GameOfficerPanel({
    required this.game,
    required this.tools,
    this.onShowReplies,
    this.onShowTracking,
  });

  final Game game;
  final GameOfficerTools tools;
  final VoidCallback? onShowReplies;
  final VoidCallback? onShowTracking;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final lineupStyle = FilledButton.styleFrom(
      backgroundColor: Colors.white.withValues(alpha: .12),
      foregroundColor: Colors.white,
      minimumSize: const Size.fromHeight(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    Widget jump(Key key, IconData icon, String label, VoidCallback onTap) =>
        Expanded(
          child: InkWell(
            key: key,
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Semantics(
              button: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child:
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 18, color: appBrandGold),
                  const SizedBox(width: 6),
                  Text(label,
                      style: textTheme.labelLarge?.copyWith(
                          color: Colors.white, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 2),
                  Icon(Icons.south, size: 14, color: tokens.heroMuted),
                ]),
              ),
            ),
          ),
        );
    return Container(
      key: const ValueKey('game-officer-panel'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: tokens.hero,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.shield_outlined, size: 16, color: appBrandGold),
          const SizedBox(width: 6),
          Text('幹部工具',
              style: textTheme.labelMedium
                  ?.copyWith(color: appBrandGold, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text('試排草稿不會送出',
              style: textTheme.labelSmall?.copyWith(color: tokens.heroMuted)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: FilledButton.icon(
            key: const ValueKey('game-officer-coarse'),
            style: lineupStyle,
            onPressed: () => tools.openLineup(game, LineupPlanningMode.coarse),
            icon: const Icon(Icons.groups_outlined),
            label: const Text('粗排'),
          )),
          const SizedBox(width: 8),
          Expanded(
              child: FilledButton.icon(
            key: const ValueKey('game-officer-fine'),
            style: lineupStyle,
            onPressed: () => tools.openLineup(game, LineupPlanningMode.fine),
            icon: const Icon(Icons.sports_baseball_outlined),
            label: const Text('細排'),
          )),
        ]),
        if (onShowReplies != null || onShowTracking != null) ...[
          const SizedBox(height: 6),
          Row(children: [
            if (onShowReplies case final onTap?)
              jump(const ValueKey('game-officer-jump-replies'),
                  Icons.how_to_reg_outlined, '已回覆', onTap),
            if (onShowTracking case final onTap?)
              jump(const ValueKey('game-officer-jump-tracking'),
                  Icons.person_search_outlined, '待追蹤', onTap),
          ]),
        ],
      ]),
    );
  }
}

/// Home card that takes officers to the attendance reports tab.
/// Two officer shortcuts side by side, in the report entry's style.
class _OfficerNotificationEntries extends StatelessWidget {
  const _OfficerNotificationEntries({
    required this.onPublish,
    required this.onPushPermissions,
  });

  final VoidCallback onPublish;
  final VoidCallback onPushPermissions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Padding(
      padding: const EdgeInsets.only(
          top: AppSpacing.generous, bottom: AppSpacing.compact),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: _tile(
              context,
              key: const ValueKey('notification-publishing-entry'),
              icon: Icons.campaign_outlined,
              iconColor: appBrandGold,
              iconBackground: appBrandNavy,
              title: '預約通知',
              subtitle: '寄給個人、某場或全隊',
              onTap: onPublish,
            ),
          ),
          const SizedBox(width: AppSpacing.compact),
          Expanded(
            child: _tile(
              context,
              key: const ValueKey('push-permission-overview-entry'),
              icon: Icons.notifications_off_outlined,
              iconColor: tokens.danger,
              iconBackground: tokens.dangerSoft,
              title: '通知開啟狀況',
              subtitle: '誰還收不到推播',
              onTap: onPushPermissions,
            ),
          ),
        ]),
      ),
    );
  }

  Widget _tile(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required Color iconColor,
    required Color iconBackground,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      key: key,
      button: true,
      label: '$title，$subtitle',
      excludeSemantics: true,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: iconBackground,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: iconColor),
                ),
                const Spacer(),
                Icon(Icons.chevron_right, color: tokens.muted),
              ]),
              const SizedBox(height: 12),
              Text(title,
                  style: textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: textTheme.bodySmall?.copyWith(color: tokens.muted)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _OfficerReportEntry extends StatelessWidget {
  const _OfficerReportEntry({
    super.key,
    required this.gameCount,
    required this.onTap,
  });

  final int gameCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: '幹部隊務，出席報表與守位試排，$gameCount 場賽事',
      excludeSemantics: true,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: appBrandNavy,
                  borderRadius: BorderRadius.circular(12),
                ),
                child:
                    const Icon(Icons.assessment_outlined, color: appBrandGold),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('幹部隊務',
                        style: textTheme.labelSmall?.copyWith(
                            color: tokens.muted, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('出席報表與守位試排',
                        style: textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('看各場回覆、追蹤未回覆、排先發',
                        style:
                            textTheme.bodySmall?.copyWith(color: tokens.muted)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Text('$gameCount',
                    style: appNumericStyle(
                        size: 26,
                        color: Theme.of(context).colorScheme.primary)),
                Text('場',
                    style: textTheme.labelSmall?.copyWith(color: tokens.muted)),
              ]),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, color: tokens.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

class GameDetailPage extends StatefulWidget {
  const GameDetailPage({
    super.key,
    required this.api,
    required this.gameId,
    this.diagnosticEnabled = false,
    this.onOpenReport,
  });
  final BasicApi api;
  final String gameId;
  final GameOfficerTools? onOpenReport;
  final bool diagnosticEnabled;
  @override
  State<GameDetailPage> createState() => _GameDetailPageState();
}

class CachedGameDetailPage extends StatelessWidget {
  const CachedGameDetailPage(
      {super.key, required this.game, this.onOpenReport});

  final Game game;
  final GameOfficerTools? onOpenReport;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('賽事')),
        body: ListView(
          padding: const EdgeInsets.all(AppSpacing.regular),
          children: [
            const AppStatusPanel(
              icon: Icons.cloud_off,
              title: '目前離線',
              message: '目前離線，顯示上次的賽事。',
            ),
            const SizedBox(height: AppSpacing.regular),
            AppSurfaceCard(
              padding: const EdgeInsets.all(AppSpacing.regular),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${game.homeTeam ?? '主隊'} vs ${game.awayTeam ?? '客隊'}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppSpacing.compact),
                  Text(
                    _formatGameMetadata(
                        MaterialLocalizations.of(context), game),
                    key: const ValueKey('cached-game-detail-metadata'),
                  ),
                  if (onOpenReport case final tools?) ...[
                    const SizedBox(height: AppSpacing.regular),
                    _GameOfficerPanel(game: game, tools: tools),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}

class _GameDetailPageState extends State<GameDetailPage> {
  final _scroll = ScrollController();
  final _repliesKey = GlobalKey();
  final _trackingKey = GlobalKey();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _goToSection(GlobalKey key) async {
    if (!_scroll.hasClients) return;
    if (key.currentContext case final target? when target.mounted) {
      await Scrollable.ensureVisible(target,
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  DetailViewState state = DetailViewState.loading;
  Game? game;
  AttendanceSnapshot? attendance;
  AttendanceReply? selected;
  AttendanceReply? authoritativeOwnReply;
  AuthoritativeOwnReplySource? authoritativeOwnReplySource;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final loadedGame = await widget.api.game(widget.gameId);
      final loadedAttendance = await widget.api.attendance(widget.gameId);
      if (!mounted) return;
      setState(() {
        game = loadedGame;
        attendance = loadedAttendance;
        selected = loadedAttendance.ownReply;
        authoritativeOwnReply = loadedAttendance.ownReply;
        authoritativeOwnReplySource =
            AuthoritativeOwnReplySource.freshServerGet;
        state = DetailViewState.ready;
      });
    } on Object catch (error) {
      _fail(error);
    }
  }

  Future<void> _confirmReply(AttendanceReply reply) async {
    final currentGame = game;
    if (state != DetailViewState.ready && state != DetailViewState.uncertain) {
      return;
    }
    if (state == DetailViewState.uncertain && selected != reply) return;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('game-reply-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text('確認出席回覆',
                    style: Theme.of(sheetContext).textTheme.titleLarge),
              ),
              const SizedBox(height: 14),
              if (currentGame != null) ...[
                _GameReplyHeading(game: currentGame),
                const SizedBox(height: 14),
              ],
              Text('這次選擇：${_replyLabel(reply)}',
                  style: Theme.of(sheetContext).textTheme.titleMedium),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(52)),
                        child: const Text('取消')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, true),
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52)),
                        child: const Text('確認回覆')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    await _submit(reply);
  }

  Future<void> _submit(AttendanceReply reply) async {
    if (state == DetailViewState.mutating) return;
    setState(() {
      selected = reply;
      state = DetailViewState.mutating;
    });
    try {
      await widget.api.reply(widget.gameId, reply, online: true);
      final loaded = await widget.api.attendance(widget.gameId);
      if (!mounted) return;
      setState(() {
        attendance = loaded;
        selected = loaded.ownReply;
        authoritativeOwnReply = loaded.ownReply;
        authoritativeOwnReplySource =
            AuthoritativeOwnReplySource.mutationReadback;
        state = DetailViewState.ready;
      });
    } on MutationPendingException catch (error) {
      if (!mounted) return;
      setState(() {
        selected = error.reply;
        authoritativeOwnReply = null;
        authoritativeOwnReplySource = null;
        state = DetailViewState.uncertain;
      });
    } on MutationUncertainException {
      if (mounted) {
        setState(() {
          authoritativeOwnReply = null;
          authoritativeOwnReplySource = null;
          state = DetailViewState.uncertain;
        });
      }
    } on Object catch (error) {
      _fail(error, mutation: true);
    }
  }

  void _fail(Object error, {bool mutation = false}) {
    if (!mounted) return;
    setState(() {
      authoritativeOwnReply = null;
      authoritativeOwnReplySource = null;
      state = error is SessionExpiredException ||
              error is ApiError &&
                  (error.code == ApiErrorCode.sessionExpired ||
                      error.code == ApiErrorCode.unauthenticated)
          ? DetailViewState.sessionExpired
          : error is ContractException
              ? DetailViewState.contractError
              : mutation
                  ? DetailViewState.mutationError
                  : DetailViewState.error;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('賽事與出席')),
        body: switch (state) {
          DetailViewState.loading => const Center(
              child: SizedBox(
                width: 320,
                child: AppStatusPanel(
                  icon: Icons.sports_basketball_outlined,
                  title: '正在載入賽事與出席',
                  loading: true,
                ),
              ),
            ),
          DetailViewState.error => const AuthStatePanel(
              state: AuthViewState.recoverableError,
            ),
          DetailViewState.mutationError => Semantics(
              key: const ValueKey('mutation-error'),
              label: '出席回覆失敗，未變更目前結果',
              liveRegion: true,
              child: const Center(
                child: SizedBox(
                  width: 320,
                  child: AppStatusPanel(
                    icon: Icons.error_outline,
                    title: '出席回覆失敗',
                    message: '請確認狀態後重試。',
                    liveRegion: true,
                  ),
                ),
              ),
            ),
          DetailViewState.contractError => const AuthStatePanel(
              state: AuthViewState.contractError,
            ),
          DetailViewState.sessionExpired => const AuthStatePanel(
              state: AuthViewState.sessionExpired,
            ),
          _ => _content(),
        },
      );

  Widget _content() {
    final localizations = MaterialLocalizations.of(context);
    final ready = state == DetailViewState.ready;
    final statusLabel = switch (state) {
      DetailViewState.uncertain => '回覆結果待確認',
      DetailViewState.mutating => '正在更新回覆',
      _ => _replyLabel(authoritativeOwnReply),
    };
    final statusTone = !ready
        ? AppStatusTone.warning
        : switch (authoritativeOwnReply) {
            AttendanceReply.attending => AppStatusTone.success,
            AttendanceReply.notAttending => AppStatusTone.danger,
            null => AppStatusTone.neutral,
            _ => AppStatusTone.warning,
          };
    final observation = DebugAuthoritativeOwnReplyProjection.canonicalReply(
      reply: authoritativeOwnReply,
      detailReady: ready,
      freshServerGet: authoritativeOwnReplySource ==
          AuthoritativeOwnReplySource.freshServerGet,
      mutationReadback: authoritativeOwnReplySource ==
          AuthoritativeOwnReplySource.mutationReadback,
    );
    final tools = widget.onOpenReport;
    final tokens = context.appTokens;
    final start = game!.startAt.toLocal();
    final matchup = '${game!.homeTeam ?? '主隊'} vs ${game!.awayTeam ?? '客隊'}';
    final heroMeta = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(color: tokens.heroMuted);
    final showDebug = observation != null &&
        DebugAuthoritativeOwnReplyProjection.shouldRender(
          debugBuild: kDebugMode,
          diagnosticEnabled: widget.diagnosticEnabled,
        );
    // Built eagerly (not a lazy ListView) so the 已回覆／待追蹤 shortcuts can
    // scroll straight to sections that already exist and have their size.
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.all(AppSpacing.regular),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Material(
          key: const ValueKey('game-detail-header'),
          color: tokens.hero,
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${start.month}/${start.day} ${_weekdayLabel(start)}',
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(color: tokens.heroMuted)),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                        localizations.formatTimeOfDay(
                            TimeOfDay.fromDateTime(start),
                            alwaysUse24HourFormat: true),
                        style: appNumericStyle(size: 52, color: Colors.white)),
                    if (game!.durationMinutes != null) ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text('${game!.durationMinutes} 分鐘',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: heroMeta),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Semantics(
                  header: true,
                  child: Text(matchup,
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(color: Colors.white)),
                ),
                const SizedBox(height: 10),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.calendar_today_outlined,
                      size: 16, color: tokens.heroMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${localizations.formatFullDate(start)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(start))}',
                      key: const ValueKey('game-detail-metadata'),
                      style: heroMeta,
                    ),
                  ),
                ]),
                if (game!.location != null && game!.location!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.place_outlined,
                        size: 16, color: tokens.heroMuted),
                    const SizedBox(width: 8),
                    Expanded(child: Text(game!.location!, style: heroMeta)),
                  ]),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.compact),
        AppSurfaceCard(
          padding: const EdgeInsets.all(AppSpacing.regular),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text('我的回覆',
                          style: Theme.of(context).textTheme.titleMedium),
                    ),
                  ),
                  AppStatusBadge(
                    key: const ValueKey('game-own-reply-status'),
                    label: statusLabel,
                    tone: statusTone,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.compact),
              if (state == DetailViewState.uncertain) ...[
                Semantics(
                  key: const ValueKey('mutation-uncertain'),
                  label: '還不確定有沒有送出，請稍後用同樣的選項再試一次',
                  liveRegion: true,
                  child: const AppNoticePanel(
                    title: '回覆結果待確認',
                    message: '上次的回覆可能已經送出，請稍後用同樣的選項再試一次。',
                  ),
                ),
                const SizedBox(height: AppSpacing.compact),
              ] else if (state == DetailViewState.mutating) ...[
                Text('送出中',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: tokens.muted)),
                const SizedBox(height: AppSpacing.compact),
              ],
              _attendanceReplyOptions(
                keyPrefix: 'reply',
                selected: selected,
                isEnabled: (reply) =>
                    state != DetailViewState.mutating &&
                    (state != DetailViewState.uncertain || selected == reply),
                onReply: _confirmReply,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.compact),
        if (tools != null) ...[
          _GameOfficerPanel(
            game: game!,
            tools: tools,
            onShowReplies: () => _goToSection(_repliesKey),
            onShowTracking: () => _goToSection(_trackingKey),
          ),
          const SizedBox(height: AppSpacing.compact),
        ],
        AppSurfaceCard(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.compact, vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GameDayTools(
                  id: game!.id,
                  title: matchup,
                  start: game!.startAt,
                  end: game!.durationMinutes == null
                      ? null
                      : game!.startAt
                          .add(Duration(minutes: game!.durationMinutes!)),
                  location: game!.location),
              if (showDebug)
                DebugAuthoritativeOwnReplyProjection(
                  observation: observation.$1,
                  source: observation.$2,
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.compact),
        AttendanceRepliesCard(
          key: _repliesKey,
          people: [
            for (final person in attendance!.replied)
              (
                id: person.personId,
                name: person.displayName,
                reply: person.reply,
                onTap: null,
              ),
          ],
        ),
        if (tools != null) ...[
          const SizedBox(height: AppSpacing.compact),
          GameAttendanceTracking(
            key: _trackingKey,
            api: widget.api,
            game: game!,
            person: tools.person,
            cache: tools.cache,
            reply: authoritativeOwnReply,
          ),
        ],
      ]),
    );
  }
}

class DebugAuthoritativeOwnReplyProjection extends StatelessWidget {
  const DebugAuthoritativeOwnReplyProjection({
    super.key,
    required this.observation,
    required this.source,
  });

  final CanonicalOwnReplyObservation observation;
  final AuthoritativeOwnReplySource source;

  static bool shouldRender({
    required bool debugBuild,
    required bool diagnosticEnabled,
  }) =>
      debugBuild && diagnosticEnabled;

  static (CanonicalOwnReplyObservation, AuthoritativeOwnReplySource)?
      canonicalReply({
    required AttendanceReply? reply,
    required bool detailReady,
    required bool freshServerGet,
    required bool mutationReadback,
  }) {
    if (!detailReady) return null;
    final sources = <AuthoritativeOwnReplySource>[
      if (freshServerGet) AuthoritativeOwnReplySource.freshServerGet,
      if (mutationReadback) AuthoritativeOwnReplySource.mutationReadback,
    ];
    return sources.length == 1
        ? (CanonicalOwnReplyObservation.fromReply(reply), sources.single)
        : null;
  }

  String get _sourceToken => switch (source) {
        AuthoritativeOwnReplySource.freshServerGet => 'fresh_server_get',
        AuthoritativeOwnReplySource.mutationReadback => 'mutation_readback',
      };

  @override
  Widget build(BuildContext context) => Semantics(
        key: const ValueKey('debug-authoritative-own-reply-projection'),
        label: '偵錯權威出席回覆：${observation.token}；來源：$_sourceToken',
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text('${observation.token}；$_sourceToken'),
        ),
      );
}

Widget _attendanceReplyOptions({
  required String keyPrefix,
  bool dialog = false,
  bool onHero = false,
  required AttendanceReply? selected,
  required ValueChanged<AttendanceReply> onReply,
  bool Function(AttendanceReply)? isEnabled,
}) =>
    Builder(builder: (context) {
      final tokens = context.appTokens;
      final scheme = Theme.of(context).colorScheme;
      final idleText = onHero ? Colors.white : tokens.text;
      // The selected option stays in the card's own colour family: light on
      // the navy card and in dark mode, dark navy on light surfaces.
      final selectedFill = onHero ? Colors.white : scheme.primary;
      final selectedText = onHero ? appBrandNavy : scheme.onPrimary;
      Widget row(List<AttendanceReply> replies, {required bool primary}) => Row(
            children: [
              for (final (index, reply) in replies.indexed) ...[
                if (index > 0) const SizedBox(width: 6),
                Expanded(
                  child: ChoiceChip(
                    key: ValueKey('$keyPrefix-${reply.wire}'),
                    label: SizedBox(
                      width: double.infinity,
                      child:
                          Text(_replyLabel(reply), textAlign: TextAlign.center),
                    ),
                    labelStyle: TextStyle(
                      fontSize: primary ? (dialog ? 18 : 17) : 14,
                      fontWeight: primary ? FontWeight.w700 : FontWeight.w600,
                      color: selected == reply ? selectedText : idleText,
                    ),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                    padding: EdgeInsets.symmetric(vertical: primary ? 11 : 7),
                    showCheckmark: false,
                    color: WidgetStateProperty.resolveWith((states) =>
                        states.contains(WidgetState.selected)
                            ? selectedFill
                            : states.contains(WidgetState.disabled)
                                ? (onHero
                                    ? Color.alphaBlend(
                                        Colors.white.withValues(alpha: 0.03),
                                        tokens.hero)
                                    : tokens.canvas)
                                : (onHero
                                    ? Color.alphaBlend(
                                        Colors.white.withValues(alpha: 0.08),
                                        tokens.hero)
                                    : tokens.surface)),
                    side: BorderSide(
                      color: selected == reply
                          ? selectedFill
                          : onHero
                              ? tokens.heroBorder
                              : tokens.border,
                    ),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(primary ? 14 : 12)),
                    selected: selected == reply,
                    onSelected: isEnabled?.call(reply) == false
                        ? null
                        : (_) => onReply(reply),
                  ),
                ),
              ],
            ],
          );

      return Column(children: [
        row(const [AttendanceReply.attending, AttendanceReply.notAttending],
            primary: true),
        const SizedBox(height: 6),
        row(const [
          AttendanceReply.arrivingLate,
          AttendanceReply.leavingEarly,
          AttendanceReply.undecided,
        ], primary: false),
      ]);
    });

String _replyLabel(AttendanceReply? reply) {
  final label = switch (reply) {
    AttendanceReply.attending => '能到',
    AttendanceReply.notAttending => '不到',
    AttendanceReply.arrivingLate => '晚到',
    AttendanceReply.leavingEarly => '早走',
    AttendanceReply.undecided => '未定',
    null => '尚未回覆',
  };
  return '$label${attendanceReplyEmoji(reply)}';
}

class _AccountProfileHeader extends StatelessWidget {
  const _AccountProfileHeader({
    required this.person,
    required this.lastSyncedAt,
    required this.online,
  });

  final Person person;
  final DateTime lastSyncedAt;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final synced = lastSyncedAt.toLocal();
    final name = person.displayName.trim();
    final initial = name.isEmpty ? '?' : name.characters.first;
    final syncLabel = '${synced.month}/${synced.day} '
        '${synced.hour.toString().padLeft(2, '0')}:'
        '${synced.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.regular),
      child: Material(
        key: const ValueKey('account-profile-header'),
        color: tokens.hero,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: appBrandGold,
                  shape: BoxShape.circle,
                ),
                child: ExcludeSemantics(
                  child: Text(initial,
                      style: textTheme.titleLarge?.copyWith(
                          color: appBrandNavy, fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleLarge
                            ?.copyWith(color: Colors.white)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            border: Border.all(color: tokens.heroBorder),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                              DebugPrincipalProjection.localizedRole(
                                  person.accessLevel),
                              style: textTheme.labelMedium
                                  ?.copyWith(color: Colors.white)),
                        ),
                        Text(online ? '$syncLabel 同步' : '離線・$syncLabel 的資料',
                            style: textTheme.labelMedium
                                ?.copyWith(color: tokens.heroMuted)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountMenuGroup extends StatelessWidget {
  const _AccountMenuGroup({this.label, required this.children});

  final String? label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.regular),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (label != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(label!,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: tokens.muted)),
            ),
          Material(
            color: tokens.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: tokens.border),
            ),
            child: Column(
              children: [
                for (var index = 0; index < children.length; index++) ...[
                  if (index > 0)
                    Divider(height: 1, indent: 68, color: tokens.border),
                  children[index],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountMenuTile extends StatelessWidget {
  const _AccountMenuTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final foreground = danger ? tokens.danger : tokens.text;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: danger ? tokens.dangerSoft : tokens.canvas,
          borderRadius: BorderRadius.circular(12),
        ),
        child:
            Icon(icon, size: 21, color: danger ? tokens.danger : tokens.hero),
      ),
      title: Text(title,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(color: foreground, fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: tokens.muted)),
      trailing: danger ? null : Icon(Icons.chevron_right, color: tokens.muted),
      onTap: onTap,
    );
  }
}
