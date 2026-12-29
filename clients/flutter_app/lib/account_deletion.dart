import 'dart:math';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'integration.dart';

class AccountDeletionReceipt {
  const AccountDeletionReceipt(this.id, this.requestedAt);

  final String id;
  final DateTime requestedAt;

  static AccountDeletionReceipt? parse(Map<String, dynamic>? envelope) {
    if (envelope == null ||
        envelope.length != 1 ||
        !envelope.containsKey('request')) {
      throw const ContractException('invalid deletion request envelope');
    }
    final value = envelope['request'];
    if (value == null) return null;
    if (value is! Map<String, dynamic> ||
        value.length != 3 ||
        !value.keys.toSet().containsAll({'id', 'status', 'requested_at'}) ||
        value['status'] != 'requested' ||
        value['id'] is! String ||
        (value['id'] as String).length != 36 ||
        !_uuid.hasMatch(value['id'] as String)) {
      throw const ContractException('invalid deletion request receipt');
    }
    final timestamp = value['requested_at'];
    if (timestamp is! String ||
        timestamp.length > 32 ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?Z$')
            .hasMatch(timestamp)) {
      throw const ContractException('invalid deletion request timestamp');
    }
    final parsed = DateTime.tryParse(timestamp);
    if (parsed == null ||
        !parsed.isUtc ||
        parsed.toIso8601String().substring(0, 19) !=
            timestamp.substring(0, 19)) {
      throw const ContractException('invalid deletion request timestamp');
    }
    return AccountDeletionReceipt(value['id'] as String, parsed);
  }
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String _newRequestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex =
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class AccountDeletionUnavailable implements Exception {
  const AccountDeletionUnavailable();
}

class AccountDeletionOutcomeUncertain implements Exception {
  const AccountDeletionOutcomeUncertain();
}

abstract interface class AccountDeletionPort {
  Listenable? get changes;
  bool get online;
  void requireCurrent();
  Future<AccountDeletionReceipt?> read();
  Future<AccountDeletionReceipt> request({required bool confirmed});
}

/// The real application composes one client per session generation; a stale
/// client refuses to act after the session is replaced.
class AccountDeletionClient implements AccountDeletionPort {
  AccountDeletionClient(
    this.session, {
    required bool Function() isOnline,
    String Function()? requestId,
    this.onReceipt,
  })  : _isOnline = isOnline,
        _requestId = requestId ?? _newRequestId,
        _generation = session.generation;

  final SessionController session;
  final bool Function() _isOnline;
  final String Function() _requestId;

  /// Lets the app remember the request, so that it can still confirm the
  /// deletion after the account and its session are gone.
  final Future<void> Function(String id)? onReceipt;
  final int _generation;
  String? _key;

  @override
  Listenable get changes => session.generationChanges;

  @override
  bool get online => _isOnline();

  @override
  void requireCurrent() {
    if (session.generation != _generation) {
      throw const SessionSupersededException();
    }
  }

  void _requireOnline() {
    requireCurrent();
    if (!online) throw const OfflineReadOnlyException();
  }

  @override
  Future<AccountDeletionReceipt?> read() async {
    _requireOnline();
    final response = await session.authorized('GET', '/me/account-deletion');
    requireCurrent();
    if (response.status != 200) throw const AccountDeletionUnavailable();
    final receipt = AccountDeletionReceipt.parse(response.body);
    if (receipt != null) await onReceipt?.call(receipt.id);
    return receipt;
  }

  @override
  Future<AccountDeletionReceipt> request({required bool confirmed}) async {
    _requireOnline();
    if (!confirmed) throw ArgumentError('explicit confirmation required');
    final key = _key ??= _requestId();
    if (key.length != 36 || !_uuid.hasMatch(key)) {
      throw const ContractException('invalid deletion request key');
    }
    try {
      final response = await session.authorized(
        'POST',
        '/me/account-deletion',
        headers: {'Idempotency-Key': key},
        body: {'confirmed': true},
      );
      requireCurrent();
      if (response.status != 202) {
        throw const AccountDeletionOutcomeUncertain();
      }
      final receipt = AccountDeletionReceipt.parse(response.body);
      if (receipt == null) throw const AccountDeletionOutcomeUncertain();
      await onReceipt?.call(receipt.id);
      return receipt;
    } on SessionSupersededException {
      rethrow;
    } on SessionExpiredException {
      rethrow;
    } on Object {
      requireCurrent();
      // Even malformed/failed responses cannot prove that POST did not commit.
      throw const AccountDeletionOutcomeUncertain();
    }
  }
}

/// Whether the remembered request was carried out. Any doubt answers false.
Future<bool> accountDeletionCompleted(ApiTransport api, String id) async {
  try {
    final response =
        await api.send('POST', '/account-deletion/status', body: {'id': id});
    return response.status == 200 && response.body?['status'] == 'completed';
  } on Object {
    return false;
  }
}

/// Shown on the sign-in screen once the requested deletion is done.
class AccountDeletionCompletedNotice extends StatelessWidget {
  const AccountDeletionCompletedNotice({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_circle_outline, size: 20, color: tokens.success),
          const SizedBox(width: 8),
          Flexible(
            child: Text('帳號已刪除完成',
                style: textTheme.titleSmall?.copyWith(
                    color: tokens.text, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 6),
        Text('你的登入身分與 App 資料已經刪除，謝謝你的使用。',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(color: tokens.muted)),
        TextButton(
          key: const ValueKey('account-deletion-completed-dismiss'),
          onPressed: onDismiss,
          child: const Text('知道了'),
        ),
      ]),
    );
  }
}

enum AccountDeletionView {
  loading,
  ready,
  submitting,
  requested,
  uncertain,
  unavailable,
  offline,
  sessionChanged
}

class AccountDeletionPage extends StatefulWidget {
  const AccountDeletionPage({super.key, required this.client});

  final AccountDeletionPort client;

  @override
  State<AccountDeletionPage> createState() => _AccountDeletionPageState();
}

class _AccountDeletionPageState extends State<AccountDeletionPage> {
  AccountDeletionView _view = AccountDeletionView.loading;
  AccountDeletionReceipt? _receipt;
  bool _confirmationOpen = false;
  bool _reconciledEmpty = false;
  bool _submissionUncertain = false;

  @override
  void initState() {
    super.initState();
    widget.client.changes?.addListener(_observeSession);
    _load();
  }

  @override
  void didUpdateWidget(AccountDeletionPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client)) {
      oldWidget.client.changes?.removeListener(_observeSession);
      widget.client.changes?.addListener(_observeSession);
      _receipt = null;
      _reconciledEmpty = false;
      _submissionUncertain = false;
      _load();
    }
  }

  @override
  void dispose() {
    widget.client.changes?.removeListener(_observeSession);
    super.dispose();
  }

  void _observeSession() {
    try {
      widget.client.requireCurrent();
    } on SessionSupersededException {
      _submissionUncertain = false;
      _reconciledEmpty = false;
      _change(AccountDeletionView.sessionChanged);
    }
  }

  void _change(AccountDeletionView view, [AccountDeletionReceipt? receipt]) {
    if (!mounted) return;
    setState(() {
      _view = view;
      _receipt = receipt;
    });
  }

  Future<void> _load() async {
    final client = widget.client;
    _change(AccountDeletionView.loading);
    try {
      final receipt = await client.read();
      if (!mounted || !identical(client, widget.client)) return;
      client.requireCurrent();
      _reconciledEmpty = _submissionUncertain && receipt == null;
      if (receipt != null) _submissionUncertain = false;
      _change(
          receipt == null
              ? AccountDeletionView.ready
              : AccountDeletionView.requested,
          receipt);
    } on Object catch (error) {
      if (!mounted || !identical(client, widget.client)) return;
      _handle(error, submitting: false);
    }
  }

  void _handle(Object error, {required bool submitting}) {
    final view = switch (error) {
      SessionSupersededException() ||
      SessionExpiredException() =>
        AccountDeletionView.sessionChanged,
      OfflineReadOnlyException() => AccountDeletionView.offline,
      _ => submitting
          ? AccountDeletionView.uncertain
          : AccountDeletionView.unavailable,
    };
    if (view == AccountDeletionView.uncertain) _submissionUncertain = true;
    _change(view);
  }

  Future<void> _confirm() async {
    if (_view != AccountDeletionView.ready || _confirmationOpen) return;
    final client = widget.client;
    _confirmationOpen = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('確認提出刪除申請？'),
        content:
            const Text('送出後，管理員會在 30 天內刪除此帳號的登入身分、App 登入狀態、裝置推播資料與 Apple 授權。'
                '球隊名冊與出席紀錄由球隊保留。完成後 App 會自動登出，並在登入頁告訴你已刪除完成。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
            key: const ValueKey('confirm-account-deletion-request'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('確認提出申請'),
          ),
        ],
      ),
    );
    _confirmationOpen = false;
    if (!mounted || !identical(client, widget.client) || confirmed != true) {
      return;
    }
    _change(AccountDeletionView.submitting);
    try {
      client.requireCurrent();
      final receipt = await client.request(confirmed: true);
      if (!mounted || !identical(client, widget.client)) return;
      client.requireCurrent();
      _submissionUncertain = false;
      _change(AccountDeletionView.requested, receipt);
    } on Object catch (error) {
      if (!mounted || !identical(client, widget.client)) return;
      _handle(error, submitting: true);
    }
  }

  String get _statusLabel => switch (_view) {
        AccountDeletionView.loading => '正在查詢申請狀態',
        AccountDeletionView.ready =>
          _reconciledEmpty ? '目前查不到申請紀錄。如果剛剛送出過，請稍後再查一次。' : '目前沒有刪除申請',
        AccountDeletionView.submitting => '正在記錄申請，請稍候',
        AccountDeletionView.requested => '申請已受理；管理員會在 30 天內完成刪除',
        AccountDeletionView.uncertain => '還不確定有沒有送出，請按「重新查詢狀態」確認。',
        AccountDeletionView.unavailable => '目前無法查詢申請狀態，請稍後再查詢。',
        AccountDeletionView.offline => '目前離線，無法送出或查詢申請。',
        AccountDeletionView.sessionChanged => '登入狀態已變更，請返回帳號頁重新開啟。',
      };

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final (statusIcon, statusColor, statusBackground) = switch (_view) {
      AccountDeletionView.loading || AccountDeletionView.submitting => (
          Icons.hourglass_top,
          tokens.muted,
          tokens.surface
        ),
      AccountDeletionView.ready => (
          Icons.check_circle_outline,
          tokens.success,
          tokens.successSoft
        ),
      AccountDeletionView.requested => (
          Icons.mark_email_read_outlined,
          tokens.warning,
          tokens.warningSoft
        ),
      AccountDeletionView.uncertain ||
      AccountDeletionView.unavailable ||
      AccountDeletionView.offline ||
      AccountDeletionView.sessionChanged =>
        (Icons.error_outline, tokens.danger, tokens.dangerSoft),
    };
    Widget bullet(IconData icon, Color color, String text) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: textTheme.bodyMedium)),
          ]),
        );
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: const Text('帳號刪除申請'),
        backgroundColor: tokens.canvas,
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Semantics(
          liveRegion: true,
          child: Container(
            key: const ValueKey('account-deletion-status'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: statusBackground,
              border: Border.all(color: statusColor.withValues(alpha: .35)),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _view == AccountDeletionView.loading ||
                      _view == AccountDeletionView.submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(statusIcon, color: statusColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_statusLabel,
                        style: textTheme.titleSmall?.copyWith(
                            color: tokens.text, fontWeight: FontWeight.w700)),
                    if (_receipt != null) ...[
                      const SizedBox(height: 6),
                      Text(
                          '申請時間：${_receipt!.requestedAt.toUtc().toIso8601String()}',
                          style: textTheme.bodySmall
                              ?.copyWith(color: tokens.muted)),
                    ],
                  ],
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        AppSurfaceCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('送出申請後，管理員會在 30 天內完成刪除。', style: textTheme.titleSmall),
              const SizedBox(height: 4),
              bullet(Icons.remove_circle_outline, tokens.danger,
                  '會刪除：登入身分、App 登入狀態、裝置推播資料、Apple 授權'),
              bullet(Icons.inventory_2_outlined, tokens.muted, '球隊保留：名冊與出席紀錄'),
              bullet(Icons.lock_outline, tokens.muted, '刪除完成後，此帳號將無法再登入'),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (_view == AccountDeletionView.ready)
          SizedBox(
            height: 52,
            child: FilledButton(
              key: const ValueKey('request-account-deletion'),
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: widget.client.online ? _confirm : null,
              child: const Text('提出刪除申請'),
            ),
          ),
        if (_view != AccountDeletionView.loading &&
            _view != AccountDeletionView.submitting &&
            _view != AccountDeletionView.sessionChanged) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 48,
            child: OutlinedButton(
              key: const ValueKey('read-account-deletion-status'),
              onPressed: _load,
              child: const Text('重新查詢狀態'),
            ),
          ),
        ],
      ]),
    );
  }
}
