import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'account_deletion.dart';
import 'line_welcome.dart';

class AppBuildMetadata {
  const AppBuildMetadata({this.version, this.build});

  final String? version;
  final String? build;

  static const fromEnvironment = AppBuildMetadata(
    version: String.fromEnvironment('APP_VERSION'),
    build: String.fromEnvironment('APP_BUILD'),
  );

  String get versionLabel => _label(version);
  String get buildLabel => _label(build);

  static String _label(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? '未提供' : trimmed;
  }
}

/// Public pages on the Web Portal that the App links out to.
final privacyPolicyUrl = Uri.parse(
    'https://web-portal-556891917512.asia-southeast1.run.app/privacy');
final supportPageUrl = Uri.parse(
    'https://web-portal-556891917512.asia-southeast1.run.app/support');

typedef ExternalLinkOpener = Future<bool> Function(Uri url);

Future<bool> openInBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

class SupportAppInfoAction extends StatelessWidget {
  const SupportAppInfoAction({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '支援與 App 資訊',
        icon: const Icon(Icons.help_outline),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SupportAppInfoPage()),
        ),
      );
}

class SupportAppInfoPage extends StatelessWidget {
  const SupportAppInfoPage({
    super.key,
    this.metadata = AppBuildMetadata.fromEnvironment,
    this.deletionClient,
    this.openLink = openInBrowser,
  });

  final AppBuildMetadata metadata;
  final AccountDeletionPort? deletionClient;
  final ExternalLinkOpener openLink;

  Future<void> _open(BuildContext context, Uri url) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await openLink(url);
    } on Object {
      opened = false;
    }
    if (!opened) {
      messenger.showSnackBar(
          SnackBar(content: Text('無法開啟瀏覽器，請手動前往 ${url.toString()}')));
    }
  }

  Widget _linkTile(BuildContext context,
      {required Key key,
      required IconData icon,
      required String title,
      required String subtitle,
      required Uri url}) {
    final tokens = context.appTokens;
    return ListTile(
      key: key,
      contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      leading: _SupportIcon(icon: icon),
      title: Text(title,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: tokens.muted)),
      trailing: Icon(Icons.open_in_new, color: tokens.muted, size: 20),
      onTap: () => _open(context, url),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: const Text('支援與 App 資訊'),
        backgroundColor: tokens.canvas,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const AppPageTitle(
            title: '需要協助嗎？',
            subtitle: '了解資料來源、通知方式與目前安裝版本。',
          ),
          const SizedBox(height: 20),
          _SupportGroup(children: [
            ListTile(
              key: const ValueKey('line-welcome-entry'),
              contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
              leading: const _SupportIcon(icon: Icons.waving_hand_outlined),
              title: Text('從 LINE 搬來的使用導覽',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              subtitle: Text('以前在 LINE 做的事，現在在 App 哪裡',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: tokens.muted)),
              trailing: Icon(Icons.chevron_right, color: tokens.muted),
              onTap: () => showLineWelcome(Navigator.of(context)),
            ),
          ]),
          const SizedBox(height: 16),
          _SupportGroup(children: [
            _linkTile(context,
                key: const ValueKey('privacy-policy-link'),
                icon: Icons.privacy_tip_outlined,
                title: '隱私權政策',
                subtitle: '在瀏覽器開啟完整的隱私權政策',
                url: privacyPolicyUrl),
            _linkTile(context,
                key: const ValueKey('support-page-link'),
                icon: Icons.support_agent_outlined,
                title: '支援與聯絡',
                subtitle: '常見問題、聯絡方式與刪除帳號說明',
                url: supportPageUrl),
          ]),
          const SizedBox(height: 16),
          if (deletionClient != null) ...[
            _SupportGroup(children: [
              ListTile(
                key: const ValueKey('account-deletion-status-entry'),
                contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                leading: _SupportIcon(
                    icon: Icons.person_remove_outlined, danger: true),
                title: Text('刪除申請與狀態',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: tokens.danger, fontWeight: FontWeight.w700)),
                subtitle: Text('在 App 內申請，30 天內完成',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: tokens.muted)),
                trailing: Icon(Icons.chevron_right, color: tokens.muted),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => AccountDeletionPage(client: deletionClient!),
                )),
              ),
            ]),
            const SizedBox(height: 16),
          ],
          const _InfoSection(
            key: ValueKey('account-deletion-request'),
            icon: Icons.manage_accounts_outlined,
            title: '帳號與刪除申請',
            body:
                '登入後可在本頁「刪除申請與狀態」申請刪除帳號，管理員會在 30 天內刪除登入身分與 App 資料；球隊名冊與出席紀錄由球隊保留。如需更正資料，請透過既有球隊聯絡管道聯絡管理員；請不要傳送密碼、登入權杖或其他機密資料。登出 App 不會刪除帳號或伺服器資料。',
          ),
          const _InfoSection(
            icon: Icons.privacy_tip_outlined,
            title: '資料使用與隱私',
            body:
                '本 App 會使用帳號識別、賽程、出席回覆與通知內容，提供球隊管理與資訊查閱。App 不會在此頁顯示密碼、權杖或其他機密資料，亦不以廣告為目的使用資料，或將資料出售給第三方。',
          ),
          const _InfoSection(
            icon: Icons.notifications_none,
            title: '通知說明',
            body:
                'App 內的「通知」會依帳號權限保留完整的隊務消息。支援推播的版本，在你到「App 偏好設定」允許系統通知權限後，也會把隊務消息推播到這支手機；是否已啟用推播，以該頁顯示為準。本頁不會要求或判斷裝置通知權限，目前版本也不會上傳當機報告。',
          ),
          const SizedBox(height: 8),
          _SupportGroup(children: [
            ListTile(
              key: const ValueKey('app-version-metadata'),
              leading: const _SupportIcon(icon: Icons.info_outline),
              title: const Text('App 版本'),
              trailing: Text(metadata.versionLabel,
                  style: appNumericStyle(size: 18, color: tokens.text)),
            ),
            ListTile(
              key: const ValueKey('app-build-metadata'),
              leading: const _SupportIcon(icon: Icons.build_outlined),
              title: const Text('Build'),
              trailing: Text(metadata.buildLabel,
                  style: appNumericStyle(size: 18, color: tokens.text)),
            ),
          ]),
        ],
      ),
    );
  }
}

class _SupportGroup extends StatelessWidget {
  const _SupportGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tokens.border),
      ),
      child: Column(children: [
        for (var index = 0; index < children.length; index++) ...[
          if (index > 0) Divider(height: 1, indent: 68, color: tokens.border),
          children[index],
        ],
      ]),
    );
  }
}

class _SupportIcon extends StatelessWidget {
  const _SupportIcon({required this.icon, this.danger = false});

  final IconData icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: danger ? tokens.dangerSoft : tokens.canvas,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 21, color: danger ? tokens.danger : tokens.hero),
    );
  }
}

class _InfoSection extends StatelessWidget {
  const _InfoSection({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return AppSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 20, color: tokens.hero),
            const SizedBox(width: 8),
            Expanded(
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium)),
          ]),
          const SizedBox(height: 8),
          Text(body,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: tokens.muted, height: 1.6)),
        ],
      ),
    );
  }
}
