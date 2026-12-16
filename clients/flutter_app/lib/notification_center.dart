import 'package:flutter/material.dart';

import 'app_theme.dart';

import 'integration.dart';

enum NotificationCenterState {
  initial,
  loading,
  online,
  offline,
  offlineEvidenceUnavailable,
  empty,
  unauthorized,
  error,
}

class NotificationCenterController extends ChangeNotifier {
  NotificationCenterController({
    required this.client,
    required this.cache,
    required this.principal,
    this.onTerminalSession,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final NotificationClient client;
  final NotificationCache cache;
  final Person principal;
  final DateTime Function() clock;
  final VoidCallback? onTerminalSession;
  NotificationCenterState state = NotificationCenterState.initial;
  List<MobileNotification> items = const [];
  DateTime? lastSyncedAt;
  int unreadCount = 0;
  String? nextCursor;
  bool unreadOnly = false;
  List<MobileNotification> _canonicalItems = const [];
  bool _canonicalComplete = false;
  Future<void>? _loadOperation;
  Future<void>? _mutationOperation;
  Future<void> _cacheTail = Future.value();
  int _epoch = 0;
  bool get readOnly => state == NotificationCenterState.offline;
  bool get busy => _loadOperation != null || _mutationOperation != null;

  Future<void> invalidate() {
    _epoch++;
    _loadOperation = null;
    _mutationOperation = null;
    _set(NotificationCenterState.unauthorized, const [], null);
    return _enqueueCache(cache.clear);
  }

  Future<void> _enqueueCache(Future<void> Function() operation) {
    _cacheTail = _cacheTail.catchError((_) {}).then((_) => operation());
    return _cacheTail;
  }

  Future<void> _saveIfCurrent(
    int epoch,
    List<MobileNotification> nextItems,
    DateTime syncedAt, {
    required int nextUnreadCount,
  }) async {
    await _enqueueCache(() async {
      if (epoch != _epoch) {
        return;
      }
      await cache.save(
        principal,
        nextItems,
        syncedAt,
        unreadCount: nextUnreadCount,
      );
    });
  }

  Future<void> load({required bool online, bool sessionPresent = true}) {
    final existing = _loadOperation;
    if (existing != null) return existing;
    late final Future<void> operation;
    operation = _loadOnce(online: online, sessionPresent: sessionPresent)
        .whenComplete(() {
      if (identical(_loadOperation, operation)) {
        _loadOperation = null;
        notifyListeners();
      }
    });
    _loadOperation = operation;
    return operation;
  }

  Future<void> _loadOnce({
    required bool online,
    required bool sessionPresent,
  }) async {
    final epoch = _epoch;
    state = NotificationCenterState.loading;
    notifyListeners();
    if (!sessionPresent || !principal.canReadNotifications) {
      await invalidate();
      if (epoch != _epoch) return;
      _set(NotificationCenterState.unauthorized, const [], null);
      return;
    }
    if (!online) {
      await _loadCache();
      return;
    }
    try {
      final pageClient = client is PagedNotificationClient
          ? client as PagedNotificationClient
          : null;
      final page = pageClient == null
          ? null
          : await pageClient.page(unreadOnly: unreadOnly);
      final fresh =
          page?.items ?? await client.notifications(unreadOnly: unreadOnly);
      final serverUnreadCount = await client.unreadCount();
      if (epoch != _epoch) return;
      final now = clock().toUtc();
      if (!unreadOnly && page?.nextCursor == null) {
        _canonicalItems = List.unmodifiable(fresh);
        _canonicalComplete = true;
        await _saveIfCurrent(epoch, _canonicalItems, now,
            nextUnreadCount: serverUnreadCount);
      }
      if (epoch != _epoch) return;
      items = List.unmodifiable(fresh);
      nextCursor = page?.nextCursor;
      unreadCount = serverUnreadCount;
      lastSyncedAt = now;
      state = fresh.isEmpty
          ? NotificationCenterState.empty
          : NotificationCenterState.online;
      notifyListeners();
    } on AuthorizedRequestNetworkException {
      if (epoch == _epoch) await _loadCache(epoch: epoch);
    } on SessionExpiredException {
      await invalidate();
      onTerminalSession?.call();
    } on ApiError catch (error) {
      if (error.code == ApiErrorCode.forbidden) {
        await invalidate();
      } else if (error.code == ApiErrorCode.unauthenticated ||
          error.code == ApiErrorCode.sessionExpired) {
        await invalidate();
        onTerminalSession?.call();
      } else {
        if (epoch == _epoch) {
          state = NotificationCenterState.error;
          notifyListeners();
        }
      }
    } on Object {
      if (epoch == _epoch) {
        state = NotificationCenterState.error;
        notifyListeners();
      }
    }
  }

  Future<void> setUnreadOnly(bool value, {required bool online}) async {
    if (unreadOnly == value) return;
    _epoch++;
    _loadOperation = null;
    unreadOnly = value;
    nextCursor = null;
    await load(online: online);
  }

  Future<void> loadMore({required bool online}) async {
    if (!online ||
        nextCursor == null ||
        busy ||
        client is! PagedNotificationClient) {
      return;
    }
    final epoch = _epoch;
    final cursor = nextCursor;
    late final Future<void> operation;
    operation = _loadMoreOnce(epoch, cursor!).whenComplete(() {
      if (identical(_loadOperation, operation)) {
        _loadOperation = null;
        notifyListeners();
      }
    });
    _loadOperation = operation;
    await _loadOperation;
  }

  Future<void> _loadMoreOnce(int epoch, String cursor) async {
    try {
      final page = await (client as PagedNotificationClient)
          .page(cursor: cursor, unreadOnly: unreadOnly);
      if (epoch != _epoch) return;
      final ids = items.map((item) => item.id).toSet();
      if (page.items.any((item) => !ids.add(item.id))) {
        throw const ContractException('duplicate notification page item');
      }
      items = List.unmodifiable([...items, ...page.items]);
      nextCursor = page.nextCursor;
      if (!unreadOnly && nextCursor == null) {
        _canonicalItems = items;
        _canonicalComplete = true;
        await _saveIfCurrent(
          epoch,
          _canonicalItems,
          lastSyncedAt ?? clock().toUtc(),
          nextUnreadCount: unreadCount,
        );
      }
      if (epoch == _epoch) notifyListeners();
    } on SessionExpiredException {
      await invalidate();
      onTerminalSession?.call();
    } on ApiError catch (error) {
      if (error.code == ApiErrorCode.unauthenticated ||
          error.code == ApiErrorCode.sessionExpired) {
        await invalidate();
        onTerminalSession?.call();
      } else if (error.code == ApiErrorCode.forbidden) {
        await invalidate();
      } else {
        rethrow;
      }
    }
  }

  Future<void> _loadCache({int? epoch}) async {
    final operationEpoch = epoch ?? _epoch;
    final cached = await cache.loadFor(
      principal,
      clock().toUtc(),
      sessionPresent: true,
    );
    if (operationEpoch != _epoch) return;
    if (cached == null) {
      _set(NotificationCenterState.offlineEvidenceUnavailable, const [], null);
      return;
    }
    _canonicalItems = List.unmodifiable(cached.items);
    _canonicalComplete = true;
    items = unreadOnly
        ? List.unmodifiable(_canonicalItems.where((item) => !item.isRead))
        : _canonicalItems;
    unreadCount = cached.unreadCount;
    lastSyncedAt = cached.lastSyncedAt;
    state = NotificationCenterState.offline;
    notifyListeners();
  }

  Future<MobileNotification> detail(String id, {required bool online}) async {
    MobileNotification? cached;
    for (final item in items) {
      if (item.id == id) {
        cached = item;
        break;
      }
    }
    if (!online) {
      if (cached == null) throw const OfflineReadOnlyException();
      return cached;
    }
    return client.notification(id);
  }

  Future<void> markRead(String id, {required bool online}) async {
    if (!online) throw const OfflineReadOnlyException();
    final existing = _mutationOperation;
    if (existing != null) return existing;
    late final Future<void> operation;
    operation = _markReadOnce(id).whenComplete(() {
      if (identical(_mutationOperation, operation)) {
        _mutationOperation = null;
        notifyListeners();
      }
    });
    _mutationOperation = operation;
    notifyListeners();
    return operation;
  }

  Future<void> _markReadOnce(String id) async {
    final epoch = _epoch;
    final result = await _terminalAware(() => client.markRead(id));
    if (result == null) return;
    if (epoch != _epoch) return;
    items = List.unmodifiable([
      for (final item in items)
        if (item.id == id) item.markRead(result.readAt) else item,
    ]);
    _canonicalItems = List.unmodifiable([
      for (final item in _canonicalItems)
        if (item.id == id) item.markRead(result.readAt) else item,
    ]);
    if (result.changed && unreadCount > 0) unreadCount--;
    if (_canonicalComplete) {
      await _saveIfCurrent(epoch, _canonicalItems, lastSyncedAt ?? clock(),
          nextUnreadCount: unreadCount);
    }
    if (epoch != _epoch) return;
    state = items.isEmpty
        ? NotificationCenterState.empty
        : NotificationCenterState.online;
    notifyListeners();
  }

  Future<void> markAllRead({required bool online}) async {
    if (!online) throw const OfflineReadOnlyException();
    final existing = _mutationOperation;
    if (existing != null) return existing;
    late final Future<void> operation;
    operation = _markAllReadOnce().whenComplete(() {
      if (identical(_mutationOperation, operation)) {
        _mutationOperation = null;
        notifyListeners();
      }
    });
    _mutationOperation = operation;
    notifyListeners();
    return operation;
  }

  Future<void> _markAllReadOnce() async {
    final epoch = _epoch;
    final result = await _terminalAware(() => client.markAllRead());
    if (result == null) return;
    if (epoch != _epoch) return;
    final readAt = clock().toUtc();
    items = List.unmodifiable(
      items.map((item) => item.markRead(readAt)).toList(growable: false),
    );
    _canonicalItems = List.unmodifiable(
      _canonicalItems.map((item) => item.markRead(readAt)),
    );
    unreadCount = result.unreadCount;
    if (_canonicalComplete) {
      await _saveIfCurrent(epoch, _canonicalItems, lastSyncedAt ?? readAt,
          nextUnreadCount: unreadCount);
    }
    if (epoch != _epoch) return;
    state = items.isEmpty
        ? NotificationCenterState.empty
        : NotificationCenterState.online;
    notifyListeners();
  }

  void _set(
    NotificationCenterState next,
    List<MobileNotification> nextItems,
    DateTime? syncedAt,
  ) {
    state = next;
    items = nextItems;
    unreadCount = nextItems.where((item) => !item.isRead).length;
    lastSyncedAt = syncedAt;
    notifyListeners();
  }

  Future<T?> _terminalAware<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on SessionExpiredException {
      await invalidate();
      onTerminalSession?.call();
      return null;
    } on ApiError catch (error) {
      if (error.code == ApiErrorCode.unauthenticated ||
          error.code == ApiErrorCode.sessionExpired) {
        await invalidate();
        onTerminalSession?.call();
        return null;
      }
      rethrow;
    }
  }
}

class NotificationCenter extends StatelessWidget {
  const NotificationCenter({
    super.key,
    required this.controller,
    required this.online,
    this.onOpen,
    this.attachmentBuilder,
  });

  final NotificationCenterController controller;
  final bool online;
  final ValueChanged<MobileNotification>? onOpen;

  /// Optional content under a notification, such as a game to reply to.
  final Widget? Function(MobileNotification item)? attachmentBuilder;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) => Scaffold(
          backgroundColor: context.appTokens.canvas,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: AppPageTitle(
                        title: '通知中心',
                        subtitle: '未讀 ${controller.unreadCount} 則・球隊消息與賽事提醒',
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('notification-refresh'),
                      tooltip: '重新整理通知',
                      onPressed: controller.busy
                          ? null
                          : () => controller.load(online: online),
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              Expanded(child: _body(context)),
            ],
          ),
        ),
      );

  Widget _markAllButton() => TextButton.icon(
        onPressed: online && controller.unreadCount > 0 && !controller.busy
            ? () => controller.markAllRead(online: true)
            : null,
        icon: const Icon(Icons.done_all, size: 18),
        label: const Text('全部已讀'),
      );

  Widget _body(BuildContext context) {
    if (controller.state == NotificationCenterState.loading ||
        controller.state == NotificationCenterState.initial) {
      return const Center(child: CircularProgressIndicator());
    }
    if (controller.state == NotificationCenterState.unauthorized) {
      return const Padding(
          padding: EdgeInsets.all(16),
          child: AppStatusPanel(
              icon: Icons.lock_outline,
              title: '目前無法查看通知，請重新登入。',
              message: '登入後就能看到你的通知。'));
    }
    if (controller.state == NotificationCenterState.error) {
      return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            const AppStatusPanel(
                icon: Icons.cloud_off,
                title: '通知載入失敗，請稍後再試。',
                message: '請確認網路連線，再重新載入通知。'),
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: () => controller.load(online: online),
                icon: const Icon(Icons.refresh),
                label: const Text('重試')),
          ]));
    }
    if (controller.state ==
        NotificationCenterState.offlineEvidenceUnavailable) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: AppStatusPanel(
          icon: Icons.cloud_off,
          title: '目前離線，也沒有之前存下的通知。',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
          child: Row(
            children: [
              if (online)
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('全部')),
                    ButtonSegment(value: true, label: Text('未讀'))
                  ],
                  selected: {controller.unreadOnly},
                  onSelectionChanged: controller.busy
                      ? null
                      : (value) =>
                          controller.setUnreadOnly(value.single, online: true),
                ),
              const Spacer(),
              _markAllButton(),
            ],
          ),
        ),
        if (controller.readOnly)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: AppNoticePanel(
              icon: Icons.cloud_off,
              title: '離線・唯讀',
              message: '目前離線，顯示上次的通知，暫時不能標示已讀。',
            ),
          ),
        Expanded(
          child: controller.items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: AppStatusPanel(
                      icon: Icons.notifications_none,
                      title: controller.unreadOnly ? '沒有未讀通知' : '目前沒有通知',
                      message: controller.unreadOnly
                          ? '可以切換「全部」查看已讀消息。'
                          : '新的隊務消息會顯示在這裡。'),
                )
              : ListView.builder(
                  key: PageStorageKey('notifications-${controller.unreadOnly}'),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  itemCount: controller.items.length +
                      (online && controller.nextCursor != null ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == controller.items.length) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: OutlinedButton(
                            onPressed: controller.busy
                                ? null
                                : () => controller.loadMore(online: true),
                            child: const Text('載入更多')),
                      );
                    }
                    final item = controller.items[index];
                    final startsDay = index == 0 ||
                        !DateUtils.isSameDay(
                            controller.items[index - 1].createdAt.toLocal(),
                            item.createdAt.toLocal());
                    return Column(
                        key: ValueKey(item.id),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (startsDay)
                            _NotificationDayHeading(
                                day: item.createdAt.toLocal()),
                          _NotificationTile(
                            item: item,
                            attachment: attachmentBuilder?.call(item),
                            onTap: controller.busy
                                ? null
                                : () {
                                    onOpen?.call(item);
                                    if (online && !item.isRead) {
                                      controller.markRead(item.id,
                                          online: true);
                                    }
                                  },
                          ),
                        ]);
                  },
                ),
        ),
      ],
    );
  }
}

const _weekdayLabels = ['週一', '週二', '週三', '週四', '週五', '週六', '週日'];

String _clockLabel(DateTime local) =>
    '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';

class _NotificationDayHeading extends StatelessWidget {
  const _NotificationDayHeading({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Semantics(
        header: true,
        label: MaterialLocalizations.of(context).formatFullDate(day),
        child: ExcludeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${day.month}/${day.day}',
                  style: appNumericStyle(size: 20, color: tokens.text)),
              const SizedBox(width: 6),
              Text(_weekdayLabels[day.weekday - 1],
                  style: Theme.of(context)
                      .textTheme
                      .labelMedium
                      ?.copyWith(color: tokens.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile(
      {required this.item, required this.onTap, this.attachment});

  final MobileNotification item;
  final VoidCallback? onTap;

  /// Shown inside the same card, under the message.
  final Widget? attachment;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final textTheme = Theme.of(context).textTheme;
    final unread = !item.isRead;
    final (icon, destination) = switch (item.destination.type) {
      NotificationDestinationType.game => (
          Icons.sports_baseball_outlined,
          '前往賽事'
        ),
      NotificationDestinationType.event => (Icons.event_outlined, '前往活動'),
      _ => (Icons.campaign_outlined, '查看通知內容'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.compact),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _message(context, tokens, textTheme, unread, icon, destination),
            if (attachment != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(height: 1, color: tokens.border),
                    const SizedBox(height: 12),
                    attachment!,
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _message(BuildContext context, AppVisualTokens tokens,
      TextTheme textTheme, bool unread, IconData icon, String destination) {
    return InkWell(
      onTap: onTap,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 4,
              child:
                  ColoredBox(color: unread ? appStitchRed : Colors.transparent),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: unread ? tokens.hero : tokens.canvas,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon,
                          size: 22,
                          color: unread ? Colors.white : tokens.muted),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.title,
                              style: textTheme.titleSmall?.copyWith(
                                  fontWeight: unread
                                      ? FontWeight.w800
                                      : FontWeight.w500)),
                          const SizedBox(height: 4),
                          Text(item.body,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyMedium
                                  ?.copyWith(color: tokens.muted)),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Text(_clockLabel(item.createdAt.toLocal()),
                                  style: appNumericStyle(
                                      size: 15, color: tokens.muted)),
                              Text('・$destination',
                                  style: textTheme.bodySmall
                                      ?.copyWith(color: tokens.muted)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    unread
                        ? Semantics(
                            label: '未讀',
                            child: Container(
                              margin: const EdgeInsets.only(top: 6),
                              width: 10,
                              height: 10,
                              decoration: const BoxDecoration(
                                  color: appStitchRed, shape: BoxShape.circle),
                            ),
                          )
                        : Icon(Icons.chevron_right, color: tokens.muted),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NotificationDetailPage extends StatelessWidget {
  const NotificationDetailPage({super.key, required this.notification});

  final MobileNotification notification;

  @override
  Widget build(BuildContext context) {
    final tokens = context.appTokens;
    final local = notification.createdAt.toLocal();
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: const Text('通知內容'),
        backgroundColor: tokens.canvas,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Material(
            key: const ValueKey('notification-detail-header'),
            color: tokens.hero,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('${local.month}/${local.day}',
                          style:
                              appNumericStyle(size: 30, color: Colors.white)),
                      const SizedBox(width: 8),
                      Text(
                          '${_weekdayLabels[local.weekday - 1]}・${_clockLabel(local)}',
                          style: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(color: tokens.heroMuted)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Semantics(
                    header: true,
                    child: Text(notification.title,
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(color: Colors.white)),
                  ),
                  if (_senderLabel(notification) case final sender?) ...[
                    const SizedBox(height: 10),
                    Row(
                      key: const ValueKey('notification-detail-sender'),
                      children: [
                        Icon(
                            notification.publisherName == null
                                ? Icons.schedule_send_outlined
                                : Icons.person_outline,
                            size: 16,
                            color: appBrandGold),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(sender,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(color: Colors.white)),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(_notificationDate(context, notification.createdAt),
                      key: const ValueKey('notification-detail-date'),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: tokens.heroMuted)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          AppSurfaceCard(
              padding: const EdgeInsets.all(20),
              child: SelectableText(notification.body,
                  style: Theme.of(context)
                      .textTheme
                      .bodyLarge
                      ?.copyWith(height: 1.6))),
        ],
      ),
    );
  }
}

/// Who sent it: the officer's name, or 系統自動通知 for reminders the
/// system sends on its own. Officer notices from an older server that does
/// not report the sender show nothing rather than a guess.
String? _senderLabel(MobileNotification notification) {
  final publisher = notification.publisherName;
  if (publisher != null) return '發布者：$publisher';
  return switch (notification.type) {
    MobileNotificationType.gameReminder ||
    MobileNotificationType.attendanceReminder ||
    MobileNotificationType.gameChange =>
      '系統自動通知',
    _ => null,
  };
}

String _notificationDate(BuildContext context, DateTime createdAt) {
  final local = createdAt.toLocal();
  final labels = MaterialLocalizations.of(context);
  return '${labels.formatFullDate(local)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
