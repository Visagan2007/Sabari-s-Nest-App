import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_error_handler.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'notifications_repository.dart';

/// AppBar notifications bell displaying unread count and opening the feed sheet.
class NotificationsBellButton extends StatefulWidget {
  const NotificationsBellButton({
    super.key,
    this.enabled = true,
    this.revision = 0,
    this.client,
    this.iconColor,
  });

  final bool enabled;
  final int revision;
  final SupabaseClient? client;
  final Color? iconColor;

  @override
  State<NotificationsBellButton> createState() =>
      _NotificationsBellButtonState();
}

class _NotificationsBellButtonState extends State<NotificationsBellButton> {
  late NotificationsRepository _repository;
  int _unreadCount = 0;
  int _generation = 0;
  RealtimeChannel? _channel;
  String? _subscribedUserId;

  SupabaseClient get _client => widget.client ?? Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _repository = NotificationsRepository(_client);
    if (widget.enabled) {
      unawaited(_refreshUnread());
      _syncRealtime();
    }
  }

  @override
  void didUpdateWidget(covariant NotificationsBellButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final clientChanged = widget.client != oldWidget.client;
    if (clientChanged) {
      _repository = NotificationsRepository(_client);
      _disposeRealtime();
    }

    if (!widget.enabled) {
      _generation++;
      _disposeRealtime();
      if (_unreadCount != 0) {
        setState(() => _unreadCount = 0);
      }
      return;
    }

    if (!oldWidget.enabled ||
        clientChanged ||
        widget.revision != oldWidget.revision) {
      unawaited(_refreshUnread());
      _syncRealtime();
    }
  }

  @override
  void dispose() {
    _generation++;
    _disposeRealtime();
    super.dispose();
  }

  void _disposeRealtime() {
    final ch = _channel;
    _channel = null;
    _subscribedUserId = null;
    if (ch != null) {
      try {
        unawaited(
          _client.removeChannel(ch).then<void>((_) {}).catchError((
            Object error,
            StackTrace stack,
          ) {
            reportAppError(
              error,
              source: 'Notifications realtime cleanup',
              stackTrace: stack,
            );
          }),
        );
      } catch (_) {}
    }
  }

  void _syncRealtime() {
    if (!widget.enabled) return;
    final userId = _client.auth.currentUser?.id;
    if (userId == null || userId == _subscribedUserId) return;
    _disposeRealtime();
    _subscribedUserId = userId;
    try {
      final channel = _client
          .channel('public:notifications:$userId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: userId,
            ),
            callback: (_) {
              if (mounted && widget.enabled) {
                unawaited(_refreshUnread());
              }
            },
          );
      _channel = channel;
      channel.subscribe();
    } catch (_) {
      // Realtime disabled cleanly in offline/test harnesses.
    }
  }

  Future<void> _refreshUnread() async {
    if (!widget.enabled || _client.auth.currentUser?.id == null) return;
    final generation = ++_generation;
    try {
      final count = await _repository.fetchUnreadCount();
      if (!mounted || generation != _generation || !widget.enabled) return;
      if (_unreadCount != count) {
        setState(() => _unreadCount = count);
      }
    } catch (_) {
      // Quietly tolerate background badge poll errors; sheet shows explicit retry.
    }
  }

  Future<void> _openSheet() async {
    if (!widget.enabled) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NotificationsSheet(
        repository: _repository,
        onUnreadCountChanged: (count) {
          if (mounted && _unreadCount != count) {
            setState(() => _unreadCount = count);
          }
        },
      ),
    );
    if (mounted && widget.enabled) {
      unawaited(_refreshUnread());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final label = _unreadCount > 99 ? '99+' : '$_unreadCount';

    return IconButton(
      tooltip: 'Notifications',
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: widget.enabled ? _openSheet : null,
      icon: Badge(
        isLabelVisible: _unreadCount > 0,
        label: Text(label),
        child: Icon(
          Icons.notifications_outlined,
          color: widget.iconColor ?? palette.ink900,
        ),
      ),
    );
  }
}

/// Modal sheet rendering the current user's notification history.
class NotificationsSheet extends StatefulWidget {
  const NotificationsSheet({
    super.key,
    required this.repository,
    this.onUnreadCountChanged,
  });

  final NotificationsRepository repository;
  final ValueChanged<int>? onUnreadCountChanged;

  @override
  State<NotificationsSheet> createState() => _NotificationsSheetState();
}

class _NotificationsSheetState extends State<NotificationsSheet> {
  static final _timeFormat = DateFormat('d MMM y, h:mm a');

  bool _loading = true;
  bool _updating = false;
  Object? _error;
  List<AppNotification> _items = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  void _notifyUnread() {
    final unread = _items.where((item) => !item.isRead).length;
    widget.onUnreadCountChanged?.call(unread);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched = await widget.repository.fetchRecent();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _items = fetched;
      });
      _notifyUnread();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _markItemRead(AppNotification item) async {
    if (_updating || item.isRead) return;
    setState(() => _updating = true);
    try {
      await widget.repository.markRead(item.id);
      if (!mounted) return;
      setState(() {
        _updating = false;
        _items = _items
            .map(
              (entry) =>
                  entry.id == item.id ? entry.copyWith(isRead: true) : entry,
            )
            .toList(growable: false);
      });
      _notifyUnread();
    } catch (error) {
      if (!mounted) return;
      setState(() => _updating = false);
      showActionFailure(
        context,
        error,
        fallback: 'Could not update notification status.',
      );
    }
  }

  Future<void> _markAllRead() async {
    if (_updating) return;
    final hasUnread = _items.any((item) => !item.isRead);
    if (!hasUnread) return;
    setState(() => _updating = true);
    try {
      await widget.repository.markAllRead();
      if (!mounted) return;
      setState(() {
        _updating = false;
        _items = _items
            .map((entry) => entry.copyWith(isRead: true))
            .toList(growable: false);
      });
      _notifyUnread();
    } catch (error) {
      if (!mounted) return;
      setState(() => _updating = false);
      showActionFailure(
        context,
        error,
        fallback: 'Could not mark notifications as read.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    final hasUnread = _items.any((item) => !item.isRead);

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: palette.borderCard),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: palette.borderCard,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    'Notifications',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: palette.ink900,
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: (hasUnread && !_updating) ? _markAllRead : null,
                    child: const Text('Mark all read'),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          if (_loading)
            const Flexible(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: AppLoadingState(label: 'Loading notifications…'),
                ),
              ),
            )
          else if (_error != null)
            Flexible(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: AppFailureView(
                    error: _error!,
                    onRetry: _load,
                    fallback: 'Could not load notifications.',
                  ),
                ),
              ),
            )
          else if (_items.isEmpty)
            const Flexible(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: AppEmptyState(
                    title: 'No notifications yet',
                    message: 'Updates on rent, outpasses, and support tickets appear here.',
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _items.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  return InkWell(
                    onTap: () => _markItemRead(item),
                    child: Container(
                      color: item.isRead
                          ? Colors.transparent
                          : palette.mint100.withValues(alpha: 0.35),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: item.isRead
                                    ? Colors.transparent
                                    : palette.brand700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title.isEmpty
                                      ? 'Notification'
                                      : item.title,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: item.isRead
                                        ? FontWeight.w600
                                        : FontWeight.w800,
                                    color: palette.ink900,
                                  ),
                                ),
                                if (item.message.trim().isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    item.message,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.ink700,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 4),
                                Text(
                                  _timeFormat.format(item.createdAt.toLocal()),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: palette.ink500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
