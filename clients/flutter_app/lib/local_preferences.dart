import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'anonymous_crash.dart';
import 'integration.dart';
import 'support_app_info.dart';

enum LocalThemePreference { system, light, dark }

extension LocalThemePreferenceMode on LocalThemePreference {
  ThemeMode get themeMode => switch (this) {
        LocalThemePreference.system => ThemeMode.system,
        LocalThemePreference.light => ThemeMode.light,
        LocalThemePreference.dark => ThemeMode.dark,
      };
}

/// These values are installation-only: no Person id is used in their keys.
class LocalPreferences {
  const LocalPreferences(this.store, this.installationId);
  final DurableStore store;
  final String installationId;
  String get _prefix => 'local-preferences:v1:$installationId:';

  Future<LocalThemePreference> theme() async =>
      switch (await store.read('${_prefix}theme')) {
        'light' => LocalThemePreference.light,
        'dark' => LocalThemePreference.dark,
        _ => LocalThemePreference.system,
      };
  Future<void> saveTheme(LocalThemePreference value) =>
      store.write('${_prefix}theme', value.name);
  Future<bool> onboardingComplete() async =>
      await store.read('${_prefix}onboarding') == 'complete';
  Future<void> completeOnboarding() =>
      store.write('${_prefix}onboarding', 'complete');

  /// The one-time "moving over from LINE" tour on this device.
  Future<bool> lineWelcomeSeen() async =>
      await store.read('${_prefix}line_welcome') == 'seen';
  Future<void> markLineWelcomeSeen() =>
      store.write('${_prefix}line_welcome', 'seen');

  /// The deletion request sent from this device, until its result was seen.
  Future<String?> deletionRequestId() =>
      store.read('${_prefix}deletion_request');
  Future<void> saveDeletionRequestId(String id) =>
      store.write('${_prefix}deletion_request', id);
  Future<void> clearDeletionRequestId() =>
      store.delete('${_prefix}deletion_request');
  Future<bool> pushEnabled() async =>
      await store.read('${_prefix}push') == 'enabled';
  Future<void> enablePush() => store.write('${_prefix}push', 'enabled');
}

abstract interface class NotificationPermissionPort {
  Future<bool> requestPermission();
  Future<void> openSystemSettings();
}

/// The app never calls this from boot/build; UI invokes only these explicit
/// user-action methods.  The port keeps platform providers out of tests.
class NotificationPermissionActions {
  const NotificationPermissionActions(this.port);
  final NotificationPermissionPort port;
  Future<bool> requestAfterExplicitTap() => port.requestPermission();
  Future<void> openSettingsAfterExplicitTap() => port.openSystemSettings();
}

class UnsupportedNotificationPermissionPort
    implements NotificationPermissionPort {
  const UnsupportedNotificationPermissionPort();
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<void> openSystemSettings() async {}
}

class LocalPreferencesPage extends StatefulWidget {
  const LocalPreferencesPage(
      {super.key,
      required this.preferences,
      this.crashQueue,
      required this.permissions,
      this.pushAvailable = false,
      required this.onThemeChanged});
  final LocalPreferences preferences;
  final AnonymousCrashQueue? crashQueue;
  final NotificationPermissionActions permissions;
  final bool pushAvailable;
  final ValueChanged<LocalThemePreference> onThemeChanged;
  @override
  State<LocalPreferencesPage> createState() => _LocalPreferencesPageState();
}

class _LocalPreferencesPageState extends State<LocalPreferencesPage> {
  LocalThemePreference _theme = LocalThemePreference.system;
  bool _crashEnabled = false;
  bool _crashPreferenceLoaded = false;
  bool _crashPreferenceBusy = false;
  @override
  void initState() {
    super.initState();
    widget.preferences.theme().then((value) {
      if (mounted) setState(() => _theme = value);
    });
    widget.crashQueue?.enabled().then((value) {
      if (mounted) {
        setState(() {
          _crashEnabled = value;
          _crashPreferenceLoaded = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('App 偏好設定')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const AppPageTitle(
          title: 'App 偏好設定',
          subtitle: '調整只儲存在這台裝置上的顯示與通知選項。',
        ),
        const SizedBox(height: 16),
        const ListTile(title: Text('外觀')),
        ListTile(
          title: const Text('主題'),
          trailing: DropdownButton<LocalThemePreference>(
            key: const ValueKey('theme-preference'),
            value: _theme,
            items: [
              for (final value in LocalThemePreference.values)
                DropdownMenuItem(
                    value: value,
                    child: Text(switch (value) {
                      LocalThemePreference.system => '跟隨系統',
                      LocalThemePreference.light => '淺色',
                      LocalThemePreference.dark => '深色',
                    })),
            ],
            onChanged: (next) async {
              if (next == null) return;
              await widget.preferences.saveTheme(next);
              widget.onThemeChanged(next);
              if (mounted) setState(() => _theme = next);
            },
          ),
        ),
        const Divider(),
        const ListTile(title: Text('通知')),
        widget.pushAvailable
            ? const AppNoticePanel(
                title: '手機推播',
                message: '允許通知權限後，隊務消息也會推播到這支手機；「通知」仍保留完整紀錄。',
              )
            : const AppNoticePanel(
                title: '目前使用 App 內通知',
                message: '目前還沒有手機推播，隊務消息請到「通知」查看。',
              ),
        ListTile(
            title: const Text('要求通知權限'),
            subtitle: const Text('只在您點擊後請求系統權限'),
            key: const ValueKey('request-notification-permission'),
            onTap: () => widget.permissions.requestAfterExplicitTap()),
        ListTile(
            title: const Text('開啟系統設定'),
            subtitle: const Text('若已拒絕，請自行在系統設定變更'),
            key: const ValueKey('open-notification-settings'),
            onTap: () => widget.permissions.openSettingsAfterExplicitTap()),
        if (widget.crashQueue != null) ...[
          const Divider(),
          const ListTile(title: Text('隱私與診斷')),
          SwitchListTile(
            key: const ValueKey('anonymous-crash-reporting-preference'),
            value: _crashEnabled,
            onChanged: !_crashPreferenceLoaded || _crashPreferenceBusy
                ? null
                : _setCrashPreference,
            title: const Text('匿名錯誤診斷'),
            subtitle: const Text(
              '明確同意後，只在此裝置暫存去識別化的錯誤分類；目前不會傳送至外部服務。',
            ),
          ),
        ],
      ]));

  Future<void> _setCrashPreference(bool enabled) async {
    final queue = widget.crashQueue;
    if (queue == null) return;
    if (enabled) {
      final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('啟用匿名錯誤診斷？'),
              content: const Text(
                '只記錄固定錯誤分類、日期、平台類別與不透明指紋；不保存帳號、姓名、權杖、網址、通知內容、錯誤文字或原始堆疊。目前資料只留在此裝置。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('同意啟用'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed || !mounted) return;
    }
    setState(() => _crashPreferenceBusy = true);
    try {
      if (enabled) {
        await queue.optIn();
      } else {
        await queue.optOut();
      }
      if (mounted) setState(() => _crashEnabled = enabled);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('診斷設定未完成，請稍後再試。')),
        );
      }
    } finally {
      if (mounted) setState(() => _crashPreferenceBusy = false);
    }
  }
}

/// One tour page. [image] is an optional asset screenshot shown instead of the
/// icon; [imageLabel] describes it for screen readers.
typedef OnboardingStep = ({
  IconData? icon,
  String title,
  String body,
  String? image,
  String? imageLabel,
});

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.onComplete,
    this.supportAction = const SupportAppInfoAction(),
    this.steps = firstLaunchSteps,
  });
  final Widget supportAction;
  final Future<void> Function() onComplete;

  /// Pages shown in order; the first page shows the team logo when its icon
  /// is null.
  final List<OnboardingStep> steps;

  static const List<OnboardingStep> firstLaunchSteps = [
    (
      icon: null,
      title: '歡迎使用隊務系統',
      body: '用同一個入口掌握賽事、回覆與隊務通知。',
      image: null,
      imageLabel: null,
    ),
    (
      icon: Icons.sports_baseball_outlined,
      title: '賽事與回覆',
      body: '看賽程與活動，一鍵回覆能不能出席。',
      image: null,
      imageLabel: null,
    ),
    (
      icon: Icons.notifications_active_outlined,
      title: '開啟通知，不漏接',
      body: '賽程異動、幹部提醒回覆、活動邀請都會推播到手機。'
          '登入後會詢問一次；之後也能從首頁上方開啟。',
      image: null,
      imageLabel: null,
    ),
    (
      icon: Icons.cloud_off_outlined,
      title: '離線也能看',
      body: '沒有網路時也能看上次的資料，畫面會標示可能不是最新。',
      image: null,
      imageLabel: null,
    ),
  ];
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _controller = PageController();
  int _page = 0;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final last = _page == widget.steps.length - 1;
    return Scaffold(
      backgroundColor: appBrandNavy,
      appBar: AppBar(
        backgroundColor: appBrandNavy,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        actions: [
          widget.supportAction,
          TextButton(
              key: const ValueKey('skip-onboarding'),
              style: TextButton.styleFrom(foregroundColor: tokens.heroMuted),
              onPressed: widget.onComplete,
              child: const Text('跳過'))
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: PageView(
              controller: _controller,
              onPageChanged: (value) => setState(() => _page = value),
              children: [
                for (final page in widget.steps)
                  SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
                    child: Column(children: [
                      const SizedBox(height: 24),
                      if (page.image case final image?)
                        _OnboardingScreenshot(
                            asset: image, label: page.imageLabel ?? page.title)
                      else if (page.icon == null)
                        const AppTeamLogo(size: 176)
                      else
                        Container(
                          width: 132,
                          height: 132,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.06),
                            border: Border.all(color: appBrandGold, width: 2),
                          ),
                          child: Icon(page.icon, size: 60, color: appBrandGold),
                        ),
                      const SizedBox(height: 32),
                      Text(page.title,
                          textAlign: TextAlign.center,
                          style: textTheme.headlineSmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      Text(page.body,
                          textAlign: TextAlign.center,
                          style: textTheme.bodyLarge
                              ?.copyWith(color: tokens.heroMuted, height: 1.5)),
                    ]),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Row(children: [
              for (var index = 0; index < widget.steps.length; index++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.only(right: 6),
                  width: index == _page ? 22 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: index == _page ? appBrandGold : tokens.heroBorder,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              const Spacer(),
              FilledButton.icon(
                key: ValueKey(last ? 'complete-onboarding' : 'next-onboarding'),
                style: FilledButton.styleFrom(
                  backgroundColor: appBrandGold,
                  foregroundColor: appBrandNavy,
                  minimumSize: const Size(132, 48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: last
                    ? widget.onComplete
                    : () => _controller.nextPage(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut),
                iconAlignment: IconAlignment.end,
                icon: Icon(last ? Icons.check : Icons.arrow_forward),
                label: Text(last ? '開始使用' : '下一步',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _OnboardingScreenshot extends StatelessWidget {
  const _OnboardingScreenshot({required this.asset, required this.label});
  final String asset;
  final String label;

  @override
  Widget build(BuildContext context) {
    final height =
        (MediaQuery.sizeOf(context).height * 0.48).clamp(240.0, 440.0);
    return Container(
      constraints: BoxConstraints(maxHeight: height),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: appBrandGold, width: 2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Image.asset(asset, semanticLabel: label, fit: BoxFit.contain),
      ),
    );
  }
}
