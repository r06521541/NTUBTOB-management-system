import 'package:flutter/material.dart';

import 'local_preferences.dart';

/// Tour for teammates who used the team through LINE before the App.
///
/// Source of truth for the wording: docs/user-guide/LINE_TO_APP.md. Review it
/// together with that guide whenever tabs, replies, sign-in or notifications
/// change; the screenshots under assets/tour/ come from the fictional demo
/// build and must be retaken when those screens change (steps in the guide).
const List<OnboardingStep> lineWelcomeSteps = [
  (
    icon: null,
    title: '歡迎從 LINE 過來',
    body: '你的 LINE 帳號已經連到球隊資料，以前的出席紀錄都還在，不用重新申請。',
    image: null,
    imageLabel: null,
  ),
  (
    icon: Icons.sports_baseball_outlined,
    title: '回覆出席在首頁',
    body: '下一場比賽在「首頁」最上面。直接按賽事卡上的按鈕回覆能到、不到、晚到、早走或未定，之後也能改。',
    image: 'assets/tour/home.png',
    imageLabel: '首頁示意：最上面的賽事卡有能到、不到、晚到、早走、未定按鈕，下方分頁列的「首頁」被框起來',
  ),
  (
    icon: Icons.calendar_month_outlined,
    title: '賽程與活動在行事曆',
    body: '整季的比賽和球隊活動都在「行事曆」，點進去看時間和地點。',
    image: 'assets/tour/calendar.png',
    imageLabel: '行事曆示意：月曆上有比賽的日子會標出來，點日期後下方列出當天的比賽，分頁列的「行事曆」被框起來',
  ),
  (
    icon: Icons.notifications_active_outlined,
    title: '隊務消息在通知',
    body: '賽程異動、幹部提醒和活動邀請都會出現在「通知」。允許推播，手機就會即時跳出來。',
    image: 'assets/tour/notifications.png',
    imageLabel: '通知示意：隊務消息依日期排列，未讀的有紅點，分頁列的「通知」被框起來',
  ),
  (
    icon: Icons.help_outline,
    title: '找不到東西？',
    body: '到「我的」→「支援與 App 資訊」，這份導覽也放在那裡，隨時可以再看一次。',
    image: 'assets/tour/support.png',
    imageLabel: '我的示意：「支援與 App 資訊」這一列被框起來，分頁列的「我的」也被框起來',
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
