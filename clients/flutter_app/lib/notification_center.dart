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
  });

  final NotificationCenterController controller;
  final bool online;
  final ValueChanged<MobileNotification>? onOpen;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) => Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: AppPageTitle(
                  eyebrow: 'TEAM NOTIFICATIONS',
                  title: '通知中心',
                  subtitle: '未讀 ${controller.unreadCount} 則・查看球隊消息與賽事提醒',
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      key: const ValueKey('notification-refresh'),
                      tooltip: '重新整理通知',
                      onPressed: controller.busy
                          ? null
                          : () => controller.load(online: online),
                      icon: const Icon(Icons.refresh),
                    ),
                    TextButton(
                      onPressed: online &&
                              controller.unreadCount > 0 &&
                              !controller.busy
                          ? () => controller.markAllRead(online: true)
                          : null,
                      child: const Text('全部已讀'),
                    ),
                  ],
                ),
              ),
              Expanded(child: _body(context)),
            ],
          ),
        ),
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
              message: '登入後即可查看此帳號有權限閱讀的通知。'));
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
      return const Center(
        child: Text('離線時沒有可驗證的通知快取，無法顯示通知。'),
      );
    }
    return Column(
      children: [
        if (online)
          SegmentedButton<bool>(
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
        if (controller.readOnly)
          const MaterialBanner(
            content: Text('離線模式：顯示上次同步內容，無法變更已讀狀態。'),
            actions: [SizedBox.shrink()],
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
                  padding: const EdgeInsets.all(16),
                  itemCount: controller.items.length,
                  itemBuilder: (context, index) {
                    final item = controller.items[index];
                    final startsDay = index == 0 ||
                        !DateUtils.isSameDay(
                            controller.items[index - 1].createdAt.toLocal(),
                            item.createdAt.toLocal());
                    return Column(
                        key: ValueKey(item.id),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (startsDay)
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: Text(
                                    MaterialLocalizations.of(context)
                                        .formatFullDate(
                                            item.createdAt.toLocal()),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall)),
                          AppSurfaceCard(
                            padding: EdgeInsets.zero,
                            child: ListTile(
                              leading: Icon(
                                item.isRead
                                    ? Icons.notifications_none
                                    : Icons.notifications_active,
                              ),
                              title: Text(item.title,
                                  style: TextStyle(
                                      fontWeight: item.isRead
                                          ? FontWeight.w500
                                          : FontWeight.w800)),
                              subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 4),
                                    Text(item.body,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis),
                                    const SizedBox(height: 8),
                                    Text(
                                        '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(item.createdAt.toLocal()))}・${switch (item.destination.type) {
                                          NotificationDestinationType.game =>
                                            '前往賽事',
                                          NotificationDestinationType.event =>
                                            '前往活動',
                                          _ => '查看通知內容',
                                        }}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall),
                                  ]),
                              trailing: item.isRead
                                  ? const Icon(Icons.chevron_right)
                                  : const AppStatusBadge(
                                      label: '未讀', tone: AppStatusTone.warning),
                              selected: !item.isRead,
                              selectedTileColor: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer
                                  .withValues(alpha: .32),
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
                          ),
                        ]);
                  },
                ),
        ),
        if (online && controller.nextCursor != null)
          TextButton(
              onPressed: controller.busy
                  ? null
                  : () => controller.loadMore(online: true),
              child: const Text('載入更多')),
      ],
    );
  }
}

class NotificationDetailPage extends StatelessWidget {
  const NotificationDetailPage({super.key, required this.notification});

  final MobileNotification notification;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('通知內容')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AppPageTitle(
              eyebrow: 'NOTIFICATION',
              title: notification.title,
              subtitle: _notificationDate(context, notification.createdAt)),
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

String _notificationDate(BuildContext context, DateTime createdAt) {
  final local = createdAt.toLocal();
  final labels = MaterialLocalizations.of(context);
  return '${labels.formatFullDate(local)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
