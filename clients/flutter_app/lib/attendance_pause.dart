import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'integration.dart';

/// This person's own switch for attendance reminders.
abstract interface class AttendancePauseClient {
  Future<bool> load();
  Future<bool> choose(bool paused);
}

class SessionAttendancePauseClient implements AttendancePauseClient {
  const SessionAttendancePauseClient(this.session);

  static const _path = '/me/attendance-pause';
  final SessionController session;

  @override
  Future<bool> load() async => _parse(await session.authorized('GET', _path));

  @override
  Future<bool> choose(bool paused) async =>
      _parse(await session.authorized('PUT', _path, body: {'paused': paused}));

  static bool _parse(ApiResponse response) {
    final paused = response.body?['paused'];
    if (response.status != 200 || paused is! bool) {
      throw const ContractException('attendance pause missing');
    }
    return paused;
  }
}

class AttendancePauseTile extends StatelessWidget {
  const AttendancePauseTile({
    super.key,
    required this.paused,
    required this.onChanged,
  });

  final bool paused;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final text = Theme.of(context).textTheme;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: tokens.canvas,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.pause_circle_outline, size: 21, color: tokens.hero),
      ),
      title: Text('暫停出席提醒',
          style: text.titleSmall
              ?.copyWith(color: tokens.text, fontWeight: FontWeight.w700)),
      subtitle: Text(
          paused
              ? '已暫停，不會再提醒你回覆出席。比賽邀請和取消等通知照常。'
                  '連續 12 場沒回覆會自動解除，之後你一回覆就恢復提醒。'
              : '出國或長期不能打球時可以打開，就不會一直提醒你回覆。',
          style: text.bodySmall?.copyWith(color: tokens.muted)),
      trailing: Switch(
        key: const ValueKey('attendance-pause-switch'),
        value: paused,
        onChanged: onChanged,
      ),
    );
  }
}
