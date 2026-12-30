import 'package:flutter/material.dart';

import 'integration.dart';

/// Whether this person wants game invitations in the App first.
class NotificationPreference {
  const NotificationPreference({
    required this.appFirst,
    required this.shouldAsk,
  });

  final bool appFirst;

  /// The backend allows asking now: at most every 30 days, twice in total.
  final bool shouldAsk;

  static NotificationPreference fromJson(Map<String, dynamic> body) {
    final appFirst = body['app_first'];
    final shouldAsk = body['should_ask'];
    if (appFirst is! bool || shouldAsk is! bool) {
      throw const ContractException('invalid notification preference');
    }
    return NotificationPreference(appFirst: appFirst, shouldAsk: shouldAsk);
  }
}

enum NotificationPreferenceChoice {
  appFirst('app_first'),
  line('line'),
  later('later');

  const NotificationPreferenceChoice(this.wire);
  final String wire;
}

abstract interface class NotificationPreferenceClient {
  Future<NotificationPreference> load();
  Future<NotificationPreference> choose(NotificationPreferenceChoice choice);
}

class SessionNotificationPreferenceClient
    implements NotificationPreferenceClient {
  const SessionNotificationPreferenceClient(this.session);

  static const _path = '/me/notification-preference';
  final SessionController session;

  @override
  Future<NotificationPreference> load() async =>
      _parse(await session.authorized('GET', _path));

  @override
  Future<NotificationPreference> choose(
          NotificationPreferenceChoice choice) async =>
      _parse(await session
          .authorized('PUT', _path, body: {'choice': choice.wire}));

  static NotificationPreference _parse(ApiResponse response) {
    final body = response.body;
    if (response.status != 200 || body == null) {
      if (body != null) throw ApiError.fromJson(body);
      throw const ContractException('notification preference missing');
    }
    return NotificationPreference.fromJson(body);
  }
}

/// Asked after a stored game reply. True only for an explicit yes.
Future<bool> showAppFirstQuestion(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('app-first-question'),
        scrollable: true,
        title: const Text('以後比賽邀請，用 App 通知你就好？'),
        content: const Text('有新比賽時 App 會直接通知你，點開就能回覆。'
            '之後我們會慢慢減少重複的 LINE 邀請；'
            '比賽取消等重要消息，LINE 還是會發。'),
        actions: [
          TextButton(
            key: const ValueKey('app-first-later'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('先不用'),
          ),
          FilledButton(
            key: const ValueKey('app-first-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('好，以 App 為主'),
          ),
        ],
      ),
    ) ??
    false;
