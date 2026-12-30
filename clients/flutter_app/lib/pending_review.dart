import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'integration.dart';

class PendingReviewMessage {
  const PendingReviewMessage(
      this.id, this.sender, this.body, this.createdAt, this.redacted);
  factory PendingReviewMessage.fromJson(Map<String, dynamic> json) =>
      PendingReviewMessage(
        _string(json, 'id'),
        _string(json, 'sender'),
        _string(json, 'body'),
        DateTime.parse(_string(json, 'created_at')).toUtc(),
        json['redacted'] == true,
      );
  final String id, sender, body;
  final DateTime createdAt;
  final bool redacted;
}

class PendingReview {
  const PendingReview(this.messages);
  factory PendingReview.fromJson(Map<String, dynamic> json) {
    if (json['status'] != 'pending' || json['messages'] is! List) {
      throw const ContractException('invalid pending review');
    }
    return PendingReview((json['messages'] as List)
        .map((e) => PendingReviewMessage.fromJson(e as Map<String, dynamic>))
        .toList(growable: false));
  }
  final List<PendingReviewMessage> messages;
}

/// The server allows one applicant message per 24 hours.
class PendingReviewMessageLimited implements Exception {
  const PendingReviewMessageLimited();
}

/// The server no longer accepts this review credential: an officer decided, or
/// it expired. The response does not say which, so neither may the UI.
class PendingReviewEnded implements Exception {
  const PendingReviewEnded();
}

String _string(Map<String, dynamic> value, String key) {
  final item = value[key];
  if (item is! String || item.isEmpty) {
    throw const ContractException('invalid pending review field');
  }
  return item;
}

/// Deliberately independent of [SessionController]. A review credential cannot
/// populate access/refresh storage or call any authenticated API surface.
class PendingReviewClient {
  PendingReviewClient(this.transport, this.credential, this.ids);
  final ApiTransport transport;
  final String credential;
  final SecureIds ids;
  String? _pendingBody;
  String? _pendingKey;
  bool _active = true;
  Map<String, String> get _headers => {'Authorization': 'Bearer $credential'};

  Future<PendingReview> read() async {
    _ensureActive();
    final response =
        await transport.send('GET', '/auth/line/review', headers: _headers);
    _ensureActive();
    if (response.status == 401) throw const PendingReviewEnded();
    if (response.status != 200 || response.body == null) {
      throw const ContractException('pending review unavailable');
    }
    return PendingReview.fromJson(response.body!);
  }

  Future<PendingReview> append(String body) async {
    _ensureActive();
    final normalized = body.trim();
    if (normalized.isEmpty || normalized.length > 1000) {
      throw const ContractException('invalid pending review message');
    }
    if (_pendingBody != null && _pendingBody != normalized) {
      throw const ContractException('pending review message unresolved');
    }
    final key = _pendingKey ?? ids.next();
    _pendingBody = normalized;
    _pendingKey = key;
    final response = await transport.send('POST', '/auth/line/review/messages',
        headers: {..._headers, 'Idempotency-Key': key},
        body: {'body': normalized});
    _ensureActive();
    if (response.status == 401) throw const PendingReviewEnded();
    if (response.status == 409) {
      _pendingBody = null;
      _pendingKey = null;
      throw const PendingReviewMessageLimited();
    }
    if (response.status != 200 || response.body == null) {
      throw const ContractException('pending review message unavailable');
    }
    final review = PendingReview.fromJson(response.body!);
    _pendingBody = null;
    _pendingKey = null;
    return review;
  }

  /// Keeps this installation's push token for one "account activated" push.
  Future<bool> registerActivationPush({
    required String installationId,
    required String platform,
    required String token,
  }) async {
    _ensureActive();
    final response = await transport
        .send('PUT', '/auth/line/review/device', headers: _headers, body: {
      'installation_id': installationId,
      'platform': platform,
      'provider': 'fcm',
      'token': token,
    });
    return response.status == 200;
  }

  void retire() {
    _active = false;
    _pendingBody = null;
    _pendingKey = null;
  }

  void _ensureActive() {
    if (!_active) throw const ContractException('pending review retired');
  }
}

class PendingReviewPage extends StatefulWidget {
  const PendingReviewPage(
      {super.key,
      required this.client,
      this.onNotifyMe,
      this.onEnded,
      this.onLinkExistingLine});
  final PendingReviewClient client;

  /// Turns on the "account activated" push; null when push is unavailable.
  final Future<bool> Function()? onNotifyMe;

  /// The review is over, so signing in again shows the result.
  final VoidCallback? onEnded;

  /// Attaches this sign-in to the LINE account the person already uses.
  /// Returns what to tell them when it did not finish, or null.
  final Future<String?> Function()? onLinkExistingLine;
  @override
  State<PendingReviewPage> createState() => _PendingReviewPageState();
}

class _PendingReviewPageState extends State<PendingReviewPage>
    with WidgetsBindingObserver {
  final _body = TextEditingController();
  PendingReview? _review;
  String? _message;
  bool _busy = false;
  bool? _notifyOn; // null: not asked yet, true: on, false: could not
  bool _notifyBusy = false;
  bool _linkBusy = false;
  String? _linkMessage;

  Future<void> _askExistingMember() async {
    if (!mounted) return;
    final existing = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('existing-member-question'),
        title: const Text('你之前用 LINE 登入過嗎？'),
        content: const Text('如果你用 LINE 登入過球隊網站或 App，現在再用 LINE 登入一次，'
            '就能接回原本的帳號，不用等幹部確認。之後用 Apple 或 LINE 登入都可以。'),
        actions: [
          TextButton(
            key: const ValueKey('existing-member-no'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('沒有，我是第一次'),
          ),
          FilledButton(
            key: const ValueKey('existing-member-yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('有，用 LINE 確認'),
          ),
        ],
      ),
    );
    if (existing == true) await _linkExistingLine();
  }

  Future<void> _linkExistingLine() async {
    if (!mounted || _linkBusy) return;
    setState(() {
      _linkBusy = true;
      _linkMessage = null;
    });
    final message = await widget.onLinkExistingLine!();
    if (mounted) {
      setState(() {
        _linkBusy = false;
        _linkMessage = message;
      });
    }
  }

  Future<void> _notifyMe() async {
    setState(() => _notifyBusy = true);
    var ok = false;
    try {
      ok = await widget.onNotifyMe!();
    } on Object {
      ok = false;
    }
    if (mounted) {
      setState(() {
        _notifyOn = ok;
        _notifyBusy = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    if (widget.onLinkExistingLine != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_askExistingMember()));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    // An officer may have decided or replied while the App was away.
    if (lifecycle == AppLifecycleState.resumed && !_busy) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final review = await widget.client.read();
      if (mounted) {
        setState(() => _review = review);
      }
    } on PendingReviewEnded {
      if (mounted) widget.onEnded?.call();
    } on Object {
      if (mounted) setState(() => _message = '暫時讀不到對話。可以先離開，晚點重新登入再回來看看。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _append() async {
    if (_busy || _body.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final review = await widget.client.append(_body.text);
      if (mounted) {
        setState(() {
          _review = review;
          _body.clear();
        });
      }
    } on PendingReviewMessageLimited {
      if (mounted) {
        setState(() => _message = '今天已經留過言了。幹部回覆後會出現在上面，明天可以再留一則。');
      }
    } on PendingReviewEnded {
      if (mounted) widget.onEnded?.call();
    } on Object {
      if (mounted) setState(() => _message = '留言還沒送出，請稍後再按一次。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final theme = Theme.of(context);
    final messages = _review?.messages ?? const <PendingReviewMessage>[];
    return Scaffold(
      appBar: AppBar(title: const Text('歡迎加入')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Icon(Icons.hourglass_top_rounded, size: 48, color: tokens.accent),
        const SizedBox(height: 12),
        Text('嗨，歡迎你 👋',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text('我們收到你的登入申請了！幹部確認你是哪位隊友後，就能開始用 App 看賽程、回覆出席。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted)),
        const SizedBox(height: 20),
        if (widget.onLinkExistingLine != null) ...[
          OutlinedButton(
            key: const ValueKey('pending-review-link-line'),
            onPressed: _linkBusy ? null : _linkExistingLine,
            child: Text(_linkBusy ? '確認中…' : '我之前用 LINE 登入過'),
          ),
          if (_linkMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_linkMessage!,
                  key: const ValueKey('pending-review-link-message')),
            ),
          const SizedBox(height: 20),
        ],
        _Steps(tokens: tokens, notify: widget.onNotifyMe != null),
        if (widget.onNotifyMe != null) ...[
          const SizedBox(height: 12),
          if (_notifyOn == true)
            Row(key: const ValueKey('pending-review-notify-on'), children: [
              Icon(Icons.notifications_active_rounded, color: tokens.success),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(messages.any((m) => m.sender == 'applicant')
                      ? '開通時會通知你 🔔 幹部的回覆也會出現在下面。'
                      : '開通時會通知你 🔔 先在下面跟幹部說說你是誰，以利幹部確認身分哦 👇')),
            ])
          else ...[
            FilledButton.tonalIcon(
              key: const ValueKey('pending-review-notify'),
              onPressed: _notifyBusy ? null : _notifyMe,
              icon: const Icon(Icons.notifications_outlined),
              label: const Text('開通時通知我'),
            ),
            if (_notifyOn == false)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('沒辦法開啟通知。可以到手機設定允許通知後再按一次，或晚點自己回來登入看看。',
                    key: const ValueKey('pending-review-notify-failed'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: tokens.muted)),
              ),
          ],
        ],
        const SizedBox(height: 24),
        Text('和幹部聊聊', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
            '跟幹部打聲招呼，說說你是誰（名字、入隊年份、守位都可以），幹部會在這裡回你。'
            '每 24 小時可以留一則，一次寫完整喔！請不要留密碼或證件號碼。',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted)),
        const SizedBox(height: 12),
        if (_busy && _review == null)
          const Center(child: CircularProgressIndicator())
        else if (messages.isEmpty)
          Text('還沒有對話，先跟幹部打聲招呼吧！',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted))
        else
          for (final item in messages) ReviewMessageBubble(item: item),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_message!, style: TextStyle(color: tokens.danger)),
          ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('pending-review-message'),
          controller: _body,
          maxLength: 1000,
          minLines: 1,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: '例如：嗨！我是 2015 年入隊的阿明',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const ValueKey('pending-review-send'),
          onPressed: _busy ? null : _append,
          child: const Text('送出'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('pending-review-refresh'),
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('看看幹部回覆了沒'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('pending-review-leave'),
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('先離開，晚點再回來'),
        ),
      ]),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.tokens, this.notify = false});
  final AppVisualTokens tokens;
  final bool notify;

  @override
  Widget build(BuildContext context) {
    Widget step(IconData icon, Color color, String title, String detail) =>
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: color),
          title: Text(title),
          subtitle: Text(detail),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          step(Icons.check_circle_rounded, tokens.success, '申請送出了',
              '你剛剛登入的帳號，幹部已經看得到。'),
          step(Icons.groups_rounded, tokens.accent, '幹部確認你是誰',
              '幹部會把這個帳號連到你的隊員資料，有問題會在下面問你。'),
          step(Icons.login_rounded, tokens.muted, '再登入一次就好',
              notify ? '確認後會通知你，用同樣的方式再登入就能直接進去了。' : '確認後用同樣的方式再登入，就能直接進去了。'),
        ]),
      ),
    );
  }
}

/// One message of the applicant–officer conversation. The applicant sees
/// their own messages on the right; with [adminView] the officer does.
class ReviewMessageBubble extends StatelessWidget {
  const ReviewMessageBubble(
      {super.key, required this.item, this.adminView = false});
  final PendingReviewMessage item;
  final bool adminView;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final mine = item.sender == (adminView ? 'admin' : 'applicant');
    final label = mine ? '你' : (adminView ? '申請者' : '幹部');
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 300),
        decoration: BoxDecoration(
          color: mine ? tokens.successSoft : tokens.surface,
          border: Border.all(color: tokens.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(label,
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: tokens.muted)),
            Text(item.redacted ? '這則訊息已隱藏' : item.body),
          ],
        ),
      ),
    );
  }
}
