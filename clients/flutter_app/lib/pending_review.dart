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
    if (response.status != 200 || response.body == null) {
      throw const ContractException('pending review message unavailable');
    }
    final review = PendingReview.fromJson(response.body!);
    _pendingBody = null;
    _pendingKey = null;
    return review;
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
  const PendingReviewPage({super.key, required this.client});
  final PendingReviewClient client;
  @override
  State<PendingReviewPage> createState() => _PendingReviewPageState();
}

class _PendingReviewPageState extends State<PendingReviewPage> {
  final _body = TextEditingController();
  PendingReview? _review;
  String? _message;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final review = await widget.client.read();
      if (mounted) {
        setState(() => _review = review);
      }
    } on Object {
      if (mounted) setState(() => _message = '暫時讀不到申請狀態。可以先離開，稍後重新登入再看看。');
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
      appBar: AppBar(title: const Text('等待幹部確認')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Icon(Icons.hourglass_top_rounded, size: 48, color: tokens.accent),
        const SizedBox(height: 12),
        Text('已收到你的登入申請',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text('幹部確認你是哪位隊友後，就能開始使用 App。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted)),
        const SizedBox(height: 20),
        _Steps(tokens: tokens),
        const SizedBox(height: 24),
        Text('留言給幹部', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text('寫下你的名字、入隊年份或背號，幹部會更快認出你。',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted)),
        const SizedBox(height: 12),
        if (_busy && _review == null)
          const Center(child: CircularProgressIndicator())
        else if (messages.isEmpty)
          Text('還沒有留言。',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted))
        else
          for (final item in messages) _Bubble(item: item, tokens: tokens),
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
            hintText: '例如：我是 2015 年入隊的王小明，背號 12',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const ValueKey('pending-review-send'),
          onPressed: _busy ? null : _append,
          child: const Text('送出留言'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('pending-review-leave'),
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('先離開，確認後再登入'),
        ),
      ]),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.tokens});
  final AppVisualTokens tokens;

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
          step(Icons.check_circle_rounded, tokens.success, '已送出申請',
              '這次登入的帳號已經交給幹部。'),
          step(Icons.groups_rounded, tokens.accent, '幹部確認身分',
              '幹部會把這個帳號對應到你的隊員資料。'),
          step(
              Icons.login_rounded, tokens.muted, '重新登入就能使用', '確認後用同一種方式再登入一次。'),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.item, required this.tokens});
  final PendingReviewMessage item;
  final AppVisualTokens tokens;

  @override
  Widget build(BuildContext context) {
    final mine = item.sender == 'applicant';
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
            Text(mine ? '你' : '幹部',
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: tokens.muted)),
            Text(item.redacted ? '這則留言已隱藏' : item.body),
          ],
        ),
      ),
    );
  }
}
