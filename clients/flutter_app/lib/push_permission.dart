import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'integration.dart';

/// What the operating system currently allows for this installation.
enum PushPermissionStatus { granted, denied, notDetermined, unsupported }

extension PushPermissionStatusWire on PushPermissionStatus {
  String get wire => switch (this) {
        PushPermissionStatus.granted => 'granted',
        PushPermissionStatus.denied => 'denied',
        PushPermissionStatus.notDetermined => 'not_determined',
        PushPermissionStatus.unsupported => 'unsupported',
      };

  /// The person can still turn notifications on from the app or settings.
  bool get needsAttention =>
      this == PushPermissionStatus.denied ||
      this == PushPermissionStatus.notDetermined;
}

/// Reads permission without prompting and without starting Firebase, so
/// changes made in the system Settings app are seen on the next resume.
abstract interface class PushPermissionProbe {
  /// Null when the platform could not answer.
  Future<PushPermissionStatus?> status();

  Future<void> openSystemSettings();
}

/// iOS bridge in `AppDelegate.swift` (UNUserNotificationCenter).
class MethodChannelPushPermissionProbe implements PushPermissionProbe {
  const MethodChannelPushPermissionProbe();

  static const channel =
      MethodChannel('tw.org.ntubtob.portal/notification-permission');

  @override
  Future<PushPermissionStatus?> status() async {
    try {
      return switch (await channel.invokeMethod<String>('status')) {
        'granted' => PushPermissionStatus.granted,
        'denied' => PushPermissionStatus.denied,
        'not_determined' => PushPermissionStatus.notDetermined,
        _ => null,
      };
    } on Object {
      return null;
    }
  }

  @override
  Future<void> openSystemSettings() async {
    try {
      await channel.invokeMethod<void>('openSettings');
    } on Object {
      // Nothing to show; the banner stays until permission changes.
    }
  }
}

/// Tells the backend this installation's permission so officers can follow
/// up.  Sent on every sign-in and resume: the latest report marks the phone
/// in use.  Best effort: failures (including a 0014 backend's 503) are
/// dropped and the next resume reports again.
class PushPermissionReporter {
  PushPermissionReporter({required this.platform});

  final String platform;

  Future<void> report(
    SessionController session,
    PushPermissionStatus status,
  ) async {
    try {
      await session.authorized(
        'PUT',
        '/devices/current/push-permission',
        body: {
          'installation_id': session.installationId,
          'platform': platform,
          'status': status.wire,
        },
      );
    } on Object {
      // Never surface transport details; this is advisory data.
    }
  }
}

/// One player's permission on their most recently active phone.
enum PushReachability {
  denied,
  notDetermined,
  unreported,
  unsupported,
  granted
}

class PushPermissionPlayer {
  const PushPermissionPlayer({
    required this.personId,
    required this.displayName,
    required this.status,
    this.lastReportedAt,
  });

  final String personId;
  final String displayName;
  final PushReachability status;
  final DateTime? lastReportedAt;
}

class PushPermissionOverview {
  const PushPermissionOverview(this.players,
      {this.appFirstChosen, this.appFirstReachable});

  final List<PushPermissionPlayer> players;

  /// Players who want game invitations in the App first, and how many of
  /// them the App reaches now. Null until the backend records choices.
  final int? appFirstChosen, appFirstReachable;

  int count(PushReachability status) =>
      players.where((player) => player.status == status).length;

  static PushPermissionOverview fromJson(Map<String, dynamic> body) {
    final players = body['players'];
    if (players is! List) {
      throw const ContractException('invalid push permission overview');
    }
    final appFirst = body['app_first'];
    return PushPermissionOverview([
      for (final raw in players)
        if (raw is Map<String, dynamic>)
          PushPermissionPlayer(
            personId: raw['person_id'] as String,
            displayName: raw['display_name'] as String,
            status: switch (raw['status']) {
              'denied' => PushReachability.denied,
              'not_determined' => PushReachability.notDetermined,
              'unreported' => PushReachability.unreported,
              'unsupported' => PushReachability.unsupported,
              'granted' => PushReachability.granted,
              _ => throw const ContractException('invalid push permission'),
            },
            lastReportedAt: raw['last_reported_at'] is String
                ? DateTime.parse(raw['last_reported_at'] as String)
                : null,
          )
        else
          throw const ContractException('invalid push permission player'),
    ],
        appFirstChosen:
            appFirst is Map<String, dynamic> ? appFirst['chosen'] as int : null,
        appFirstReachable: appFirst is Map<String, dynamic>
            ? appFirst['reachable'] as int
            : null);
  }
}

abstract interface class PushPermissionOverviewClient {
  Future<PushPermissionOverview> load();
}

class SessionPushPermissionOverviewClient
    implements PushPermissionOverviewClient {
  const SessionPushPermissionOverviewClient(this.session);

  final SessionController session;

  @override
  Future<PushPermissionOverview> load() async {
    final response =
        await session.authorized('GET', '/officer/push-permissions');
    final body = response.body;
    if (response.status != 200 || body == null) {
      if (body != null) throw ApiError.fromJson(body);
      throw const ContractException('push permission overview missing');
    }
    return PushPermissionOverview.fromJson(body);
  }
}

String _actionLabel(PushPermissionStatus status) =>
    status == PushPermissionStatus.denied ? '到設定開啟' : '開啟通知';

/// Stays at the top of home until notifications are on.  It can be folded
/// to one line, never removed.
class PushPermissionBanner extends StatefulWidget {
  const PushPermissionBanner({
    super.key,
    required this.status,
    required this.onEnable,
  });

  final PushPermissionStatus status;
  final VoidCallback onEnable;

  @override
  State<PushPermissionBanner> createState() => _PushPermissionBannerState();
}

class _PushPermissionBannerState extends State<PushPermissionBanner> {
  bool _folded = false;

  @override
  Widget build(BuildContext context) {
    final denied = widget.status == PushPermissionStatus.denied;
    final action = FilledButton(
      key: const ValueKey('push-permission-enable'),
      style: FilledButton.styleFrom(
        backgroundColor: appBrandGold,
        foregroundColor: appBrandNavy,
        visualDensity: VisualDensity.compact,
      ),
      onPressed: widget.onEnable,
      child: Text(_actionLabel(widget.status)),
    );
    return Semantics(
      key: const ValueKey('push-permission-banner'),
      container: true,
      label: denied ? '通知已關閉' : '還沒開啟通知',
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.regular),
        decoration: BoxDecoration(
          color: appBrandNavy,
          borderRadius: BorderRadius.circular(16),
          border: const Border(top: BorderSide(color: appBrandGold, width: 4)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: _folded
            ? Row(children: [
                const Icon(Icons.notifications_off_outlined,
                    color: appBrandGold),
                const SizedBox(width: AppSpacing.compact),
                const Expanded(
                  child: Text('通知未開啟',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w700)),
                ),
                action,
                IconButton(
                  key: const ValueKey('push-permission-unfold'),
                  tooltip: '展開',
                  color: Colors.white70,
                  icon: const Icon(Icons.expand_more),
                  onPressed: () => setState(() => _folded = false),
                ),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.notifications_active_outlined,
                      color: appBrandGold),
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(
                    child: Text(
                      denied ? '通知已關閉，比賽異動會漏接' : '開啟通知，比賽與集合不漏接',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('push-permission-fold'),
                    tooltip: '收合',
                    color: Colors.white70,
                    icon: const Icon(Icons.expand_less),
                    onPressed: () => setState(() => _folded = true),
                  ),
                ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(32, 4, 8, 12),
                  child: Text(
                    denied
                        ? '請到 iPhone「設定 → 通知」允許本 App。幹部會在出賽前提醒您回覆。'
                        : '賽程異動、幹部提醒與活動邀請會即時推播到這支手機。',
                    style: const TextStyle(color: Colors.white70, height: 1.4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 32),
                  child: action,
                ),
              ]),
      ),
    );
  }
}

/// Asked once per launch while notifications are off; "稍後再說" only
/// dismisses the sheet, the home banner remains.
Future<bool> showPushPermissionPrompt(
  BuildContext context,
  PushPermissionStatus status,
) async {
  final denied = status == PushPermissionStatus.denied;
  final accepted = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
          child: Padding(
        key: const ValueKey('push-permission-prompt'),
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: appBrandNavy,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.notifications_active,
                color: appBrandGold, size: 34),
          ),
          const SizedBox(height: AppSpacing.regular),
          Text(
            denied ? '通知目前是關閉的' : '開啟通知，別錯過下一場',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: AppSpacing.compact),
          for (final (icon, text) in const [
            (Icons.sports_baseball_outlined, '賽程、時間或場地異動'),
            (Icons.how_to_reg_outlined, '幹部提醒您回覆出席'),
            (Icons.celebration_outlined, '新的活動邀請'),
          ])
            ListTile(
              dense: true,
              leading: Icon(icon),
              title: Text(text),
            ),
          if (denied)
            const Padding(
              padding: EdgeInsets.only(bottom: AppSpacing.compact),
              child: Text('點下方按鈕會開啟 iPhone 設定，請在「通知」中允許。'),
            ),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('push-permission-prompt-enable'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(_actionLabel(status)),
            ),
          ),
          TextButton(
            key: const ValueKey('push-permission-prompt-later'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('稍後再說'),
          ),
        ]),
      )),
    ),
  );
  return accepted ?? false;
}

/// Officer follow-up list: who cannot receive pushes, worst first.
class PushPermissionOverviewPage extends StatefulWidget {
  const PushPermissionOverviewPage({super.key, required this.client});

  final PushPermissionOverviewClient client;

  @override
  State<PushPermissionOverviewPage> createState() =>
      _PushPermissionOverviewPageState();
}

class _PushPermissionOverviewPageState
    extends State<PushPermissionOverviewPage> {
  late Future<PushPermissionOverview> _overview = widget.client.load();

  static (String, AppStatusTone, IconData) _describe(PushReachability status) =>
      switch (status) {
        PushReachability.denied => (
            '已關閉',
            AppStatusTone.danger,
            Icons.notifications_off_outlined
          ),
        PushReachability.notDetermined => (
            '還沒決定',
            AppStatusTone.warning,
            Icons.notifications_paused_outlined
          ),
        PushReachability.unreported => (
            '沒有回報',
            AppStatusTone.warning,
            Icons.help_outline
          ),
        PushReachability.unsupported => (
            '裝置不支援推播',
            AppStatusTone.neutral,
            Icons.phone_android_outlined
          ),
        PushReachability.granted => (
            '已開啟',
            AppStatusTone.success,
            Icons.notifications_active_outlined
          ),
      };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('通知開啟狀況')),
        body: FutureBuilder<PushPermissionOverview>(
          future: _overview,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ListView(
                  padding: const EdgeInsets.all(AppSpacing.regular),
                  children: [
                    const AppStatusPanel(
                      key: ValueKey('push-permission-overview-error'),
                      icon: Icons.cloud_off,
                      title: '暫時讀不到',
                      message: '後端還沒準備好或網路中斷，請稍後再試。',
                    ),
                    const SizedBox(height: AppSpacing.compact),
                    FilledButton(
                      key: const ValueKey('push-permission-overview-retry'),
                      onPressed: () => setState(() {
                        _overview = widget.client.load();
                      }),
                      child: const Text('重試'),
                    ),
                  ]);
            }
            final overview = snapshot.data;
            if (overview == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final followUp = overview.players
                .where((player) =>
                    player.status != PushReachability.granted &&
                    player.status != PushReachability.unsupported)
                .length;
            return ListView(
              key: const ValueKey('push-permission-overview'),
              padding: const EdgeInsets.all(AppSpacing.regular),
              children: [
                AppPageTitle(
                  title: followUp == 0 ? '大家都能收到推播' : '$followUp 人收不到推播',
                  subtitle: '依每人最後使用的那支手機；換新手機後以新手機為準。',
                ),
                const SizedBox(height: AppSpacing.regular),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final status in PushReachability.values)
                    AppStatusBadge(
                      label:
                          '${_describe(status).$1} ${overview.count(status)}',
                      tone: _describe(status).$2,
                    ),
                ]),
                if (overview.appFirstChosen case final chosen?) ...[
                  const SizedBox(height: AppSpacing.compact),
                  Text(
                    '比賽邀請以 App 為主：$chosen 人'
                    '（目前收得到推播 ${overview.appFirstReachable ?? 0} 人）',
                    key: const ValueKey('app-first-count'),
                  ),
                ],
                const SizedBox(height: AppSpacing.regular),
                AppSurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Column(children: [
                    for (final player in overview.players)
                      ListTile(
                        key: ValueKey('push-permission-${player.personId}'),
                        leading: Icon(_describe(player.status).$3),
                        title: Text(player.displayName),
                        trailing: AppStatusBadge(
                          label: _describe(player.status).$1,
                          tone: _describe(player.status).$2,
                        ),
                      ),
                    if (overview.players.isEmpty)
                      const ListTile(title: Text('目前沒有在隊球員。')),
                  ]),
                ),
              ],
            );
          },
        ),
      );
}
