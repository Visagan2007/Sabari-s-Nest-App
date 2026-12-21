import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../core/network/app_connectivity.dart';
import '../../core/network/app_failure.dart';
import '../../core/state/load_state.dart';
import '../../core/services/onesignal_manager.dart';

/// Supplies local session recovery without coupling screen widgets to Auth.
class AppSessionActions extends InheritedWidget {
  const AppSessionActions({
    super.key,
    required this.onSignInAgain,
    this.onSessionExpired,
    required super.child,
  });

  final Future<void> Function() onSignInAgain;
  final VoidCallback? onSessionExpired;

  static AppSessionActions? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppSessionActions>();

  @override
  bool updateShouldNotify(AppSessionActions oldWidget) =>
      oldWidget.onSignInAgain != onSignInAgain ||
      oldWidget.onSessionExpired != onSessionExpired;
}

/// A bounded screen body. A refresh keeps its successful snapshot visible.
class LoadStateView extends StatelessWidget {
  const LoadStateView({
    super.key,
    required this.state,
    required this.onRetry,
    required this.child,
    this.empty,
    this.loadingSkeleton,
    this.showCachedBanner = true,
    this.loadingLabel = 'Loading…',
    this.errorFallback =
        'We could not load this information. Please try again.',
  });

  final LoadStateController state;
  final Future<void> Function() onRetry;
  final Widget child;
  final Widget? empty;

  /// Decorative, screen-shaped placeholders for the first read only. Loading
  /// labels and slow-connection feedback remain owned by [AppLoadingState].
  final Widget? loadingSkeleton;

  /// Disable for wrapper reads that do not describe the visible screen's data.
  final bool showCachedBanner;
  final String loadingLabel;
  final String errorFallback;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) {
      if (!state.hasLoaded) {
        if (state.error case final error?) {
          return MotionSwitcher(
            retainOutgoing: false,
            child: AppFailureView(
              key: const ValueKey('load-failure'),
              error: error,
              onRetry: onRetry,
              fallback: errorFallback,
            ),
          );
        }
        return MotionSwitcher(
          child: AppLoadingState(
            key: const ValueKey('loading'),
            label: loadingLabel,
            slow: state.isSlow,
            skeleton: loadingSkeleton,
          ),
        );
      }
      return MotionSwitcher(
        retainOutgoing: state.error == null && !state.wasEmpty,
        child: Column(
          key: ValueKey(state.wasEmpty && empty != null ? 'empty' : 'content'),
          children: [
            if (showCachedBanner)
              LoadStateBanner(
                state: state,
                onRetry: onRetry,
                errorFallback: errorFallback,
                listen: false,
              ),
            Expanded(child: state.wasEmpty && empty != null ? empty! : child),
          ],
        ),
      );
    },
  );
}

/// Both cached-data banners use the same visibility rules.
({AppFailure? failure, DateTime? updated})? _cachedLoadNotice(
  LoadStateController state, {
  required bool offline,
  required String fallback,
}) {
  if (!state.hasLoaded || (state.isRefreshing && !state.hasCachedSnapshot)) {
    return null;
  }
  final error = state.error;
  final failure = error == null
      ? null
      : AppFailure.from(error, offline: offline, fallback: fallback);
  // The app-wide connectivity notice already explains a known outage.
  if (offline && (failure == null || failure.isConnectionFailure)) {
    return state.hasCachedSnapshot ? (failure: null, updated: null) : null;
  }
  if (!state.isStale && failure == null) return null;
  return (failure: failure, updated: state.lastUpdated);
}

/// Cached-data recovery feedback; background refreshes keep the layout stable.
class LoadStateBanner extends StatelessWidget {
  const LoadStateBanner({
    super.key,
    required this.state,
    required this.onRetry,
    this.errorFallback =
        'We could not refresh this information. Please try again.',
    this.listen = true,
  });

  final LoadStateController state;
  final Future<void> Function() onRetry;
  final String errorFallback;
  final bool listen;

  @override
  Widget build(BuildContext context) => listen
      ? ListenableBuilder(
          listenable: state,
          builder: (context, _) => _buildBanner(context),
        )
      : _buildBanner(context);

  Widget _buildBanner(BuildContext context) {
    final offline = AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
    final notice = _cachedLoadNotice(
      state,
      offline: offline,
      fallback: errorFallback,
    );
    if (notice == null) return const SizedBox.shrink();
    final (:failure, :updated) = notice;
    final timestamp = updated == null
        ? ''
        : ' Last updated ${TimeOfDay.fromDateTime(updated.toLocal()).format(context)}.';
    final label = state.hasCachedSnapshot && failure == null
        ? 'Showing saved data.'
        : failure == null
        ? (updated == null
              ? 'Refresh to update this information.'
              : timestamp.trim())
        : '${failure.title}. ${failure.message} Showing saved data.$timestamp';
    final colors = Theme.of(context).colorScheme;
    final Widget? action = state.isRefreshing || offline
        ? null
        : _GuardedButton(
            label: failure == null ? 'Refresh' : 'Retry',
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: colors.onSurface,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
          );
    final message = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            offline ? Icons.wifi_off : Icons.update,
            size: failure == null ? 16 : 20,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: failure == null
                  ? colors.onSurfaceVariant
                  : colors.onSurface,
              fontSize: failure == null ? 12 : 13,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
    return Material(
      color: failure == null
          ? Colors.transparent
          : colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: Semantics(
        liveRegion: failure != null,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height * .4).clamp(
              96.0,
              400.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                12,
                failure == null ? 0 : 8,
                4,
                failure == null ? 0 : 8,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 260 &&
                      MediaQuery.textScalerOf(context).scale(13) <= 20) {
                    return Row(
                      children: [
                        Expanded(child: message),
                        if (action != null) ...[
                          const SizedBox(width: 4),
                          action,
                        ],
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      message,
                      if (action != null)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: action,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A dashboard with independent reads needs one cached-data notice.
class GroupedLoadStateBanner extends StatefulWidget {
  const GroupedLoadStateBanner({
    super.key,
    required this.states,
    required this.onRetry,
    this.errorFallback =
        'We could not refresh the dashboard. Please try again.',
  });

  final List<LoadStateController> states;
  final Future<void> Function() onRetry;
  final String errorFallback;

  @override
  State<GroupedLoadStateBanner> createState() => _GroupedLoadStateBannerState();
}

class _GroupedLoadStateBannerState extends State<GroupedLoadStateBanner> {
  late Listenable _mergedStates = Listenable.merge(widget.states);

  @override
  void didUpdateWidget(GroupedLoadStateBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.states, widget.states)) {
      _mergedStates = Listenable.merge(widget.states);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _mergedStates,
    builder: (context, _) {
      final offline = AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
      LoadStateController? candidate;
      for (final state in widget.states) {
        final notice = _cachedLoadNotice(
          state,
          offline: offline,
          fallback: widget.errorFallback,
        );
        if (notice == null) continue;
        final current = candidate;
        if (current == null ||
            (state.error != null && current.error == null) ||
            ((state.error != null) == (current.error != null) &&
                (state.lastUpdated?.microsecondsSinceEpoch ?? 0) <
                    (current.lastUpdated?.microsecondsSinceEpoch ?? 0))) {
          candidate = state;
        }
      }
      if (candidate == null) return const SizedBox.shrink();
      return MotionEntrance(
        child: LoadStateBanner(
          state: candidate,
          onRetry: widget.onRetry,
          errorFallback: widget.errorFallback,
          listen: false,
        ),
      );
    },
  );
}

class AppLoadingState extends StatelessWidget {
  const AppLoadingState({
    super.key,
    this.label = 'Loading…',
    this.slow = false,
    this.skeleton,
  });

  final String label;
  final bool slow;
  final Widget? skeleton;

  @override
  Widget build(BuildContext context) {
    final feedback = [
      Text(label, textAlign: TextAlign.center),
      if (slow) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: const Text(
            'This is taking longer than expected. You can wait, or check your connection.',
            textAlign: TextAlign.center,
          ),
        ),
      ],
    ];
    if (skeleton case final placeholders?) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...feedback,
            const SizedBox(height: 20),
            IgnorePointer(child: ExcludeSemantics(child: placeholders)),
          ],
        ),
      );
    }
    return _StateBody(
      children: [
        const MotionProgress(child: CircularProgressIndicator()),
        const SizedBox(height: 20),
        ...feedback,
      ],
    );
  }
}

/// Optional push permission is explained in settings; it never blocks use.
class NotificationPermissionNotice extends StatelessWidget {
  const NotificationPermissionNotice({super.key, this.manager});

  final OneSignalManager? manager;

  @override
  Widget build(BuildContext context) {
    final push = manager ?? OneSignalManager();
    return MotionSize(
      duration: AppMotion.durationOf(context, AppMotion.standard),
      curve: AppMotion.move,
      alignment: Alignment.topCenter,
      child: ValueListenableBuilder<bool?>(
        valueListenable: push.permissionGranted,
        builder: (context, granted, _) => granted != false
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Notifications are disabled'),
                    const SizedBox(height: 8),
                    const Text(
                      'To receive hostel updates, allow notifications for Sabari’s Nest in your device Settings. You can continue using the app without notifications.',
                    ),
                    const SizedBox(height: 8),
                    _GuardedButton(
                      label: 'Enable notifications',
                      onPressed: () async {
                        final result = await push.requestPermission(
                          fallbackToSettings: true,
                        );
                        if (result == null && context.mounted) {
                          showAppFailure(
                            context,
                            StateError('Push permission unavailable'),
                            fallback: 'We could not open notification settings. Open your device Settings and allow notifications for Sabari’s Nest.',
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.onAction,
    this.actionLabel = 'Refresh',
  });

  final String title;
  final String? message;
  final IconData icon;
  final Future<void> Function()? onAction;
  final String actionLabel;

  @override
  Widget build(BuildContext context) => _StateBody(
    children: [
      Icon(icon, size: 40),
      const SizedBox(height: 16),
      Text(
        title,
        style: Theme.of(context).textTheme.titleLarge,
        textAlign: TextAlign.center,
      ),
      if (message != null) ...[
        const SizedBox(height: 12),
        Text(message!, textAlign: TextAlign.center),
      ],
      if (onAction != null) ...[
        const SizedBox(height: 16),
        _GuardedButton(label: actionLabel, onPressed: onAction!),
      ],
    ],
  );
}

class AppFailureView extends StatefulWidget {
  const AppFailureView({
    super.key,
    required this.error,
    this.onRetry,
    this.fallback = 'We could not load this information. Please try again.',
  });

  final Object error;
  final Future<void> Function()? onRetry;
  final String fallback;

  @override
  State<AppFailureView> createState() => _AppFailureViewState();
}

class _AppFailureViewState extends State<AppFailureView> {
  bool _sessionExpiryNotified = false;
  bool _sessionExpiryScheduled = false;

  AppFailure _classify(BuildContext context) => AppFailure.from(
    widget.error,
    offline: AppConnectivityScope.maybeOf(context)?.isOffline ?? false,
    fallback: widget.fallback,
  );

  void _syncSessionExpiry() {
    final failure = _classify(context);
    if (!failure.requiresSignIn) {
      _sessionExpiryNotified = false;
      _sessionExpiryScheduled = false;
      return;
    }
    final onSessionExpired = AppSessionActions.maybeOf(context)
        ?.onSessionExpired;
    if (onSessionExpired == null ||
        _sessionExpiryNotified ||
        _sessionExpiryScheduled) {
      return;
    }
    _sessionExpiryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sessionExpiryScheduled = false;
      if (!mounted) return;
      final latestFailure = _classify(context);
      final latestCallback = AppSessionActions.maybeOf(context)
          ?.onSessionExpired;
      if (!latestFailure.requiresSignIn ||
          latestCallback == null ||
          _sessionExpiryNotified) {
        return;
      }
      _sessionExpiryNotified = true;
      latestCallback();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSessionExpiry();
  }

  @override
  void didUpdateWidget(AppFailureView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.error != oldWidget.error ||
        widget.fallback != oldWidget.fallback) {
      _syncSessionExpiry();
    }
  }

  @override
  Widget build(BuildContext context) {
    final failure = _classify(context);
    final sessionActions = AppSessionActions.maybeOf(context);
    final showSignIn = failure.requiresSignIn && sessionActions != null;
    final showRetry = !showSignIn && failure.canRetry && widget.onRetry != null;
    return _StateBody(
      children: [
        Icon(switch (failure.kind) {
          FailureKind.offline || FailureKind.connection => Icons.wifi_off,
          FailureKind.sessionExpired => Icons.lock_clock_outlined,
          FailureKind.permission ||
          FailureKind.devicePermission => Icons.lock_outline,
          _ => Icons.error_outline,
        }, size: 40),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Text(
            failure.title,
            style: Theme.of(context).textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 12),
        Text(failure.message, textAlign: TextAlign.center),
        if (showSignIn || showRetry) const SizedBox(height: 16),
        if (showSignIn)
          _GuardedButton(
            label: 'Sign in again',
            onPressed: sessionActions.onSignInAgain,
          )
        else if (showRetry)
          _GuardedButton(label: 'Retry', onPressed: widget.onRetry!),
      ],
    );
  }
}

class _StateBody extends StatelessWidget {
  const _StateBody({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 0,
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < children.length; index++)
                    children[index] is SizedBox
                        ? children[index]
                        : MotionEntrance(
                            index: index ~/ 2,
                            child: children[index],
                          ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Local guard also covers retry callbacks that do not immediately rebuild.
class _GuardedButton extends StatefulWidget {
  const _GuardedButton({
    required this.label,
    required this.onPressed,
    this.style,
  });
  final String label;
  final Future<void> Function() onPressed;
  final ButtonStyle? style;

  @override
  State<_GuardedButton> createState() => _GuardedButtonState();
}

class _GuardedButtonState extends State<_GuardedButton> {
  bool _busy = false;
  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onPressed();
    } catch (error) {
      if (mounted) showAppFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MotionPress(
    child: TextButton(
      style:
          widget.style ?? TextButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: _busy ? null : _run,
      child: MotionSwitcher(
        retainOutgoing: false,
        child: _busy
            ? SizedBox(
                width: 18,
                height: 18,
                child: MotionProgress(
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: '${widget.label} in progress',
                  ),
                ),
              )
            : Text(widget.label),
      ),
    ),
  );
}

void showAppFailure(
  BuildContext context,
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
}) {
  if (!context.mounted) return;
  final failure = AppFailure.from(
    error,
    offline: AppConnectivityScope.maybeOf(context)?.isOffline ?? false,
    fallback: fallback,
  );
  _showFailure(context, failure);
}

void _showFailure(BuildContext context, AppFailure failure) {
  if (failure.kind == FailureKind.devicePermission ||
      failure.kind == FailureKind.permission) {
    unawaited(
      showMotionDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(failure.title),
          content: Text(failure.message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
    return;
  }
  final sessionActions = AppSessionActions.maybeOf(context);
  final recover = sessionActions?.onSignInAgain;
  if (failure.requiresSignIn) {
    sessionActions?.onSessionExpired?.call();
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text('${failure.title}. ${failure.message}'),
      action: failure.requiresSignIn && recover != null
          ? SnackBarAction(
              label: 'Sign in',
              onPressed: () => unawaited(recover()),
            )
          : null,
    ),
  );
}

/// A transport failure can arrive after a write committed on the server.
/// Explain the uncertain result and require a read before another attempt.
void showActionFailure(
  BuildContext context,
  Object error, {
  String fallback = 'We could not complete this action. Please try again.',
}) {
  if (!context.mounted) return;
  final failure = AppFailure.from(
    error,
    offline: AppConnectivityScope.maybeOf(context)?.isOffline ?? false,
    fallback: fallback,
  );
  if (failure.isConnectionFailure) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not confirm the result. Check your connection and refresh before trying again.',
        ),
      ),
    );
  } else {
    _showFailure(context, failure);
  }
}

/// Read-only notice displayed when an admin screen restores a saved offline snapshot.
class OfflineSnapshotBanner extends StatelessWidget {
  const OfflineSnapshotBanner({
    super.key,
    required this.onRetry,
    this.message = 'Showing saved offline snapshot. Refresh when online before making changes.',
  });

  final VoidCallback onRetry;
  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: palette.surface50,
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, color: palette.ink700, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: palette.ink700, fontSize: 13),
            ),
          ),
          MotionPress(
            child: TextButton(onPressed: onRetry, child: const Text('Retry')),
          ),
        ],
      ),
    );
  }
}
