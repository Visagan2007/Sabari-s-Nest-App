import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';
import '../../core/state/load_state.dart';
import '../../core/state/refresh_coordinator.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'ticket_comments_repository.dart';

class TicketCommentsPanel extends StatefulWidget {
  const TicketCommentsPanel({
    super.key,
    required this.ticketId,
    this.isStaff = false,
    this.canReply = true,
    this.revision = 0,
    this.client,
  });

  final String ticketId;
  final bool isStaff;
  final bool canReply;
  final int revision;
  final SupabaseClient? client;

  @override
  State<TicketCommentsPanel> createState() => _TicketCommentsPanelState();
}

class _TicketCommentsPanelState extends State<TicketCommentsPanel> {
  late TicketCommentsRepository _repository;
  final LoadStateController _state = LoadStateController();
  late final RefreshCoordinator _refresh = RefreshCoordinator(_loadComments);
  final TextEditingController _composerController = TextEditingController();

  List<TicketComment> _comments = const [];
  bool _hasEarlier = false;
  bool _isInternal = false;
  bool _sending = false;
  String? _submitError;
  int _generation = 0;
  Completer<void>? _activeFetchCancel;

  @override
  void initState() {
    super.initState();
    _repository = TicketCommentsRepository(
      widget.client ?? Supabase.instance.client,
      isStaff: widget.isStaff,
    );
    unawaited(_refresh.refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void didUpdateWidget(covariant TicketCommentsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final clientChanged = widget.client != oldWidget.client;
    final staffChanged = widget.isStaff != oldWidget.isStaff;
    final ticketChanged = widget.ticketId != oldWidget.ticketId;

    if (clientChanged || staffChanged) {
      _repository = TicketCommentsRepository(
        widget.client ?? Supabase.instance.client,
        isStaff: widget.isStaff,
      );
      if (!widget.isStaff) _isInternal = false;
    }

    if (clientChanged || staffChanged || ticketChanged) {
      _generation++;
      final previousCancel = _activeFetchCancel;
      if (previousCancel != null && !previousCancel.isCompleted) {
        previousCancel.complete();
      }
      _activeFetchCancel = null;
      _comments = const [];
      _hasEarlier = false;
      _submitError = null;
      _state.reset();
      unawaited(_refresh.refresh());
    } else if (widget.revision != oldWidget.revision) {
      unawaited(_refresh.refresh());
    }
  }

  @override
  void dispose() {
    _generation++;
    final activeCancel = _activeFetchCancel;
    if (activeCancel != null && !activeCancel.isCompleted) {
      activeCancel.complete();
    }
    _activeFetchCancel = null;
    _composerController.dispose();
    _refresh.dispose();
    _state.dispose();
    super.dispose();
  }

  Future<void> _loadComments() async {
    final generation = ++_generation;
    final previousCancel = _activeFetchCancel;
    if (previousCancel != null && !previousCancel.isCompleted) {
      previousCancel.complete();
    }
    final cancel = Completer<void>();
    _activeFetchCancel = cancel;

    _state.begin();
    try {
      final page = await Future.any<TicketCommentsPage?>([
        _repository.fetch(widget.ticketId),
        cancel.future.then<TicketCommentsPage?>((_) => null),
      ]);
      if (!mounted || generation != _generation || cancel.isCompleted) return;
      if (page == null) return;
      setState(() {
        _comments = page.comments;
        _hasEarlier = page.hasEarlier;
      });
      _state.succeed(empty: page.comments.isEmpty);
    } catch (error) {
      if (!mounted || generation != _generation || cancel.isCompleted) return;
      _state.fail(error);
    } finally {
      if (identical(_activeFetchCancel, cancel)) {
        _activeFetchCancel = null;
      }
    }
  }

  Future<void> _submitComment() async {
    if (_sending || !widget.canReply) return;
    final text = _composerController.text.trim();
    if (text.isEmpty) {
      setState(() => _submitError = 'Please enter a message before sending.');
      return;
    }
    if (text.length > TicketCommentsRepository.maxMessageLength) {
      setState(
        () => _submitError =
            'Message cannot exceed ${TicketCommentsRepository.maxMessageLength} characters.',
      );
      return;
    }

    setState(() {
      _sending = true;
      _submitError = null;
    });

    try {
      final created = await _repository.addComment(
        ticketId: widget.ticketId,
        message: text,
        isInternal: widget.isStaff && _isInternal,
      );
      if (!mounted) return;
      _composerController.clear();
      setState(() {
        _sending = false;
        _comments = [..._comments, created];
        if (widget.isStaff) _isInternal = false;
      });
      _state.succeed(empty: false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _submitError = AppFailure.from(
          error,
          fallback: 'Could not send comment. Please try again.',
        ).message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final currentUserId = _repository.client.auth.currentUser?.id;

    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Discussion',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh discussion',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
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
                  'Loading discussion…',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
            ],
            if (_state.error != null && !_state.hasLoaded) ...[
              Text(
                'Discussion could not be loaded. Ticket details are still available.',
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
                label: const Text('Retry discussion'),
              ),
            ],
            if (_state.hasLoaded) ...[
              LoadStateBanner(
                state: _state,
                onRetry: _refresh.refresh,
                errorFallback: 'Could not refresh discussion.',
              ),
              if (_hasEarlier)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Showing the ${TicketCommentsRepository.pageSize} most recent messages.',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (_comments.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    widget.isStaff ? 'No comments or internal notes yet.' : 'No comments yet. Send a message if you have more details.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ),
              // Bounded by pageSize (50) inside a SingleChildScrollView parent;
              // keeping single-scroll layout avoids nested scroll-trap regressions.
              for (final comment in _comments)
                _CommentBubble(
                  key: ValueKey(
                    comment.id.isNotEmpty
                        ? comment.id
                        : '${comment.userId}-${comment.createdAt.millisecondsSinceEpoch}',
                  ),
                  comment: comment,
                  authorLabel: comment.authorLabel(
                    currentUserId: currentUserId,
                    isStaff: widget.isStaff,
                  ),
                  isOwn:
                      currentUserId != null && comment.userId == currentUserId,
                ),
            ],
            const SizedBox(height: 12),
            if (!widget.canReply)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Text(
                  'Replies are disabled because this ticket is closed.',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              if (widget.isStaff) ...[
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      selected: _isInternal,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      avatar: Icon(
                        _isInternal
                            ? Icons.lock_outline_rounded
                            : Icons.chat_bubble_outline_rounded,
                        size: 16,
                      ),
                      label: const Text('Internal note'),
                      onSelected: _sending
                          ? null
                          : (selected) =>
                                setState(() => _isInternal = selected),
                    ),
                    Text(
                      _isInternal
                          ? 'Visible to staff only'
                          : 'Visible to resident',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              if (_submitError != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _submitError!,
                      style: TextStyle(color: colors.error, fontSize: 12),
                    ),
                  ),
                ),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _composerController,
                      enabled: !_sending,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: TicketCommentsRepository.maxMessageLength,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: widget.isStaff && _isInternal
                            ? 'Add an internal staff note…'
                            : 'Write a message…',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        isDense: true,
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Send comment',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: _sending ? null : _submitComment,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CommentBubble extends StatelessWidget {
  const _CommentBubble({
    super.key,
    required this.comment,
    required this.authorLabel,
    required this.isOwn,
  });

  static final _timestampFormat = DateFormat('d MMM y, h:mm a');

  final TicketComment comment;
  final String authorLabel;
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final background = comment.isInternal
        ? colors.tertiaryContainer.withValues(alpha: 0.45)
        : isOwn
        ? colors.primaryContainer.withValues(alpha: 0.4)
        : colors.surfaceContainerLow;
    final borderColor = comment.isInternal
        ? colors.tertiary.withValues(alpha: 0.45)
        : colors.outlineVariant;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  authorLabel,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: colors.onSurface,
                  ),
                ),
                if (comment.isInternal)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.tertiaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Internal',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colors.onTertiaryContainer,
                      ),
                    ),
                  ),
                Text(
                  _timestampFormat.format(comment.createdAt.toLocal()),
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              comment.message,
              style: TextStyle(fontSize: 14, color: colors.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}
