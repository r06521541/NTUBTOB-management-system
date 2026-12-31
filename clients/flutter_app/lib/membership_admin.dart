import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'integration.dart';
import 'pending_review.dart';

/// Qualification names as the server sends them.
const membershipQualificationLabels = {
  'team_player': '正式球員',
  'guest_player': '客座球員',
  'affiliate': '附屬人員',
  'staff': '工作人員',
};

const _stateLabels = {
  'active': '有效',
  'scheduled': '尚未開始',
  'expired': '已到期',
  'revoked': '已撤銷',
};

class MembershipQualification {
  const MembershipQualification({
    required this.qualification,
    required this.state,
    this.validFrom,
    this.validUntil,
    this.version,
  });

  factory MembershipQualification.fromJson(Map<String, dynamic> json) =>
      MembershipQualification(
        qualification: _string(json, 'qualification'),
        state: _string(json, 'state'),
        validFrom: _date(json['valid_from']),
        validUntil: _date(json['valid_until']),
        version: json['version'] as int?,
      );

  final String qualification, state;
  final DateTime? validFrom, validUntil;
  final int? version;

  String get label =>
      membershipQualificationLabels[qualification] ?? qualification;
  bool get active => state == 'active';

  /// Taipei calendar period, end inclusive (the server stores the next
  /// midnight as the exclusive end).
  String? get periodLabel {
    if (validFrom == null && validUntil == null) return null;
    String day(DateTime value) {
      final local = value.toUtc().add(const Duration(hours: 8));
      return '${local.year}/${local.month}/${local.day}';
    }

    final from = validFrom == null ? '不限' : day(validFrom!);
    final until = validUntil == null
        ? '不限'
        : day(validUntil!.subtract(const Duration(seconds: 1)));
    return '$from – $until';
  }
}

class MembershipPerson {
  const MembershipPerson({
    required this.personId,
    required this.name,
    required this.displayName,
    required this.status,
    required this.accessLevel,
    required this.member,
    this.attendancePaused,
    required this.qualifications,
  });

  factory MembershipPerson.fromJson(Map<String, dynamic> json) =>
      MembershipPerson(
        personId: _string(json, 'person_id'),
        name: _string(json, 'name'),
        displayName: _string(json, 'display_name'),
        status: _string(json, 'status'),
        accessLevel: _string(json, 'access_level'),
        member: json['member'] == true,
        attendancePaused: json['attendance_paused'] as bool?,
        qualifications: [
          for (final raw in json['qualifications'] as List? ?? const [])
            MembershipQualification.fromJson(raw as Map<String, dynamic>),
        ],
      );

  final String personId, name, displayName, status, accessLevel;
  final bool member;

  /// Attendance reminders are paused; null from a backend without the switch.
  final bool? attendancePaused;
  final List<MembershipQualification> qualifications;

  bool get active => status == 'active';
  MembershipQualification? qualification(String name) {
    for (final item in qualifications) {
      if (item.qualification == name) return item;
    }
    return null;
  }

  List<MembershipQualification> get current =>
      qualifications.where((item) => item.active).toList();
}

class PendingIdentity {
  const PendingIdentity({
    required this.identityId,
    required this.provider,
    required this.nickname,
    this.lastActivityAt,
    required this.stale,
  });

  factory PendingIdentity.fromJson(Map<String, dynamic> json) =>
      PendingIdentity(
        identityId: _string(json, 'identity_id'),
        provider: _string(json, 'provider'),
        nickname: _string(json, 'nickname'),
        lastActivityAt: _date(json['last_activity_at']),
        stale: json['stale'] == true,
      );

  final String identityId, provider, nickname;
  final DateTime? lastActivityAt;
  final bool stale;
}

class MemberTarget {
  const MemberTarget(this.memberId, this.name);
  final int memberId;
  final String name;
}

class MembershipDirectory {
  const MembershipDirectory({
    required this.people,
    required this.pendingIdentities,
    required this.memberTargets,
    required this.identityWritesEnabled,
  });

  factory MembershipDirectory.fromJson(Map<String, dynamic> json) =>
      MembershipDirectory(
        people: [
          for (final raw in json['people'] as List? ?? const [])
            MembershipPerson.fromJson(raw as Map<String, dynamic>),
        ],
        pendingIdentities: [
          for (final raw in json['pending_identities'] as List? ?? const [])
            PendingIdentity.fromJson(raw as Map<String, dynamic>),
        ],
        memberTargets: [
          for (final raw in json['member_targets'] as List? ?? const [])
            MemberTarget((raw as Map<String, dynamic>)['member_id'] as int,
                _string(raw, 'name')),
        ],
        identityWritesEnabled: json['identity_writes_enabled'] == true,
      );

  final List<MembershipPerson> people;
  final List<PendingIdentity> pendingIdentities;
  final List<MemberTarget> memberTargets;
  final bool identityWritesEnabled;
}

/// A change the server refused; [message] is ready to show.
class MembershipActionException implements Exception {
  const MembershipActionException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class MembershipAdminClient {
  Future<bool> isAdmin();
  Future<MembershipDirectory> load();
  Future<void> changeQualification(
    String personId, {
    required String action,
    required String qualification,
    required String reason,
    DateTime? validFrom,
    DateTime? validUntil,
  });
  Future<void> changeGuest(
    String personId, {
    required String action,
    required int expectedVersion,
    required String reason,
    DateTime? validFrom,
    DateTime? validUntil,
  });
  Future<void> approveIdentity(
    String identityId, {
    required String kind,
    required String reason,
    int? memberId,
    String? displayName,
    List<String> qualifications = const [],
  });
  Future<void> changeAttendancePause(String personId, bool paused);
  Future<List<PendingReviewMessage>> reviewMessages(String identityId);
  Future<List<PendingReviewMessage>> replyToApplicant(
      String identityId, String body);
}

class SessionMembershipAdminClient implements MembershipAdminClient {
  SessionMembershipAdminClient(this.session, {Random? random})
      : _random = random ?? Random.secure();
  final SessionController session;
  final Random _random;

  String _requestId() =>
      'app-${base64Url.encode(List.generate(18, (_) => _random.nextInt(256))).replaceAll('=', '')}';

  static String _day(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  @override
  Future<bool> isAdmin() async {
    final response = await session.authorized('GET', '/admin/access');
    return response.status == 200 && response.body?['admin'] == true;
  }

  @override
  Future<MembershipDirectory> load() async {
    final response = await session.authorized('GET', '/admin/membership');
    final body = response.body;
    if (response.status != 200 || body == null) {
      throw _failure(response);
    }
    return MembershipDirectory.fromJson(body);
  }

  Future<void> _post(String path, Map<String, dynamic> body) async {
    final response = await session
        .authorized('POST', path, body: {...body, 'request_id': _requestId()});
    if (response.status != 200) throw _failure(response);
  }

  static MembershipActionException _failure(ApiResponse response) {
    final error = response.body?['error'];
    final code = error is Map ? error['code'] : null;
    return MembershipActionException(switch ((response.status, code)) {
      (403, _) => '只有系統管理者可以操作',
      (409, _) => '資料已被更新或狀態不允許，請重新整理後再試',
      (422, _) => '內容不正確，請檢查日期與原因',
      (503, 'maintenance_unavailable') => '目前未開放身分審核，請稍後再試',
      _ => '暫時無法完成，請稍後再試',
    });
  }

  @override
  Future<void> changeAttendancePause(String personId, bool paused) async {
    final response = await session.authorized(
        'PUT', '/admin/people/$personId/attendance-pause',
        body: {'paused': paused});
    if (response.status != 200) throw _failure(response);
  }

  @override
  Future<void> changeQualification(
    String personId, {
    required String action,
    required String qualification,
    required String reason,
    DateTime? validFrom,
    DateTime? validUntil,
  }) =>
      _post('/admin/people/$personId/qualifications', {
        'action': action,
        'qualification': qualification,
        'reason': reason,
        if (validFrom != null) 'valid_from': _day(validFrom),
        if (validUntil != null) 'valid_until': _day(validUntil),
      });

  @override
  Future<void> changeGuest(
    String personId, {
    required String action,
    required int expectedVersion,
    required String reason,
    DateTime? validFrom,
    DateTime? validUntil,
  }) =>
      _post('/admin/people/$personId/guest', {
        'action': action,
        'expected_version': expectedVersion,
        'reason': reason,
        if (validFrom != null) 'valid_from': _day(validFrom),
        if (validUntil != null) 'valid_until': _day(validUntil),
      });

  @override
  Future<void> approveIdentity(
    String identityId, {
    required String kind,
    required String reason,
    int? memberId,
    String? displayName,
    List<String> qualifications = const [],
  }) =>
      _post('/admin/identities/$identityId/approval', {
        'kind': kind,
        'reason': reason,
        if (memberId != null) 'member_id': memberId,
        if (displayName != null) 'display_name': displayName,
        if (kind == 'non_member') 'qualifications': qualifications,
      });

  static List<PendingReviewMessage> _messages(ApiResponse response) {
    final items = response.body?['messages'];
    if (response.status != 200 || items is! List) throw _failure(response);
    return [
      for (final item in items)
        PendingReviewMessage.fromJson(Map<String, dynamic>.from(item as Map))
    ];
  }

  @override
  Future<List<PendingReviewMessage>> reviewMessages(String identityId) async =>
      _messages(await session.authorized(
          'GET', '/admin/identities/$identityId/messages'));

  @override
  Future<List<PendingReviewMessage>> replyToApplicant(
          String identityId, String body) async =>
      _messages(await session.authorized(
          'POST', '/admin/identities/$identityId/messages',
          body: {'body': body, 'request_id': _requestId()}));
}

String _string(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw ContractException('invalid membership $key');
  return value;
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.parse(value).toUtc() : null;

// ---------------------------------------------------------------------------
// Pages

class MembershipAdminPage extends StatefulWidget {
  const MembershipAdminPage({super.key, required this.client});
  final MembershipAdminClient client;

  @override
  State<MembershipAdminPage> createState() => _MembershipAdminPageState();
}

enum _PeopleFilter { all, team, guest, other, inactive }

class _MembershipAdminPageState extends State<MembershipAdminPage> {
  MembershipDirectory? directory;
  Object? error;
  String query = '';
  _PeopleFilter filter = _PeopleFilter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final value = await widget.client.load();
      if (mounted) setState(() => directory = value);
    } catch (caught) {
      if (mounted) setState(() => error = caught);
    }
  }

  bool _matches(MembershipPerson person) {
    final text = query.trim();
    if (text.isNotEmpty &&
        !person.name.contains(text) &&
        !person.displayName.contains(text)) {
      return false;
    }
    bool has(String name) => person.qualification(name)?.active ?? false;
    return switch (filter) {
      _PeopleFilter.all => person.active,
      _PeopleFilter.team => person.active && has('team_player'),
      _PeopleFilter.guest => person.active &&
          const {'active', 'scheduled'}
              .contains(person.qualification('guest_player')?.state),
      _PeopleFilter.other =>
        person.active && (has('affiliate') || has('staff')),
      _PeopleFilter.inactive => !person.active,
    };
  }

  Future<void> _openPerson(MembershipPerson person) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) =>
          MembershipPersonPage(client: widget.client, person: person),
    ));
    if (changed == true) await _load();
  }

  Future<void> _review(PendingIdentity identity) async {
    final approved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PendingIdentityPage(
        client: widget.client,
        identity: identity,
        targets: directory!.memberTargets,
        writesEnabled: directory!.identityWritesEnabled,
      ),
    ));
    if (approved == true) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已核准')));
      }
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final value = directory;
    final pending = value?.pendingIdentities ?? const <PendingIdentity>[];
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: tokens.canvas,
        appBar: AppBar(
          title: const Text('成員資格管理'),
          backgroundColor: tokens.canvas,
          actions: [
            IconButton(
              key: const ValueKey('membership-refresh'),
              tooltip: '重新整理',
              onPressed: _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: TabBar(tabs: [
            const Tab(text: '人員'),
            Tab(
              key: const ValueKey('membership-pending-tab'),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('待審核'),
                if (pending.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Badge(label: Text('${pending.length}')),
                ],
              ]),
            ),
          ]),
        ),
        body: value == null
            ? Padding(
                padding: const EdgeInsets.all(AppSpacing.regular),
                child: error == null
                    ? const AppStatusPanel(
                        icon: Icons.groups_outlined,
                        title: '讀取成員資料中',
                        loading: true)
                    : Column(children: [
                        AppStatusPanel(
                          key: const ValueKey('membership-error'),
                          icon: Icons.error_outline,
                          title: '無法讀取成員資料',
                          message: error is MembershipActionException
                              ? '$error'
                              : '請確認網路後再試一次。',
                          tone: AppStatusTone.danger,
                        ),
                        const SizedBox(height: AppSpacing.compact),
                        OutlinedButton(
                            onPressed: _load, child: const Text('再試一次')),
                      ]),
              )
            : TabBarView(children: [
                _peopleTab(context, value),
                _pendingTab(context, value),
              ]),
      ),
    );
  }

  Widget _peopleTab(BuildContext context, MembershipDirectory value) {
    final people = value.people.where(_matches).toList();
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.regular),
      children: [
        TextField(
          key: const ValueKey('membership-search'),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: '搜尋名字',
          ),
          onChanged: (text) => setState(() => query = text),
        ),
        const SizedBox(height: AppSpacing.compact),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (option, label) in const [
              (_PeopleFilter.all, '全部'),
              (_PeopleFilter.team, '正式'),
              (_PeopleFilter.guest, '客座'),
              (_PeopleFilter.other, '附屬／工作'),
              (_PeopleFilter.inactive, '已停用'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  key: ValueKey('membership-filter-${option.name}'),
                  label: Text(label),
                  selected: filter == option,
                  onSelected: (_) => setState(() => filter = option),
                ),
              ),
          ]),
        ),
        const SizedBox(height: AppSpacing.compact),
        Text('${people.length} 人',
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: context.appTokens.muted)),
        const SizedBox(height: 4),
        if (people.isEmpty)
          const AppStatusPanel(icon: Icons.person_search, title: '沒有符合的人')
        else
          AppSurfaceCard(
            child: Column(children: [
              for (final (index, person) in people.indexed) ...[
                if (index > 0) const Divider(height: 1),
                _PersonRow(person: person, onTap: () => _openPerson(person)),
              ],
            ]),
          ),
      ],
    );
  }

  Widget _pendingTab(BuildContext context, MembershipDirectory value) {
    final tokens = context.appTokens;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.regular),
      children: [
        if (!value.identityWritesEnabled)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.compact),
            child: AppStatusPanel(
              key: ValueKey('membership-identity-writes-off'),
              icon: Icons.lock_clock_outlined,
              title: '目前未開放身分審核',
              message: '伺服器的身分維護開關關閉中，只能查看，無法核准。',
              tone: AppStatusTone.warning,
            ),
          ),
        if (value.pendingIdentities.isEmpty)
          const AppStatusPanel(
              icon: Icons.verified_user_outlined, title: '沒有待審核的申請')
        else
          AppSurfaceCard(
            child: Column(children: [
              for (final (index, identity)
                  in value.pendingIdentities.indexed) ...[
                if (index > 0) const Divider(height: 1),
                ListTile(
                  key: ValueKey('membership-identity-${identity.identityId}'),
                  leading: CircleAvatar(
                    backgroundColor: tokens.canvas,
                    child: Icon(
                        switch (identity.provider) {
                          'apple' => Icons.apple,
                          'google' => Icons.verified_user_outlined,
                          _ => Icons.chat_bubble_outline,
                        },
                        color: tokens.text),
                  ),
                  title: Text(identity.nickname),
                  subtitle: Text([
                    switch (identity.provider) {
                      'apple' => 'Apple 登入',
                      'google' => '審核碼登入',
                      _ => 'LINE 登入',
                    },
                    if (identity.stale) '超過 30 天未處理',
                  ].join('・')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _review(identity),
                ),
              ],
            ]),
          ),
      ],
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.onTap});
  final MembershipPerson person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final current = person.current;
    final scheduledGuest =
        person.qualification('guest_player')?.state == 'scheduled';
    return ListTile(
      key: ValueKey('membership-person-${person.personId}'),
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: person.active ? tokens.hero : tokens.border,
        child: Text(person.name.isEmpty ? '?' : person.name.characters.first,
            style: const TextStyle(
                color: appBrandGold, fontWeight: FontWeight.w700)),
      ),
      title: Text(person.name),
      subtitle: Wrap(spacing: 6, runSpacing: 4, children: [
        if (!person.active) _Tag('已停用', tokens.danger),
        if (person.attendancePaused ?? false) _Tag('暫停提醒', tokens.warning),
        for (final item in current) _Tag(item.label, tokens.text),
        if (scheduledGuest) _Tag('客座（未開始）', tokens.muted),
        if (person.active && current.isEmpty && !scheduledGuest)
          _Tag('無資格', tokens.muted),
      ]),
      trailing: const Icon(Icons.chevron_right),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Text(text,
            style:
                Theme.of(context).textTheme.labelSmall?.copyWith(color: color)),
      );
}

class MembershipPersonPage extends StatefulWidget {
  const MembershipPersonPage(
      {super.key, required this.client, required this.person});
  final MembershipAdminClient client;
  final MembershipPerson person;

  @override
  State<MembershipPersonPage> createState() => _MembershipPersonPageState();
}

class _MembershipPersonPageState extends State<MembershipPersonPage> {
  bool busy = false;

  MembershipPerson get person => widget.person;

  Future<void> _run(String title, Future<void> Function(String reason) action,
      {String? detail}) async {
    final reason = await _askReason(context, title: title, detail: detail);
    if (reason == null || !mounted) return;
    await _apply(title, () => action(reason));
  }

  Future<void> _apply(String title, Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$title：已完成')));
      Navigator.of(context).pop(true);
    } on MembershipActionException catch (error) {
      if (mounted) _showError(error.message);
    } catch (_) {
      if (mounted) _showError('暫時無法完成，請稍後再試');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _showError(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _grantGuest() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5, now.month, now.day),
      helpText: '客座期間',
      saveText: '下一步',
    );
    if (range == null) return;
    await _run('核發客座資格', (reason) {
      return widget.client.changeGuest(person.personId,
          action: 'grant',
          expectedVersion: 0,
          reason: reason,
          validFrom: range.start,
          validUntil: range.end);
    }, detail: '${_d(range.start)} – ${_d(range.end)}');
  }

  Future<void> _extendGuest(MembershipQualification guest) async {
    final now = DateTime.now();
    final currentEnd = guest.validUntil!.toLocal();
    final picked = await showDatePicker(
      context: context,
      initialDate: currentEnd,
      firstDate: currentEnd.isAfter(now) ? currentEnd : now,
      lastDate: guest.validFrom!.toLocal().add(const Duration(days: 365 * 5)),
      helpText: '延長到哪一天（含當天）',
    );
    if (picked == null) return;
    await _run('延長客座期限', (reason) {
      return widget.client.changeGuest(person.personId,
          action: 'extend',
          expectedVersion: guest.version ?? 0,
          reason: reason,
          validUntil: picked);
    }, detail: '延長到 ${_d(picked)}');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final guest = person.qualification('guest_player');
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(title: Text(person.name), backgroundColor: tokens.canvas),
      body: AbsorbPointer(
        absorbing: busy,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.regular),
          children: [
            AppSurfaceCard(
              padding: const EdgeInsets.all(AppSpacing.regular),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(person.name,
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                      [
                        if (person.displayName != person.name)
                          '暱稱 ${person.displayName}',
                        person.member ? '校友名冊成員' : '非名冊成員',
                        switch (person.accessLevel) {
                          'admin' => '系統管理者',
                          'officer' => '幹部',
                          _ => '一般使用者',
                        },
                        if (!person.active) '已停用',
                      ].join('・'),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: tokens.muted)),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.compact),
            if (person.attendancePaused case final paused? when person.active)
              AppSurfaceCard(
                key: const ValueKey('membership-attendance-pause'),
                padding: const EdgeInsets.all(AppSpacing.regular),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                        child: Text('出席提醒',
                            style: Theme.of(context).textTheme.titleMedium),
                      ),
                      Text(paused ? '已暫停' : '正常提醒',
                          style: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(
                                  color: paused
                                      ? tokens.warning
                                      : tokens.success)),
                    ]),
                    const SizedBox(height: 4),
                    Text(
                        '給出國或長期不能打的隊友。暫停後不會提醒他回覆出席，也不列入待追蹤；'
                        '比賽邀請和取消等通知照常。連續 12 場沒回覆會自動解除，之後他一回覆就恢復提醒。',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: tokens.muted)),
                    const SizedBox(height: AppSpacing.compact),
                    FilledButton.tonal(
                      key: const ValueKey('membership-attendance-pause-toggle'),
                      onPressed: () => _apply(
                          paused ? '恢復出席提醒' : '暫停出席提醒',
                          () => widget.client
                              .changeAttendancePause(person.personId, !paused)),
                      child: Text(paused ? '恢復提醒' : '暫停提醒'),
                    ),
                  ],
                ),
              ),
            _qualificationCard(
              context,
              'team_player',
              note: '正式球員由核准隊員帶入；撤銷功能尚未開放。',
            ),
            _qualificationCard(
              context,
              'guest_player',
              note: person.member ? '名冊成員不能同時是客座球員。' : '期限最長五年；撤銷後不能在這裡重新核發。',
              actions: person.member || !person.active
                  ? const []
                  : [
                      if (guest == null)
                        FilledButton.tonal(
                          key: const ValueKey('membership-guest-grant'),
                          onPressed: _grantGuest,
                          child: const Text('核發客座'),
                        ),
                      if (guest != null &&
                          guest.state != 'revoked' &&
                          guest.validFrom != null &&
                          guest.validUntil != null)
                        OutlinedButton(
                          key: const ValueKey('membership-guest-extend'),
                          onPressed: () => _extendGuest(guest),
                          child: const Text('延長期限'),
                        ),
                      if (guest != null && guest.state != 'revoked')
                        TextButton(
                          key: const ValueKey('membership-guest-revoke'),
                          style: TextButton.styleFrom(
                              foregroundColor: tokens.danger),
                          onPressed: () => _run(
                              '撤銷客座資格',
                              (reason) => widget.client.changeGuest(
                                  person.personId,
                                  action: 'revoke',
                                  expectedVersion: guest.version ?? 0,
                                  reason: reason)),
                          child: const Text('撤銷'),
                        ),
                    ],
            ),
            for (final name in const ['affiliate', 'staff'])
              _qualificationCard(
                context,
                name,
                actions: !person.active
                    ? const []
                    : [
                        if (!(person.qualification(name)?.active ?? false))
                          FilledButton.tonal(
                            key: ValueKey('membership-$name-grant'),
                            onPressed: () => _run(
                                '核發${membershipQualificationLabels[name]}',
                                (reason) => widget.client.changeQualification(
                                    person.personId,
                                    action: 'grant',
                                    qualification: name,
                                    reason: reason)),
                            child: const Text('核發'),
                          )
                        else
                          TextButton(
                            key: ValueKey('membership-$name-revoke'),
                            style: TextButton.styleFrom(
                                foregroundColor: tokens.danger),
                            onPressed: () => _run(
                                '撤銷${membershipQualificationLabels[name]}',
                                (reason) => widget.client.changeQualification(
                                    person.personId,
                                    action: 'revoke',
                                    qualification: name,
                                    reason: reason)),
                            child: const Text('撤銷'),
                          ),
                      ],
              ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(AppSpacing.regular),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }

  Widget _qualificationCard(BuildContext context, String name,
      {String? note, List<Widget> actions = const []}) {
    final tokens = context.appTokens;
    final item = person.qualification(name);
    final stateLabel =
        item == null ? '沒有' : _stateLabels[item.state] ?? item.state;
    final color = switch (item?.state) {
      'active' => tokens.success,
      'scheduled' => tokens.warning,
      null => tokens.muted,
      _ => tokens.danger,
    };
    return AppSurfaceCard(
      key: ValueKey('membership-qualification-$name'),
      padding: const EdgeInsets.all(AppSpacing.regular),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(membershipQualificationLabels[name]!,
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            Text(stateLabel,
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: color)),
          ]),
          if (item?.periodLabel case final period?) ...[
            const SizedBox(height: 4),
            Text('期間 $period',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: tokens.muted)),
          ],
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: tokens.muted)),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.compact),
            Wrap(spacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}

String _d(DateTime value) => '${value.year}/${value.month}/${value.day}';

/// Every change is audited with a reason (3–300 characters), as on the web.
Future<String?> _askReason(BuildContext context,
    {required String title, String? detail}) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final valid = controller.text.trim().length >= 3;
        return AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (detail != null) ...[
                Text(detail),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const ValueKey('membership-reason'),
                controller: controller,
                autofocus: true,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: '原因（會留在紀錄中）',
                  helperText: '至少 3 個字',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消')),
            FilledButton(
              key: const ValueKey('membership-reason-confirm'),
              onPressed: valid
                  ? () => Navigator.of(context).pop(controller.text.trim())
                  : null,
              child: const Text('確認'),
            ),
          ],
        );
      },
    ),
  );
}

/// One pending applicant: the conversation, a reply box and the approval.
class PendingIdentityPage extends StatefulWidget {
  const PendingIdentityPage({
    super.key,
    required this.client,
    required this.identity,
    required this.targets,
    required this.writesEnabled,
  });
  final MembershipAdminClient client;
  final PendingIdentity identity;
  final List<MemberTarget> targets;
  final bool writesEnabled;

  @override
  State<PendingIdentityPage> createState() => _PendingIdentityPageState();
}

class _PendingIdentityPageState extends State<PendingIdentityPage> {
  final reply = TextEditingController();
  List<PendingReviewMessage>? messages;
  String? error;
  bool sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    reply.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final loaded =
          await widget.client.reviewMessages(widget.identity.identityId);
      if (mounted) setState(() => messages = loaded);
    } on MembershipActionException catch (caught) {
      if (mounted) setState(() => error = caught.message);
    } catch (_) {
      if (mounted) setState(() => error = '無法讀取對話，請確認網路後再試');
    }
  }

  Future<void> _send() async {
    final text = reply.text.trim();
    if (text.isEmpty) return;
    setState(() {
      sending = true;
      error = null;
    });
    try {
      final updated = await widget.client
          .replyToApplicant(widget.identity.identityId, text);
      reply.clear();
      if (mounted) setState(() => messages = updated);
    } on MembershipActionException catch (caught) {
      if (mounted) setState(() => error = caught.message);
    } catch (_) {
      if (mounted) setState(() => error = '暫時無法送出，請稍後再試');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _approve() async {
    final approved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _IdentityApprovalSheet(
        client: widget.client,
        identity: widget.identity,
        targets: widget.targets,
      ),
    );
    if (approved == true && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final loaded = messages;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: Text(widget.identity.nickname),
        backgroundColor: tokens.canvas,
        actions: [
          IconButton(
            key: const ValueKey('identity-conversation-refresh'),
            tooltip: '重新整理',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.regular),
              children: [
                Text('申請者看得到你的回覆。先聊聊確認是誰，再按下方「審核」連結隊員或核准。',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: tokens.muted)),
                const SizedBox(height: AppSpacing.compact),
                if (loaded == null && error == null)
                  const AppStatusPanel(
                      icon: Icons.forum_outlined, title: '讀取對話中', loading: true)
                else if (loaded != null && loaded.isEmpty)
                  const AppStatusPanel(
                      key: ValueKey('identity-conversation-empty'),
                      icon: Icons.forum_outlined,
                      title: '還沒有對話',
                      message: '可以先打聲招呼，問問對方是誰。')
                else
                  for (final item in loaded ?? const <PendingReviewMessage>[])
                    ReviewMessageBubble(item: item, adminView: true),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        key: const ValueKey('identity-conversation-error'),
                        style: TextStyle(color: tokens.danger)),
                  ),
              ],
            ),
          ),
          if (!widget.writesEnabled)
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.regular, vertical: 8),
              child: Text('目前未開放身分審核，只能查看對話。',
                  key: const ValueKey('identity-conversation-readonly'),
                  style: TextStyle(color: tokens.muted)),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.regular, 8,
                  AppSpacing.regular, AppSpacing.regular),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('identity-reply'),
                          controller: reply,
                          maxLength: 1000,
                          minLines: 1,
                          maxLines: 4,
                          enabled: !sending,
                          decoration: const InputDecoration(
                              hintText: '回覆申請者', counterText: ''),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        key: const ValueKey('identity-reply-send'),
                        tooltip: '送出',
                        onPressed:
                            sending || reply.text.trim().isEmpty ? null : _send,
                        icon: const Icon(Icons.send),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('identity-approve'),
                      onPressed: sending ? null : _approve,
                      icon: const Icon(Icons.how_to_reg_outlined),
                      label: const Text('審核'),
                    ),
                  ]),
            ),
        ]),
      ),
    );
  }
}

class _IdentityApprovalSheet extends StatefulWidget {
  const _IdentityApprovalSheet({
    required this.client,
    required this.identity,
    required this.targets,
  });
  final MembershipAdminClient client;
  final PendingIdentity identity;
  final List<MemberTarget> targets;

  @override
  State<_IdentityApprovalSheet> createState() => _IdentityApprovalSheetState();
}

class _IdentityApprovalSheetState extends State<_IdentityApprovalSheet> {
  String kind = 'member';
  MemberTarget? target;
  String query = '';
  // Only LINE gives a real nickname; other providers show a label such as
  // "Apple 申請者 #12", which must not become someone's display name.
  late final TextEditingController name = TextEditingController(
      text: widget.identity.provider == 'line' ? widget.identity.nickname : '');
  final TextEditingController reason = TextEditingController();
  final Set<String> extras = {};
  bool busy = false;
  String? error;

  bool get ready =>
      reason.text.trim().length >= 3 &&
      (kind == 'member' ? target != null : name.text.trim().isNotEmpty);

  Future<void> _submit() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.client.approveIdentity(
        widget.identity.identityId,
        kind: kind,
        reason: reason.text.trim(),
        memberId: kind == 'member' ? target!.memberId : null,
        displayName: kind == 'non_member' ? name.text.trim() : null,
        qualifications: kind == 'non_member' ? extras.toList() : const [],
      );
      if (mounted) Navigator.of(context).pop(true);
    } on MembershipActionException catch (caught) {
      if (mounted) setState(() => error = caught.message);
    } catch (_) {
      if (mounted) setState(() => error = '暫時無法完成，請稍後再試');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final matches = widget.targets
        .where((item) => query.isEmpty || item.name.contains(query))
        .take(30)
        .toList();
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('審核「${widget.identity.nickname}」',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('不會依名字自動配對，請確認是本人再核准。',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: tokens.muted)),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              key: const ValueKey('approval-kind'),
              segments: const [
                ButtonSegment(value: 'member', label: Text('連結既有隊員')),
                ButtonSegment(value: 'non_member', label: Text('非隊員')),
              ],
              selected: {kind},
              onSelectionChanged:
                  busy ? null : (value) => setState(() => kind = value.single),
            ),
            const SizedBox(height: 12),
            if (kind == 'member') ...[
              TextField(
                key: const ValueKey('approval-member-search'),
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search), hintText: '搜尋隊員名字'),
                onChanged: (text) => setState(() => query = text.trim()),
              ),
              const SizedBox(height: 8),
              for (final item in matches)
                ListTile(
                  key: ValueKey('approval-member-${item.memberId}'),
                  selected: target?.memberId == item.memberId,
                  title: Text(item.name),
                  trailing: Icon(target?.memberId == item.memberId
                      ? Icons.check_circle
                      : Icons.circle_outlined),
                  onTap: busy ? null : () => setState(() => target = item),
                ),
            ] else ...[
              TextField(
                key: const ValueKey('approval-display-name'),
                controller: name,
                decoration: const InputDecoration(labelText: '顯示名稱'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              for (final extra in const ['affiliate', 'staff'])
                CheckboxListTile(
                  key: ValueKey('approval-extra-$extra'),
                  value: extras.contains(extra),
                  title: Text(membershipQualificationLabels[extra]!),
                  onChanged: busy
                      ? null
                      : (value) => setState(() => value == true
                          ? extras.add(extra)
                          : extras.remove(extra)),
                ),
              Text('客座資格請在核准後到人員頁核發。',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: tokens.muted)),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('approval-reason'),
              controller: reason,
              maxLength: 300,
              decoration: const InputDecoration(
                  labelText: '原因（會留在紀錄中）', helperText: '至少 3 個字'),
              onChanged: (_) => setState(() {}),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(error!,
                    key: const ValueKey('approval-error'),
                    style: TextStyle(color: tokens.danger)),
              ),
            FilledButton(
              key: const ValueKey('approval-submit'),
              onPressed: ready && !busy ? _submit : null,
              child: Text(busy ? '處理中…' : '核准'),
            ),
            const SizedBox(height: 4),
            TextButton(
              key: const ValueKey('approval-later'),
              onPressed: busy ? null : () => Navigator.of(context).pop(false),
              child: const Text('先不決定'),
            ),
          ],
        ),
      ),
    );
  }
}
