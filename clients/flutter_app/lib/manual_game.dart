import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'event_management.dart';
import 'integration.dart';

/// Officers add a game the league site does not list. The server keeps the
/// league sync away from it and sends the invitations by itself.

enum ManualGameKind {
  friendly('friendly', '友誼賽', '不在聯盟賽程上，賽程同步不會動它。'),
  leagueExtra(
      'league_extra',
      '聯盟臨時賽',
      '聯盟已經說要打，但官網還沒登。官網登了同一天、同對手的比賽，'
          '會自動併成一場，大家的回覆會留著。');

  const ManualGameKind(this.wire, this.label, this.description);
  final String wire, label, description;
}

class ManualGameDraft {
  const ManualGameDraft({
    required this.kind,
    required this.opponent,
    required this.home,
    required this.startAt,
    required this.durationMinutes,
    required this.location,
  });

  final ManualGameKind kind;
  final String opponent, location;

  /// The home team fields first.
  final bool home;
  final DateTime startAt;
  final int durationMinutes;

  DateTime get endAt => startAt.add(Duration(minutes: durationMinutes));

  Map<String, dynamic> toJson() => {
        'kind': kind.wire,
        'opponent': opponent,
        'side': home ? 'home' : 'away',
        'start_at': startAt.toUtc().toIso8601String(),
        'duration_minutes': durationMinutes,
        'location': location,
      };
}

class ManualGameOptions {
  const ManualGameOptions({required this.opponents, required this.locations});
  final List<String> opponents, locations;
}

class ManualGameException implements Exception {
  const ManualGameException(this.message, {this.unknownOutcome = false});
  final String message;

  /// The game may or may not have been added (no clear answer arrived).
  final bool unknownOutcome;
  @override
  String toString() => message;
}

abstract interface class ManualGameClient {
  Future<ManualGameOptions> options();

  /// Returns the game's id. Retrying with the same [key] never adds a second
  /// game.
  Future<String> create(ManualGameDraft draft, String key);
  String newKey();
}

class SessionManualGameClient implements ManualGameClient {
  SessionManualGameClient(this.session, {Random? random})
      : _random = random ?? Random.secure();
  final SessionController session;
  final Random _random;

  @override
  String newKey() =>
      'app-${base64Url.encode(List.generate(18, (_) => _random.nextInt(256))).replaceAll('=', '')}';

  static ManualGameException _failure(ApiResponse response) {
    final error = response.body?['error'];
    final code = error is Map ? error['code'] : null;
    return switch ((response.status, code)) {
      (403, _) => const ManualGameException('只有幹部可以新增比賽'),
      // 404: the server is older than this App.
      (404 || 503, _) => const ManualGameException('新增比賽暫時無法使用，請稍後再試'),
      (409, 'state_conflict') =>
        const ManualGameException('這個時間已經有一場比賽了，請先看一下賽程。'),
      (422, _) => const ManualGameException('內容不正確，請檢查對手、時間和場地'),
      (>= 500, _) => _unknown,
      _ => const ManualGameException('暫時無法完成，請稍後再試'),
    };
  }

  static const _unknown = ManualGameException('連線中斷，不確定有沒有建立成功。請直接再試一次，不會重複建立。',
      unknownOutcome: true);

  @override
  Future<ManualGameOptions> options() async {
    final ApiResponse response;
    try {
      response = await session.authorized('GET', '/officer/games/options');
    } on NetworkException {
      throw const ManualGameException('目前連不上，請檢查網路後重試');
    }
    final body = response.body;
    if (response.status != 200 || body == null) throw _failure(response);
    return ManualGameOptions(
      opponents: (body['opponents'] as List).cast<String>(),
      locations: (body['locations'] as List).cast<String>(),
    );
  }

  @override
  Future<String> create(ManualGameDraft draft, String key) async {
    final ApiResponse response;
    try {
      response = await session.authorized('POST', '/officer/games',
          body: draft.toJson(), headers: {'Idempotency-Key': key});
    } on NetworkException {
      throw _unknown;
    }
    if (response.status != 200 && response.status != 201) {
      throw _failure(response);
    }
    return (response.body!['game'] as Map)['id'] as String;
  }
}

DateTime _taipeiDay(DateTime value) {
  final taipei = value.toUtc().add(const Duration(hours: 8));
  return DateTime.utc(taipei.year, taipei.month, taipei.day);
}

/// Invitations go out by themselves from today through the tenth day after.
String invitationNote(DateTime startAt, DateTime now) =>
    _taipeiDay(startAt).difference(_taipeiDay(now)).inDays <= 10
        ? '建立後，系統會在下次發送邀請時，自動用 LINE 和 App 邀請大家。請先確認時間和場地。'
        : '開賽前 10 天內，系統會自動用 LINE 和 App 邀請大家。';

class ManualGamePage extends StatefulWidget {
  const ManualGamePage({
    super.key,
    required this.client,
    this.eventManagement,
    this.onCreated,
    this.clock = DateTime.now,
  });

  final ManualGameClient client;

  /// Lets a friendly continue into an event that holds it and the meal.
  final EventManagementClient? eventManagement;

  /// The game now exists; the calendar should be read again.
  final VoidCallback? onCreated;
  final DateTime Function() clock;

  @override
  State<ManualGamePage> createState() => _ManualGamePageState();
}

class _ManualGamePageState extends State<ManualGamePage> {
  late Future<ManualGameOptions> _options = widget.client.options();
  final _friendlyOpponent = TextEditingController();
  final _location = TextEditingController();
  var _kind = ManualGameKind.friendly;
  String? _leagueOpponent;
  bool? _home;
  DateTime? _start;
  var _duration = 150;

  // A retry of the same content reuses its key.
  String? _key, _keyContent;
  // While the outcome is unknown only the same content may be sent again.
  var _locked = false;
  ManualGameDraft? _created;
  String? _createdId;

  @override
  void dispose() {
    _friendlyOpponent.dispose();
    _location.dispose();
    super.dispose();
  }

  ManualGameDraft? get _draft {
    final opponent = _kind == ManualGameKind.friendly
        ? _friendlyOpponent.text.trim()
        : _leagueOpponent;
    final location = _location.text.trim();
    final start = _start;
    if (opponent == null ||
        opponent.isEmpty ||
        location.isEmpty ||
        _home == null ||
        start == null ||
        _startProblem != null) {
      return null;
    }
    return ManualGameDraft(
        kind: _kind,
        opponent: opponent,
        home: _home!,
        startAt: start,
        durationMinutes: _duration,
        location: location);
  }

  String? get _startProblem {
    final start = _start;
    final now = widget.clock();
    if (start == null) return null;
    if (!start.isAfter(now)) return '開始時間已經過了';
    if (start.isAfter(now.add(const Duration(days: 365)))) {
      return '只能新增一年內的比賽';
    }
    return null;
  }

  Future<void> _save(ManualGameDraft draft) async {
    final content = jsonEncode(draft.toJson());
    if (_keyContent != content) {
      _key = widget.client.newKey();
      _keyContent = content;
    }
    FocusScope.of(context).unfocus();
    try {
      final id = await widget.client.create(draft, _key!);
      if (!mounted) return;
      setState(() {
        _created = draft;
        _createdId = id;
      });
      widget.onCreated?.call();
    } on Object catch (error) {
      if (!mounted) return;
      final failure = error is ManualGameException
          ? error
          : const ManualGameException('暫時無法完成，請稍後再試');
      setState(() => _locked = failure.unknownOutcome);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  Future<void> _continueToEvent(ManualGameDraft game) async {
    final events = widget.eventManagement!;
    final saved = await Navigator.of(context).push<ManagedEvent>(
      MaterialPageRoute(
        builder: (_) => EventEditorPage(
          client: events,
          initial: EventDraft(
            title: '友誼賽 vs ${game.opponent}',
            type: 'game',
            startAt: game.startAt,
            endAt: game.endAt,
            eligibility: const ['team_player'],
          ),
          mustCover: (start: game.startAt, end: game.endAt),
          note: '存成草稿後，這場比賽就是第一個行程，接著再加聚餐等行程。'
              '賽後還有行程的話，請把結束時間改晚。',
        ),
      ),
    );
    if (saved == null || !mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => ManagedEventPage(
          client: events, eventId: saved.id, addGameId: _createdId),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final created = _created;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(title: const Text('新增比賽'), backgroundColor: tokens.canvas),
      body: created != null
          ? _done(created)
          : FutureBuilder<ManualGameOptions>(
              future: _options,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(
                          snapshot.error is ManualGameException
                              ? '${snapshot.error}'
                              : '暫時無法完成，請稍後再試',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton(
                          onPressed: () => setState(() {
                                _options = widget.client.options();
                              }),
                          child: const Text('重試')),
                    ]),
                  );
                }
                return _form(snapshot.data!);
              },
            ),
    );
  }

  Widget _form(ManualGameOptions options) {
    final tokens = context.appTokens;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: tokens.muted);
    final draft = _draft;
    final startProblem = _startProblem;
    Widget label(String value) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text(value, style: text.labelLarge),
        );
    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('類型', style: text.labelLarge),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          for (final kind in ManualGameKind.values)
            ChoiceChip(
              key: ValueKey('game-kind-${kind.wire}'),
              label: Text(kind.label),
              selected: _kind == kind,
              onSelected: (_) => setState(() => _kind = kind),
            ),
        ]),
        const SizedBox(height: 6),
        Text(_kind.description, style: muted),
        if (_kind == ManualGameKind.friendly &&
            widget.eventManagement != null) ...[
          const SizedBox(height: 6),
          Text('當天只有比賽，還是還有聚餐或其他行程？有的話，建好比賽後可以接著建活動。', style: muted),
        ],
        const SizedBox(height: 12),
        if (_kind == ManualGameKind.friendly)
          TextField(
            key: const ValueKey('game-opponent'),
            controller: _friendlyOpponent,
            maxLength: 50,
            decoration: const InputDecoration(labelText: '對手'),
            onChanged: (_) => setState(() {}),
          )
        else
          DropdownButtonFormField<String>(
            key: const ValueKey('game-league-opponent'),
            initialValue: _leagueOpponent,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '對手'),
            items: [
              for (final name in options.opponents)
                DropdownMenuItem(value: name, child: Text(name)),
            ],
            onChanged: (value) => setState(() => _leagueOpponent = value),
          ),
        label('先攻先守'),
        Wrap(spacing: 8, children: [
          for (final (home, name) in const [
            (false, '先攻（一壘側）'),
            (true, '先守（三壘側）'),
          ])
            ChoiceChip(
              key: ValueKey('game-side-${home ? 'home' : 'away'}'),
              label: Text(name),
              selected: _home == home,
              onSelected: (_) => setState(() => _home = home),
            ),
        ]),
        const SizedBox(height: 8),
        EventTimeField(
          key: const ValueKey('game-start'),
          label: '開始時間',
          value: _start,
          onPick: () async {
            final now = widget.clock();
            final picked = await pickEventDateTime(context,
                _start ?? DateTime(now.year, now.month, now.day + 7, 9));
            if (picked != null) setState(() => _start = picked);
          },
        ),
        if (startProblem != null)
          Text(startProblem,
              style: TextStyle(color: tokens.danger, fontSize: 13)),
        label('比賽長度'),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final (minutes, name) in const [
            (120, '2 小時'),
            (150, '2.5 小時'),
            (180, '3 小時'),
            (240, '4 小時'),
          ])
            ChoiceChip(
              key: ValueKey('game-duration-$minutes'),
              label: Text(name),
              selected: _duration == minutes,
              onSelected: (_) => setState(() => _duration = minutes),
            ),
        ]),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('game-location'),
          controller: _location,
          maxLength: 100,
          decoration: const InputDecoration(labelText: '場地'),
          onChanged: (_) => setState(() {}),
        ),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final name in options.locations)
            ActionChip(
              label: Text(name),
              onPressed: () => setState(() => _location.text = name),
            ),
        ]),
      ],
    );
    return ListView(padding: const EdgeInsets.all(16), children: [
      IgnorePointer(
        ignoring: _locked,
        child: Opacity(opacity: _locked ? .5 : 1, child: fields),
      ),
      const SizedBox(height: 20),
      if (_start != null && startProblem == null) ...[
        Text(invitationNote(_start!, widget.clock()),
            key: const ValueKey('game-invitation-note')),
        const SizedBox(height: 6),
      ],
      Text('建立後不能直接改時間。要改的話，請到 Portal 取消這場再重建，大家要重新回覆。', style: muted),
      const SizedBox(height: 12),
      KeyedSubtree(
        key: const ValueKey('game-save'),
        // Editing anything after the first tap asks for both taps again.
        child: TwoStepButton(
          key: ValueKey(draft == null ? '' : jsonEncode(draft.toJson())),
          label: '建立比賽',
          confirmLabel: '確定建立',
          enabled: draft != null,
          onConfirmed: () => _save(draft!),
        ),
      ),
    ]);
  }

  Widget _done(ManualGameDraft game) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: context.appTokens.muted);
    final askEvent =
        game.kind == ManualGameKind.friendly && widget.eventManagement != null;
    const tall = Size.fromHeight(48);
    return ListView(padding: const EdgeInsets.all(16), children: [
      AppSurfaceCard(
        key: const ValueKey('game-created'),
        padding: const EdgeInsets.all(16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askEvent ? '比賽建好了。當天還有聚餐或其他行程嗎？' : '比賽建好了',
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
              '${formatEventTime(game.startAt)} vs ${game.opponent} @${game.location}'),
          const SizedBox(height: 4),
          Text('這場會先以灰色出現在行事曆，發出邀請後大家才能回覆。', style: muted),
          if (askEvent) ...[
            const SizedBox(height: 8),
            Text(
                '可以接著建活動，這場比賽會自動排進去，你再加上聚餐等行程。'
                '隊友在活動裡就能回覆這場比賽。',
                style: muted),
          ],
          const SizedBox(height: 16),
          if (askEvent) ...[
            FilledButton(
              key: const ValueKey('game-continue-event'),
              style: FilledButton.styleFrom(minimumSize: tall),
              onPressed: () => _continueToEvent(game),
              child: const Text('接著建活動'),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton(
            key: const ValueKey('game-finish'),
            style: OutlinedButton.styleFrom(minimumSize: tall),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(askEvent ? '只有比賽' : '完成'),
          ),
        ]),
      ),
    ]);
  }
}
