import 'package:flutter/material.dart';

import 'local_preferences.dart';

/// Tour for teammates who used the team through LINE before the App.
///
/// Source of truth for the wording: docs/user-guide/LINE_TO_APP.md. Review it
/// together with that guide whenever tabs, replies, sign-in or notifications
/// change.
const List<OnboardingStep> lineWelcomeSteps = [
  (
    icon: null,
    title: '歡迎從 LINE 過來',
    body: '你的 LINE 帳號已經連到球隊資料，以前的出席紀錄都還在，不用重新申請。',
  ),
  (
    icon: Icons.sports_baseball_outlined,
    title: '回覆出席在首頁',
    body: '下一場比賽在「首頁」最上面。點賽事卡就能回覆能到、不到、晚到、早走或未定，之後也能改。',
  ),
  (
    icon: Icons.calendar_month_outlined,
    title: '賽程與活動在行事曆',
    body: '整季的比賽和球隊活動都在「行事曆」，點進去看時間和地點。',
  ),
  (
    icon: Icons.notifications_active_outlined,
    title: '隊務消息在通知',
    body: '賽程異動、幹部提醒和活動邀請都會出現在「通知」。允許推播，手機就會即時跳出來。',
  ),
  (
    icon: Icons.help_outline,
    title: '找不到東西？',
    body: '到「我的」→「支援與 App 資訊」，這份導覽也放在那裡，隨時可以再看一次。',
  ),
];

/// Shows the tour full screen and completes when the user finishes or skips.
Future<void> showLineWelcome(NavigatorState navigator) =>
    navigator.push<void>(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (routeContext) => OnboardingPage(
        key: const ValueKey('line-welcome'),
        steps: lineWelcomeSteps,
        supportAction: const SizedBox.shrink(),
        onComplete: () async => Navigator.of(routeContext).pop(),
      ),
    ));
