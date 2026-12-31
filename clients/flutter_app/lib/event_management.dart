import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'integration.dart';

/// Officer event management: drafts, activities, publish, cancel and the
/// in-app notification to the invitees. The server (same repository as the
/// Web Portal) decides who may do each step.

const eventTypeLabels = {
  'game': '比賽',
  'meal': '聚餐',
  'trip': '旅程',
  'practice': '練球',
  'social': '聯誼',
  'other': '其他',
};

const activityTypeLabels = {
  'game': '比賽',
  'meal': '用餐',
  'transport': '交通',
  'lodging': '住宿',
  'gathering': '集合',
  'other': '其他',
};

const eligibilityLabels = {
  'team_player': '正式球員',
  'guest_player': '客座球員',
  'affiliate': '校友／親友',
  'staff': '隊務人員',
};

const _statusLabels = {
  'draft': '草稿',
  'published': '已發布',
  'cancelled': '已取消',
};

const _notificationLabels = {
  'event_published': '活動已發布',
  'event_updated': '活動內容已更新',
  'event_cancelled': '活動已取消',
};

class ManagedActivity {
  const ManagedActivity({
    required this.id,
    required this.title,
    required this.type,
    required this.startAt,
    this.endAt,
    this.linkedGameId,
    this.cancellableFriendly = false,
  });

  factory ManagedActivity.fromJson(Map<String, dynamic> json) =>
      ManagedActivity(
        id: json['activity_id'] as String,
        title: json['title'] as String,
        type: json['activity_type'] as String,
        startAt: DateTime.parse(json['start_at'] as String),
        endAt: json['end_at'] == null
            ? null
            : DateTime.parse(json['end_at'] as String),
        linkedGameId: json['linked_game_id'] as String?,
        // Older servers never say.
        cancellableFriendly: json['cancellable_friendly'] == true,
      );

  final String id, title, type;
  final DateTime startAt;
  final DateTime? endAt;

  /// Set when this entry is a game: its title and time follow the game, so it
  /// can only be moved or taken out.
  final String? linkedGameId;

  /// An upcoming friendly, which can be cancelled together with the event.
  final bool cancellableFriendly;
}

class ManagedEvent {
  const ManagedEvent({
    required this.id,
    required this.title,
    required this.type,
    required this.status,
    required this.startAt,
    required this.version,
    required this.eligibility,
    this.endAt,
    this.activities = const [],
  });

  factory ManagedEvent.fromJson(Map<String, dynamic> json) => ManagedEvent(
        id: json['event_id'] as String,
        title: json['title'] as String,
        type: json['event_type'] as String,
        status: json['status'] as String,
        startAt: DateTime.parse(json['start_at'] as String),
        endAt: json['end_at'] == null
            ? null
            : DateTime.parse(json['end_at'] as String),
        version: json['version'] as int,
        eligibility: (json['eligibility'] as List).cast<String>(),
        activities: [
          for (final item in json['activities'] as List)
            ManagedActivity.fromJson((item as Map).cast<String, dynamic>()),
        ],
      );

  final String id, title, type, status;
  final DateTime startAt;
  final DateTime? endAt;
  final int version;
  final List<String> eligibility;
  final List<ManagedActivity> activities;

  bool hasGame(String gameId) =>
      activities.any((activity) => activity.linkedGameId == gameId);
  bool get isDraft => status == 'draft';
  bool get isPublished => status == 'published';
  bool get isCancelled => status == 'cancelled';
}

int _taipeiDay(DateTime value) =>
    value.toUtc().add(const Duration(hours: 8)).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// Whether a game lies entirely within an event's time. An event without an
/// end takes games that start later on its own day.
bool eventCoversGame(DateTime eventStart, DateTime? eventEnd,
        DateTime gameStart, DateTime gameEnd) =>
    !gameStart.isBefore(eventStart) &&
    (eventEnd == null
        ? _taipeiDay(gameStart) == _taipeiDay(eventStart)
        : !gameEnd.isAfter(eventEnd));

/// Teammates hear about a cancelled game from the daily 16:30 (Taipei) notice,
/// so a game that starts before the next one is cancelled without any.
bool cancelledWithoutNotice(DateTime gameStart, DateTime now) {
  final taipei = now.toUtc().add(const Duration(hours: 8));
  var next = DateTime.utc(taipei.year, taipei.month, taipei.day, 8, 30);
  if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
  return !gameStart.isAfter(next);
}

/// Fields shared by creating and editing an event.
class EventDraft {
  const EventDraft({
    required this.title,
    required this.type,
    required this.startAt,
    required this.eligibility,
    this.endAt,
  });

  final String title, type;
  final DateTime startAt;
  final DateTime? endAt;
  final List<String> eligibility;

  Map<String, dynamic> toJson() => {
        'title': title,
        'event_type': type,
        'start_at': startAt.toUtc().toIso8601String(),
        'end_at': endAt?.toUtc().toIso8601String(),
        'eligibility': eligibility,
      };
}

class ActivityDraft {
  const ActivityDraft({
    required this.title,
    required this.type,
    required this.startAt,
    this.endAt,
  });

  final String title, type;
  final DateTime startAt;
  final DateTime? endAt;

  Map<String, dynamic> toJson() => {
        'title': title,
        'activity_type': type,
        'start_at': startAt.toUtc().toIso8601String(),
        'end_at': endAt?.toUtc().toIso8601String(),
      };
}

class EventNotificationPreview {
  const EventNotificationPreview({
    required this.type,
    required this.recipientCount,
    required this.revision,
    required this.confirmationText,
  });

  final String type, revision, confirmationText;
  final int recipientCount;
}

class EventActionException implements Exception {
  const EventActionException(this.message, {this.unknownOutcome = false});
  final String message;

  /// The request may or may not have been applied (no response arrived).
  final bool unknownOutcome;
  @override
  String toString() => message;
}

abstract interface class EventManagementClient {
  Future<List<ManagedEvent>> list();
  Future<ManagedEvent> get(String eventId);
  Future<ManagedEvent> create(EventDraft draft);
  Future<ManagedEvent> update(ManagedEvent event, EventDraft draft);
  Future<ManagedEvent> publish(String eventId);

  /// Cancels the event together with the friendlies in [gameIds], or nothing
  /// at all. A retry repeats both [requestId] and [gameIds].
  Future<ManagedEvent> cancel(String eventId,
      {required String requestId, List<String> gameIds = const []});

  /// Deletes a draft for good. Repeating it is harmless.
  Future<void> deleteDraft(String eventId);
  Future<ManagedEvent> addActivity(String eventId, ActivityDraft draft);
  Future<ManagedEvent> updateActivity(
      String eventId, String activityId, ActivityDraft draft);

  /// Games an officer can choose from, invited or not.
  Future<List<Game>> games();

  /// Puts an existing game into the event. Adding it twice changes nothing,
  /// so a failed attempt can always be repeated.
  Future<ManagedEvent> addGame(String eventId, String gameId);

  /// [action] is `delete`, `up` or `down`.
  Future<ManagedEvent> changeActivity(
      String eventId, String activityId, String action);
  Future<EventNotificationPreview> previewNotification(String eventId);
  Future<int> sendNotification(
      String eventId, EventNotificationPreview preview, String requestId);
  String newRequestId();
}

class SessionEventManagementClient implements EventManagementClient {
  SessionEventManagementClient(this.session,
      {required this.loadGames, Random? random})
      : _random = random ?? Random.secure();
  final SessionController session;
  final Future<List<Game>> Function() loadGames;
  final Random _random;

  @override
  String newRequestId() =>
      'app-${base64Url.encode(List.generate(18, (_) => _random.nextInt(256))).replaceAll('=', '')}';

  Future<Map<String, dynamic>> _send(String method, String path,
      {Map<String, dynamic>? body,
      String lost = '連線中斷，結果不明。請重新整理確認後再操作。',
      Map<int, String> messages = const {}}) async {
    final ApiResponse response;
    try {
      response =
          await session.authorized(method, '/officer/events$path', body: body);
    } on NetworkException {
      throw EventActionException(lost, unknownOutcome: true);
    }
    if (response.status == 204) return const {};
    final payload = response.body;
    if ((response.status == 200 || response.status == 201) && payload != null) {
      return payload;
    }
    final message = messages[response.status];
    throw message == null ? _failure(response) : EventActionException(message);
  }

  static EventActionException _failure(ApiResponse response) {
    final error = response.body?['error'];
    final code = error is Map ? error['code'] : null;
    return EventActionException(switch ((response.status, code)) {
      (403, _) => '只有幹部可以管理活動',
      (409, _) => '活動已被更新或狀態不允許，請重新整理後再試',
      (422, _) => '內容不正確，請檢查標題、時間與邀請對象',
      _ => '暫時無法完成，請稍後再試',
    });
  }

  ManagedEvent _event(Map<String, dynamic> body) =>
      ManagedEvent.fromJson((body['event'] as Map).cast<String, dynamic>());

  @override
  Future<List<ManagedEvent>> list() async {
    final body = await _send('GET', '');
    return [
      for (final item in body['events'] as List)
        ManagedEvent.fromJson((item as Map).cast<String, dynamic>()),
    ];
  }

  @override
  Future<ManagedEvent> get(String eventId) async =>
      _event(await _send('GET', '/$eventId'));

  @override
  Future<ManagedEvent> create(EventDraft draft) async =>
      _event(await _send('POST', '', body: draft.toJson()));

  @override
  Future<ManagedEvent> update(ManagedEvent event, EventDraft draft) async =>
      _event(await _send('PUT', '/${event.id}', body: {
        ...draft.toJson(),
        'expected_version': event.version,
        'request_id': newRequestId(),
      }));

  @override
  Future<ManagedEvent> publish(String eventId) async =>
      _event(await _send('POST', '/$eventId/publish',
          body: {'request_id': newRequestId()}));

  @override
  Future<ManagedEvent> cancel(String eventId,
          {required String requestId, List<String> gameIds = const []}) async =>
      _event(await _send('POST', '/$eventId/cancel', body: {
        'request_id': requestId,
        // Older servers refuse a field they do not know.
        if (gameIds.isNotEmpty) 'cancel_game_ids': gameIds,
      }, messages: {
        if (gameIds.isNotEmpty) 409: '活動或比賽的狀態變了，這次都沒有取消。請確認後再選一次。',
      }));

  @override
  Future<void> deleteDraft(String eventId) => _send('DELETE', '/$eventId',
          lost: '連線中斷，不確定有沒有刪除。請直接再試一次。',
          messages: const {
            // 404 or 405: the server is older than this App.
            404: '刪除草稿暫時無法使用，請稍後再試',
            405: '刪除草稿暫時無法使用，請稍後再試',
            409: '沒辦法刪除：活動已經發布，或在 Portal 調整過邀請名單',
          });

  @override
  Future<ManagedEvent> addActivity(String eventId, ActivityDraft draft) async =>
      _event(await _send('POST', '/$eventId/activities',
          body: {...draft.toJson(), 'request_id': newRequestId()}));

  @override
  Future<List<Game>> games() async {
    try {
      return await loadGames();
    } on NetworkException {
      throw const EventActionException('目前連不上，請檢查網路後重試');
    } on ApiError {
      throw const EventActionException('暫時讀不到賽程，請稍後再試');
    }
  }

  @override
  Future<ManagedEvent> addGame(String eventId, String gameId) async =>
      _event(await _send('POST', '/$eventId/games',
          body: {
            'game_id': gameId,
            'request_id': newRequestId(),
          },
          lost: '連線中斷，不確定有沒有加入。請直接再試一次，不會重複加入。',
          messages: const {
            // 404: the server is older than this App.
            404: '加入比賽暫時無法使用，請稍後再試',
            409: '沒辦法加入：比賽可能已開打或取消，或活動已取消',
          }));

  @override
  Future<ManagedEvent> updateActivity(
          String eventId, String activityId, ActivityDraft draft) async =>
      _event(await _send('PUT', '/$eventId/activities/$activityId',
          body: {...draft.toJson(), 'request_id': newRequestId()}));

  @override
  Future<ManagedEvent> changeActivity(
          String eventId, String activityId, String action) async =>
      _event(await _send('POST', '/$eventId/activities/$activityId/action',
          body: {'action': action, 'request_id': newRequestId()}));

  @override
  Future<EventNotificationPreview> previewNotification(String eventId) async {
    final body = await _send('POST', '/$eventId/notification/preview');
    return EventNotificationPreview(
      type: body['notification_type'] as String,
      recipientCount: body['recipient_count'] as int,
      revision: body['revision'] as String,
      confirmationText: body['confirmation_text'] as String,
    );
  }

  @override
  Future<int> sendNotification(String eventId, EventNotificationPreview preview,
      String requestId) async {
    // The server still checks the typed confirmation; the App supplies the
    // previewed text after the officer's second tap.
    final body = await _send('POST', '/$eventId/notification', body: {
      'notification_type': preview.type,
      'preview_revision': preview.revision,
      'typed_confirmation': preview.confirmationText,
      'request_id': requestId,
    });
    return body['recipient_count'] as int;
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

String formatEventTime(DateTime value) {
  final local = value.toLocal();
  return '${local.month}/${local.day} ${_two(local.hour)}:${_two(local.minute)}';
}

String _range(DateTime start, DateTime? end) => end == null
    ? formatEventTime(start)
    : '${formatEventTime(start)} – ${formatEventTime(end)}';

AppStatusTone _statusTone(String status) => switch (status) {
      'published' => AppStatusTone.success,
      'cancelled' => AppStatusTone.danger,
      _ => AppStatusTone.warning,
    };

void _toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

/// A button that needs two taps: the first arms it, the second acts.
class TwoStepButton extends StatefulWidget {
  const TwoStepButton({
    super.key,
    required this.label,
    required this.confirmLabel,
    required this.onConfirmed,
    this.danger = false,
    this.enabled = true,
  });

  final String label, confirmLabel;
  final Future<void> Function() onConfirmed;
  final bool danger, enabled;

  @override
  State<TwoStepButton> createState() => _TwoStepButtonState();
}

class _TwoStepButtonState extends State<TwoStepButton> {
  var _armed = false;
  var _busy = false;

  Future<void> _tap() async {
    if (!_armed) {
      setState(() => _armed = true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onConfirmed();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _armed = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.appTokens;
    final onTap = widget.enabled && !_busy ? _tap : null;
    final child = _busy
        ? const SizedBox.square(
            dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.4))
        : Text(_armed ? widget.confirmLabel : widget.label);
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
      backgroundColor: _armed
          ? WidgetStatePropertyAll(
              widget.danger ? tokens.danger : scheme.primary)
          : null,
      foregroundColor: _armed
          ? WidgetStatePropertyAll(
              widget.danger ? Colors.white : scheme.onPrimary)
          : null,
    );
    return Row(children: [
      Expanded(
        child: _armed
            ? FilledButton(onPressed: onTap, style: style, child: child)
            : OutlinedButton(onPressed: onTap, style: style, child: child),
      ),
      if (_armed && !_busy) ...[
        const SizedBox(width: 8),
        TextButton(
          onPressed: () => setState(() => _armed = false),
          child: const Text('取消'),
        ),
      ],
    ]);
  }
}

class EventManagementPage extends StatefulWidget {
  const EventManagementPage({super.key, required this.client});

  final EventManagementClient client;

  @override
  State<EventManagementPage> createState() => _EventManagementPageState();
}

class _EventManagementPageState extends State<EventManagementPage> {
  late Future<List<ManagedEvent>> _events = widget.client.list();

  void _reload() {
    final events = widget.client.list();
    setState(() {
      _events = events;
    });
  }

  Future<void> _open(ManagedEvent event) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          ManagedEventPage(client: widget.client, eventId: event.id),
    ));
    if (mounted) _reload();
  }

  Future<void> _create() async {
    final created = await Navigator.of(context).push<ManagedEvent>(
      MaterialPageRoute(
        builder: (_) => EventEditorPage(client: widget.client),
      ),
    );
    if (!mounted) return;
    _reload();
    if (created != null) await _open(created);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(title: const Text('活動管理'), backgroundColor: tokens.canvas),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('event-create'),
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('新增活動'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _reload(),
        child: FutureBuilder<List<ManagedEvent>>(
          future: _events,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return ListView(children: [
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(children: [
                    Text('${snapshot.error}', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _reload, child: const Text('重試')),
                  ]),
                ),
              ]);
            }
            final events = [...snapshot.data!]..sort((a, b) {
                const order = {'draft': 0, 'published': 1, 'cancelled': 2};
                final byStatus = order[a.status]!.compareTo(order[b.status]!);
                return byStatus != 0
                    ? byStatus
                    : a.startAt.compareTo(b.startAt);
              });
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                const AppPageTitle(
                  title: '球隊活動',
                  subtitle: '先存成草稿，排好行程再發布；發布後可以通知受邀隊友。',
                ),
                const SizedBox(height: 12),
                if (events.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child:
                        Text('還沒有活動，按「新增活動」開始。', textAlign: TextAlign.center),
                  ),
                for (final event in events) ...[
                  AppSurfaceCard(
                    key: ValueKey('managed-${event.id}'),
                    onTap: () => _open(event),
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(event.title,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Text(
                                '${eventTypeLabels[event.type] ?? event.type}・${_range(event.startAt, event.endAt)}・${event.activities.length} 個行程',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: tokens.muted)),
                          ],
                        ),
                      ),
                      AppStatusBadge(
                          label: _statusLabels[event.status] ?? event.status,
                          tone: _statusTone(event.status)),
                    ]),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<DateTime?> pickEventDateTime(
    BuildContext context, DateTime initial) async {
  final day = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(initial.year - 1),
    lastDate: DateTime(initial.year + 3),
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
      context: context, initialTime: TimeOfDay.fromDateTime(initial));
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

class EventTimeField extends StatelessWidget {
  const EventTimeField({
    super.key,
    required this.label,
    required this.value,
    required this.onPick,
    this.onClear,
  });

  final String label;
  final DateTime? value;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(value == null ? '未設定' : formatEventTime(value!)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (value != null && onClear != null)
            IconButton(
                tooltip: '清除',
                onPressed: onClear,
                icon: const Icon(Icons.close)),
          const Icon(Icons.schedule),
        ]),
        onTap: onPick,
      );
}

/// Create a draft, or edit an existing event's basic fields.
class EventEditorPage extends StatefulWidget {
  const EventEditorPage(
      {super.key,
      required this.client,
      this.event,
      this.initial,
      this.note,
      this.mustCover});

  final EventManagementClient client;
  final ManagedEvent? event;

  /// Starting values for a new event; nothing is saved until the officer does.
  final EventDraft? initial;

  /// Shown above the fields, such as what happens after saving.
  final String? note;

  /// The game that goes into this event once it is saved.
  final ({DateTime start, DateTime end})? mustCover;

  @override
  State<EventEditorPage> createState() => _EventEditorPageState();
}

class _EventEditorPageState extends State<EventEditorPage> {
  late final _title =
      TextEditingController(text: widget.event?.title ?? widget.initial?.title);
  late String _type = widget.event?.type ?? widget.initial?.type ?? 'social';
  late DateTime? _start =
      (widget.event?.startAt ?? widget.initial?.startAt)?.toLocal();
  late DateTime? _end =
      (widget.event?.endAt ?? widget.initial?.endAt)?.toLocal();
  late final Set<String> _eligibility =
      {...?widget.event?.eligibility}.isEmpty && widget.event == null
          ? {...?widget.initial?.eligibility, 'team_player'}
          : {...?widget.event?.eligibility};
  var _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _coversGame {
    final game = widget.mustCover;
    return game == null ||
        _start == null ||
        eventCoversGame(_start!, _end, game.start, game.end);
  }

  bool get _valid =>
      _title.text.trim().isNotEmpty &&
      _start != null &&
      _eligibility.isNotEmpty &&
      _coversGame &&
      (_end == null || _end!.isAfter(_start!));

  Future<void> _save() async {
    final draft = EventDraft(
      title: _title.text.trim(),
      type: _type,
      startAt: _start!,
      endAt: _end,
      eligibility: eligibilityLabels.keys
          .where(_eligibility.contains)
          .toList(growable: false),
    );
    setState(() => _busy = true);
    try {
      final saved = widget.event == null
          ? await widget.client.create(draft)
          : await widget.client.update(widget.event!, draft);
      if (mounted) Navigator.of(context).pop(saved);
    } on EventActionException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(context, error.message);
      // A create whose outcome is unknown is never resent automatically;
      // the list is re-read so the officer can see whether it exists.
      if (error.unknownOutcome && widget.event == null) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final creating = widget.event == null;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
          title: Text(creating ? '新增活動' : '編輯活動'),
          backgroundColor: tokens.canvas),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.note case final note?) ...[
            AppNoticePanel(
                key: const ValueKey('event-note'),
                title: '比賽會自動排進去',
                message: note),
            const SizedBox(height: 16),
          ],
          TextField(
            key: const ValueKey('event-title'),
            controller: _title,
            maxLength: 200,
            decoration: const InputDecoration(labelText: '活動名稱'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Text('類型', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final entry in eventTypeLabels.entries)
              ChoiceChip(
                key: ValueKey('event-type-${entry.key}'),
                label: Text(entry.value),
                selected: _type == entry.key,
                onSelected: (_) => setState(() => _type = entry.key),
              ),
          ]),
          const SizedBox(height: 12),
          EventTimeField(
            key: const ValueKey('event-start'),
            label: '開始時間',
            value: _start,
            onPick: () async {
              final picked = await pickEventDateTime(context,
                  _start ?? DateTime.now().add(const Duration(days: 7)));
              if (picked != null) setState(() => _start = picked);
            },
          ),
          EventTimeField(
            key: const ValueKey('event-end'),
            label: '結束時間（選填）',
            value: _end,
            onPick: () async {
              final picked = await pickEventDateTime(
                  context, _end ?? _start ?? DateTime.now());
              if (picked != null) setState(() => _end = picked);
            },
            onClear: () => setState(() => _end = null),
          ),
          if (_start != null && _end != null && !_end!.isAfter(_start!))
            Text('結束時間要晚於開始時間',
                style: TextStyle(color: tokens.danger, fontSize: 13))
          else if (!_coversGame)
            Text(
                '活動時間要包含整場比賽'
                '（${_range(widget.mustCover!.start, widget.mustCover!.end)}），'
                '才能把比賽排進去。',
                key: const ValueKey('event-game-outside'),
                style: TextStyle(color: tokens.danger, fontSize: 13)),
          const SizedBox(height: 12),
          Text('邀請對象', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final entry in eligibilityLabels.entries)
              FilterChip(
                key: ValueKey('event-eligibility-${entry.key}'),
                label: Text(entry.value),
                selected: _eligibility.contains(entry.key),
                onSelected: (selected) => setState(() => selected
                    ? _eligibility.add(entry.key)
                    : _eligibility.remove(entry.key)),
              ),
          ]),
          if (!creating && widget.event!.isPublished)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('已發布的活動：邀請名單在發布時已固定，改邀請對象不會改變名單。',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: tokens.muted)),
            ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('event-save'),
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _valid && !_busy ? _save : null,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.4))
                : Text(creating ? '存成草稿' : '儲存'),
          ),
        ],
      ),
    );
  }
}

class ActivityEditorPage extends StatefulWidget {
  const ActivityEditorPage({
    super.key,
    required this.client,
    required this.event,
    this.activity,
  });

  final EventManagementClient client;
  final ManagedEvent event;
  final ManagedActivity? activity;

  @override
  State<ActivityEditorPage> createState() => _ActivityEditorPageState();
}

class _ActivityEditorPageState extends State<ActivityEditorPage> {
  late final _title = TextEditingController(text: widget.activity?.title);
  late String _type = widget.activity?.type ?? 'gathering';
  late DateTime? _start =
      (widget.activity?.startAt ?? widget.event.startAt).toLocal();
  late DateTime? _end = widget.activity?.endAt?.toLocal();
  var _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _valid =>
      _title.text.trim().isNotEmpty &&
      _start != null &&
      (_end == null || _end!.isAfter(_start!));

  Future<void> _save() async {
    final draft = ActivityDraft(
        title: _title.text.trim(), type: _type, startAt: _start!, endAt: _end);
    setState(() => _busy = true);
    try {
      final saved = widget.activity == null
          ? await widget.client.addActivity(widget.event.id, draft)
          : await widget.client
              .updateActivity(widget.event.id, widget.activity!.id, draft);
      if (mounted) Navigator.of(context).pop(saved);
    } on EventActionException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(context, error.message);
      if (error.unknownOutcome) Navigator.of(context).pop();
    }
  }

  Future<void> _pickGame() async {
    final saved = await Navigator.of(context).push<ManagedEvent>(
      MaterialPageRoute(
        builder: (_) =>
            EventGamePickerPage(client: widget.client, event: widget.event),
      ),
    );
    if (saved != null && mounted) Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final creating = widget.activity == null;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
          title: Text(creating ? '新增行程' : '編輯行程'),
          backgroundColor: tokens.canvas),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (creating) ...[
            AppSurfaceCard(
              child: ListTile(
                key: const ValueKey('activity-add-game'),
                leading: const Icon(Icons.sports_baseball_outlined),
                title: const Text('加入比賽'),
                subtitle: const Text('從賽程挑友誼賽或聯盟比賽，時間會跟著比賽'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy ? null : _pickGame,
              ),
            ),
            const SizedBox(height: 20),
            Text('或新增其他行程', style: textTheme.labelLarge),
            const SizedBox(height: 8),
          ],
          TextField(
            key: const ValueKey('activity-title'),
            controller: _title,
            maxLength: 200,
            decoration: const InputDecoration(labelText: '行程名稱'),
            onChanged: (_) => setState(() {}),
          ),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final entry in activityTypeLabels.entries)
              // A new game comes from the schedule, so replies stay in one
              // place.
              if (!creating || entry.key != 'game')
                ChoiceChip(
                  key: ValueKey('activity-type-${entry.key}'),
                  label: Text(entry.value),
                  selected: _type == entry.key,
                  onSelected: (_) => setState(() => _type = entry.key),
                ),
          ]),
          const SizedBox(height: 12),
          EventTimeField(
            key: const ValueKey('activity-start'),
            label: '開始時間',
            value: _start,
            onPick: () async {
              final picked =
                  await pickEventDateTime(context, _start ?? DateTime.now());
              if (picked != null) setState(() => _start = picked);
            },
          ),
          EventTimeField(
            key: const ValueKey('activity-end'),
            label: '結束時間（選填）',
            value: _end,
            onPick: () async {
              final picked = await pickEventDateTime(
                  context, _end ?? _start ?? DateTime.now());
              if (picked != null) setState(() => _end = picked);
            },
            onClear: () => setState(() => _end = null),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('activity-save'),
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _valid && !_busy ? _save : null,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.4))
                : const Text('儲存行程'),
          ),
        ],
      ),
    );
  }
}

/// Chooses a game from the schedule and puts it into [event].
class EventGamePickerPage extends StatefulWidget {
  const EventGamePickerPage(
      {super.key, required this.client, required this.event});

  final EventManagementClient client;
  final ManagedEvent event;

  @override
  State<EventGamePickerPage> createState() => _EventGamePickerPageState();
}

class _EventGamePickerPageState extends State<EventGamePickerPage> {
  late Future<List<Game>> _games = widget.client.games();
  String? _adding;

  Future<void> _add(Game game) async {
    setState(() => _adding = game.id);
    try {
      final saved = await widget.client.addGame(widget.event.id, game.id);
      if (!mounted) return;
      _toast(context, '已加入比賽');
      Navigator.of(context).pop(saved);
    } on EventActionException catch (error) {
      if (mounted) _toast(context, error.message);
    } finally {
      if (mounted) setState(() => _adding = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(title: const Text('加入比賽'), backgroundColor: tokens.canvas),
      body: FutureBuilder<List<Game>>(
        future: _games,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(snapshot.error is EventActionException
                    ? '${snapshot.error}'
                    : '暫時無法完成，請稍後再試'),
                const SizedBox(height: 12),
                OutlinedButton(
                    onPressed: () => setState(() {
                          _games = widget.client.games();
                        }),
                    child: const Text('重試')),
              ]),
            );
          }
          final now = DateTime.now();
          final event = widget.event;
          final upcoming = [
            for (final game in snapshot.data!)
              if (game.startAt.isAfter(now) && !event.hasGame(game.id)) game
          ];
          final games = [
            for (final game in upcoming)
              if (eventCoversGame(
                  event.startAt,
                  event.endAt,
                  game.startAt,
                  game.startAt
                      .add(Duration(minutes: game.durationMinutes ?? 0))))
                game
          ]..sort((a, b) => a.startAt.compareTo(b.startAt));
          final range = event.endAt == null
              ? '${formatEventTime(event.startAt)} 起，限當天'
              : _range(event.startAt, event.endAt);
          final muted = Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: tokens.muted);
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text(
                '只列出整場都在活動時間內的比賽（$range）。\n'
                '隊友在活動裡回覆，就是回覆比賽本身，不用回兩次。',
                style: muted),
            const SizedBox(height: 12),
            if (games.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                    upcoming.isEmpty
                        ? '賽程上沒有其他還沒開打的比賽。'
                        : '活動時間內沒有可以加入的比賽。\n'
                            '要加入其他時間的比賽，請先回活動頁，按「編輯基本資料」改活動時間。',
                    textAlign: TextAlign.center),
              ),
            for (final game in games) ...[
              AppSurfaceCard(
                child: ListTile(
                  key: ValueKey('event-game-${game.id}'),
                  title: Text(
                      '${game.awayTeam ?? '客隊'} vs ${game.homeTeam ?? '主隊'}'),
                  subtitle: Text([
                    [formatEventTime(game.startAt), game.location?.trim() ?? '']
                        .where((part) => part.isNotEmpty)
                        .join('・'),
                    if (!game.invited) '還沒邀請，邀請發出後隊友才能回覆',
                  ].join('\n')),
                  trailing: _adding == game.id
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.4))
                      : const Icon(Icons.add),
                  onTap: _adding == null ? () => _add(game) : null,
                ),
              ),
              const SizedBox(height: 8),
            ],
          ]);
        },
      ),
    );
  }
}

/// One event: its details, activities, publish/cancel and notification.
class ManagedEventPage extends StatefulWidget {
  const ManagedEventPage(
      {super.key, required this.client, required this.eventId, this.addGameId});

  final EventManagementClient client;
  final String eventId;

  /// A game to put into this just-created event as soon as it opens. When that
  /// fails only this step is repeated, never the event's creation.
  final String? addGameId;

  @override
  State<ManagedEventPage> createState() => _ManagedEventPageState();
}

class _ManagedEventPageState extends State<ManagedEventPage> {
  ManagedEvent? _event;
  Object? _loadError;
  var _working = false;
  EventNotificationPreview? _preview;
  String? _notifyRequestId;
  String? _notified;
  late String? _pendingGameId = widget.addGameId;
  String? _pendingGameError;
  // Friendlies the officer ticked to cancel together with the event.
  final _cancelGames = <String>{};
  // Kept while the outcome is unknown, so a retry never counts as another.
  String? _cancelRequestId;

  @override
  void initState() {
    super.initState();
    _pendingGameId == null ? _load() : _addPendingGame();
  }

  Future<void> _addPendingGame() async {
    setState(() {
      _working = true;
      _pendingGameError = null;
    });
    if (_event == null) await _load();
    if (_event != null) {
      try {
        final event =
            await widget.client.addGame(widget.eventId, _pendingGameId!);
        if (!mounted) return;
        setState(() {
          _event = event;
          _pendingGameId = null;
        });
      } on Object catch (error) {
        if (!mounted) return;
        setState(() => _pendingGameError =
            error is EventActionException ? error.message : '暫時無法完成，請稍後再試');
      }
    }
    if (mounted) setState(() => _working = false);
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final event = await widget.client.get(widget.eventId);
      if (mounted) setState(() => _event = event);
    } on Object catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  /// Run one change; on any failure re-read the event so the screen shows
  /// what the server actually has.
  Future<void> _run(Future<ManagedEvent> Function() change,
      {String? done}) async {
    setState(() => _working = true);
    try {
      final event = await change();
      if (!mounted) return;
      setState(() {
        _event = event;
        _preview = null;
        _notifyRequestId = null;
        _notified = null;
      });
      if (done != null) _toast(context, done);
    } on EventActionException catch (error) {
      if (!mounted) return;
      _toast(context, error.message);
      await _load();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteDraft() async {
    setState(() => _working = true);
    try {
      await widget.client.deleteDraft(widget.eventId);
      if (!mounted) return;
      _toast(context, '草稿已刪除');
      Navigator.of(context).pop();
    } on EventActionException catch (error) {
      if (!mounted) return;
      _toast(context, error.message);
      // It may be gone already, so an unclear outcome is not read again.
      if (!error.unknownOutcome) await _load();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _cancel(ManagedEvent event) async {
    final games = [
      for (final activity in event.activities)
        if (activity.cancellableFriendly &&
            _cancelGames.contains(activity.linkedGameId))
          activity.linkedGameId!,
    ];
    final requestId = _cancelRequestId ??= widget.client.newRequestId();
    await _run(() async {
      try {
        return await widget.client
            .cancel(event.id, requestId: requestId, gameIds: games);
      } on EventActionException catch (error) {
        if (!error.unknownOutcome) {
          _cancelRequestId = null;
          _cancelGames.clear();
        }
        rethrow;
      }
    }, done: games.isEmpty ? '活動已取消' : '活動和 ${games.length} 場友誼賽已取消');
  }

  Widget _cancelSection(ManagedEvent event, TextStyle? muted) {
    final friendlies = [
      for (final activity in event.activities)
        if (activity.linkedGameId != null && activity.cancellableFriendly)
          activity,
    ];
    final chosen = friendlies
        .where((game) => _cancelGames.contains(game.linkedGameId))
        .length;
    final hasGames =
        event.activities.any((activity) => activity.linkedGameId != null);
    final now = DateTime.now();
    return _section('取消活動', [
      Text(
          '取消後無法復原，活動與行程只剩查看。'
          '${hasGames && friendlies.isEmpty ? '活動裡的比賽不會取消。' : ''}',
          style: muted),
      if (friendlies.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text('要一併取消友誼賽嗎？', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 2),
        Text('沒勾的比賽照常進行。勾選後，收過邀請的隊友會在每天 16:30 的通知收到比賽取消。', style: muted),
        for (final game in friendlies)
          CheckboxListTile(
            key: ValueKey('cancel-game-${game.linkedGameId}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _cancelGames.contains(game.linkedGameId),
            onChanged: _working
                ? null
                : (value) => setState(() {
                      _cancelRequestId = null;
                      value == true
                          ? _cancelGames.add(game.linkedGameId!)
                          : _cancelGames.remove(game.linkedGameId);
                    }),
            title: Text(game.title),
            subtitle: Text(formatEventTime(game.startAt) +
                (cancelledWithoutNotice(game.startAt, now)
                    ? '\n下次通知前就開打了，取消的話請自己告訴大家'
                    : '')),
          ),
      ],
      const SizedBox(height: 10),
      KeyedSubtree(
        key: const ValueKey('managed-event-cancel'),
        // Another choice of games asks for both taps again.
        child: TwoStepButton(
          key: ValueKey((_cancelGames.toList()..sort()).join(',')),
          label: chosen == 0 ? '取消這個活動' : '取消活動和 $chosen 場友誼賽',
          confirmLabel: chosen == 0 ? '再次確認，取消活動' : '再次確認，一併取消 $chosen 場友誼賽',
          danger: true,
          enabled: !_working,
          onConfirmed: () => _cancel(event),
        ),
      ),
    ]);
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<ManagedEvent>(
      MaterialPageRoute(
          builder: (_) =>
              EventEditorPage(client: widget.client, event: _event)),
    );
    if (!mounted) return;
    if (saved != null) {
      setState(() {
        _event = saved;
        _preview = null;
        _notified = null;
      });
    } else {
      await _load();
    }
  }

  Future<void> _editActivity([ManagedActivity? activity]) async {
    final saved = await Navigator.of(context).push<ManagedEvent>(
      MaterialPageRoute(
        builder: (_) => ActivityEditorPage(
            client: widget.client, event: _event!, activity: activity),
      ),
    );
    if (!mounted) return;
    if (saved != null) {
      setState(() {
        _event = saved;
        _preview = null;
        _notified = null;
      });
    } else {
      await _load();
    }
  }

  Future<void> _loadPreview() async {
    setState(() => _working = true);
    try {
      final preview = await widget.client.previewNotification(widget.eventId);
      if (mounted) {
        setState(() {
          _preview = preview;
          _notifyRequestId = widget.client.newRequestId();
          _notified = null;
        });
      }
    } on EventActionException catch (error) {
      if (mounted) _toast(context, error.message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _sendNotification() async {
    final preview = _preview!;
    try {
      // The same request id is reused on a retry, so the server never
      // sends the notification twice.
      final count = await widget.client
          .sendNotification(widget.eventId, preview, _notifyRequestId!);
      if (mounted) {
        setState(() {
          _preview = null;
          _notifyRequestId = null;
          _notified = '已通知 $count 位隊友';
        });
      }
    } on EventActionException catch (error) {
      if (mounted) _toast(context, error.message);
    }
  }

  Widget _section(String title, List<Widget> children) => AppSurfaceCard(
        padding: const EdgeInsets.all(16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ...children,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final event = _event;
    final muted =
        Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.muted);
    Widget body;
    if (event == null) {
      body = Center(
        child: _loadError == null
            ? const CircularProgressIndicator()
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Text('$_loadError'),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _load, child: const Text('重試')),
              ]),
      );
    } else {
      final editable = !event.isCancelled && !_working;
      final gameMissing =
          _pendingGameId != null && !event.hasGame(_pendingGameId!);
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (gameMissing && _pendingGameError != null) ...[
            _section('比賽還沒加進活動', [
              Text('活動已經建好了，不用重建。$_pendingGameError',
                  key: const ValueKey('managed-event-game-error')),
              const SizedBox(height: 10),
              FilledButton(
                key: const ValueKey('managed-event-game-retry'),
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                onPressed: _working ? null : _addPendingGame,
                child: const Text('再加一次'),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          _section(event.title, [
            Row(children: [
              AppStatusBadge(
                  key: const ValueKey('managed-event-status'),
                  label: _statusLabels[event.status] ?? event.status,
                  tone: _statusTone(event.status)),
              const SizedBox(width: 8),
              Text(eventTypeLabels[event.type] ?? event.type),
            ]),
            const SizedBox(height: 6),
            Text(_range(event.startAt, event.endAt)),
            Text(
                '邀請：${event.eligibility.map((e) => eligibilityLabels[e] ?? e).join('、')}',
                style: muted),
            if (editable)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('managed-event-edit'),
                  onPressed: _edit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('編輯基本資料'),
                ),
              ),
          ]),
          const SizedBox(height: 12),
          _section('行程', [
            if (gameMissing && _pendingGameError == null)
              Text('正在加入比賽…', style: muted)
            else if (event.activities.isEmpty)
              Text('這個活動沒有分行程。', style: muted),
            for (final (index, activity) in event.activities.indexed)
              ListTile(
                key: ValueKey('managed-${activity.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(activity.title),
                subtitle: Text(
                    '${activityTypeLabels[activity.type] ?? activity.type}・${_range(activity.startAt, activity.endAt)}'
                    '${activity.linkedGameId == null ? '' : '\n時間和回覆跟著比賽'}'),
                onTap: editable && activity.linkedGameId == null
                    ? () => _editActivity(activity)
                    : null,
                trailing: editable
                    ? PopupMenuButton<String>(
                        key: ValueKey('managed-${activity.id}-menu'),
                        onSelected: (action) => _run(
                            () => widget.client
                                .changeActivity(event.id, activity.id, action),
                            done: action != 'delete'
                                ? null
                                : activity.linkedGameId == null
                                    ? '已刪除行程'
                                    : '已移出活動，比賽照常進行'),
                        itemBuilder: (_) => [
                          if (index > 0)
                            const PopupMenuItem(value: 'up', child: Text('上移')),
                          if (index < event.activities.length - 1)
                            const PopupMenuItem(
                                value: 'down', child: Text('下移')),
                          PopupMenuItem(
                              value: 'delete',
                              child: Text(activity.linkedGameId == null
                                  ? '刪除'
                                  : '移出活動')),
                        ],
                      )
                    : null,
              ),
            if (editable)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('managed-activity-add'),
                  onPressed: () => _editActivity(),
                  icon: const Icon(Icons.add),
                  label: const Text('新增行程'),
                ),
              ),
          ]),
          const SizedBox(height: 12),
          if (event.isDraft)
            _section('發布', [
              Text('發布後邀請名單會固定下來，隊友才看得到這個活動。發布本身不會通知，發布後可以再通知隊友。',
                  style: muted),
              const SizedBox(height: 10),
              TwoStepButton(
                key: const ValueKey('managed-event-publish'),
                label: '發布活動',
                confirmLabel: '再次確認，發布',
                enabled: !_working,
                onConfirmed: () =>
                    _run(() => widget.client.publish(event.id), done: '活動已發布'),
              ),
            ]),
          if (event.isDraft) ...[
            const SizedBox(height: 12),
            _section('刪除草稿', [
              Text(
                  '刪除後無法復原。隊友還沒看過這個活動，不會收到通知。'
                  '${event.activities.any((activity) => activity.linkedGameId != null) ? '裡面的比賽照常進行。' : ''}',
                  style: muted),
              const SizedBox(height: 10),
              TwoStepButton(
                key: const ValueKey('managed-event-delete'),
                label: '刪除這個草稿',
                confirmLabel: '再次確認，刪除草稿',
                danger: true,
                enabled: !_working,
                onConfirmed: _deleteDraft,
              ),
            ]),
          ],
          if (!event.isDraft)
            _section('通知隊友', [
              Text(
                  event.isCancelled
                      ? '通知受邀隊友這個活動已取消。'
                      : '通知受邀隊友活動已發布，或內容有更新。通知會出現在隊友 App 的「通知」裡。',
                  style: muted),
              const SizedBox(height: 10),
              if (_notified != null)
                AppStatusBadge(
                    key: const ValueKey('managed-event-notified'),
                    label: _notified!,
                    tone: AppStatusTone.success),
              if (_preview == null && _notified == null)
                OutlinedButton(
                  key: const ValueKey('managed-event-notify-preview'),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: _working ? null : _loadPreview,
                  child: const Text('預覽通知'),
                ),
              if (_preview case final preview?) ...[
                Text(
                    '「${_notificationLabels[preview.type] ?? preview.type}」將通知 ${preview.recipientCount} 人',
                    key: const ValueKey('managed-event-notify-count')),
                const SizedBox(height: 10),
                TwoStepButton(
                  key: const ValueKey('managed-event-notify'),
                  label: '通知 ${preview.recipientCount} 位隊友',
                  confirmLabel: '再次確認，送出通知',
                  onConfirmed: _sendNotification,
                ),
              ],
            ]),
          if (event.isPublished) ...[
            const SizedBox(height: 12),
            _cancelSection(event, muted),
          ],
        ],
      );
    }
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(title: const Text('活動'), backgroundColor: tokens.canvas),
      body: body,
    );
  }
}
