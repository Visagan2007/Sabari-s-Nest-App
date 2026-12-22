import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';
import '../../core/state/load_state.dart';
import '../../core/state/refresh_coordinator.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'ticket_activity_repository.dart';

/// A bounded, independently recoverable history of actual recorded events.
///
/// The parent increments [revision] after its ticket read/reconciliation. This
/// keeps history fresh with that screen's lifecycle and realtime coordinator
/// without opening another subscription or fabricating past status steps.
class TicketActivityPanel extends StatefulWidget {
  const TicketActivityPanel({
    super.key,
    required this.ticketId,
    this.revision = 0,
    this.client,
  });

  final String ticketId;
  final int revision;
  final SupabaseClient? client;

  @override
  State<TicketActivityPanel> createState() => _TicketActivityPanelState();
}

class _TicketActivityPanelState extends State<TicketActivityPanel> {
  late TicketActivityRepository _repository;
  final _state = LoadStateController();
  late final _refresh = RefreshCoordinator(_load);
  List<TicketActivityEvent> _events = const [];
  bool _hasEarlier = false;
  bool _skipNextBegin = false;
  Completer<void>? _activeFetchCancel;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _repository = TicketActivityRepository(
      widget.client ?? Supabase.instance.client,
    );
    _refresh.refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  void _cancelActiveFetch() {
    final active = _activeFetchCancel;
    _activeFetchCancel = null;
    if (active != null && !active.isCompleted) {
      active.complete();
    }
  }

  @override
  void didUpdateWidget(TicketActivityPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ticketId != widget.ticketId ||
        oldWidget.client != widget.client) {
      _generation++;
      _cancelActiveFetch();
      _events = const [];
      _hasEarlier = false;
      _skipNextBegin = true;
      _state.reset();
      _repository = TicketActivityRepository(
        widget.client ?? Supabase.instance.client,
      );
      unawaited(_refresh.refresh());
    } else if (oldWidget.revision != widget.revision) {
      _refresh.schedule();
    }
  }

  Future<void> _load() async {
    final generation = _generation;
    final ticketId = widget.ticketId;
    if (_skipNextBegin) {
      _skipNextBegin = false;
    } else {
      _state.begin();
    }
    final cancel = Completer<void>();
    _activeFetchCancel = cancel;
    try {
      final fetchFuture = _repository.fetch(ticketId);
      // Avoid unhandled async errors if this read is superseded before settling.
      unawaited(fetchFuture.then<void>((_) {}, onError: (_) {}));
      final result = await Future.any<TicketActivityPage?>([
        fetchFuture,
        cancel.future.then<TicketActivityPage?>((_) => null),
      ]);
      if (!mounted || generation != _generation || result == null) return;
      _events = result.events;
      _hasEarlier = result.hasEarlier;
      _state.succeed(empty: _events.isEmpty);
    } catch (error) {
      if (mounted && generation == _generation) _state.fail(error);
    } finally {
      if (identical(_activeFetchCancel, cancel)) {
        _activeFetchCancel = null;
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _cancelActiveFetch();
    _refresh.dispose();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _state,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.history_rounded, color: colors.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Recent activity',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh ticket activity',
                  onPressed: _state.isLoading ? null : _refresh.refresh,
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              ],
            ),
            if (_state.isLoading) ...[
              const SizedBox(height: 4),
              const MotionProgress(child: LinearProgressIndicator()),
              const SizedBox(height: 12),
              if (!_state.hasLoaded)
                Text(
                  'Loading recorded updates…',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
            ],
            if (_state.error != null && !_state.hasLoaded) ...[
              Text(
                'Activity could not be loaded. The ticket details are still available.',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 4),
              Text(
                AppFailure.from(_state.error!).message,
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
              TextButton.icon(
                onPressed: _refresh.refresh,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry activity'),
              ),
            ],
            if (_state.hasLoaded) ...[
              LoadStateBanner(
                state: _state,
                onRetry: _refresh.refresh,
                errorFallback: 'Could not refresh recorded updates.',
              ),
              if (_events.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No recorded updates yet.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ),
              // Bounded by pageSize (30) inside a SingleChildScrollView parent;
              // keeping single-scroll layout avoids nested scroll-trap regressions.
              for (var index = 0; index < _events.length; index++)
                _ActivityRow(
                  key: ValueKey(_events[index].id),
                  event: _events[index],
                  newest: index == 0,
                  last: index == _events.length - 1,
                  isYou:
                      _events[index].actorId ==
                      _repository.client.auth.currentUser?.id,
                ),
              if (_hasEarlier)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Showing the ${TicketActivityRepository.pageSize} most recent recorded updates.',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ],
        ),
      );
    },
  );
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    super.key,
    required this.event,
    required this.newest,
    required this.last,
    required this.isYou,
  });

  static final _timestampFormat = DateFormat('d MMM y, h:mm a');

  final TicketActivityEvent event;
  final bool newest;
  final bool last;
  final bool isYou;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final timestamp = event.createdAt == null
        ? 'Time unavailable'
        : _timestampFormat.format(event.createdAt!.toLocal());
    return MergeSemantics(
      child: Stack(
        children: [
          if (!last)
            PositionedDirectional(
              start: 11.5,
              top: 19,
              bottom: 0,
              width: 1,
              child: ColoredBox(color: colors.outlineVariant),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: newest ? colors.primary : colors.outline,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: last ? 0 : 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.title,
                        style: TextStyle(
                          color: newest ? colors.primary : colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (event.detail case final detail?) ...[
                        const SizedBox(height: 2),
                        Text(detail, style: TextStyle(color: colors.onSurface)),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        isYou ? '$timestamp · By you' : timestamp,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
