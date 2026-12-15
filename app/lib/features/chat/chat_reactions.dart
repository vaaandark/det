part of 'chat_page.dart';

/// A single sender who added a reaction key on a message.
class ReactionSender {
  const ReactionSender(this.senderId, {this.time});

  final String senderId;
  final DateTime? time;
}

/// Aggregated reaction chip state for a single emoji/shortcode key.
class ReactionSummary {
  const ReactionSummary(
    this.key,
    this.count,
    this.mine,
    this.mineEventIds, {
    this.senders = const <ReactionSender>[],
  });

  final String key;
  final int count;
  final bool mine;
  final List<EventId> mineEventIds;
  final List<ReactionSender> senders;
}

/// Pre-indexed snapshot of redactions and reactions across a [Timeline].
///
/// Built once per timeline revision in a single `O(N)` pass so rendering `V`
/// visible rows runs in `O(1)` per row instead of `O(V * N)`.
class TimelineReactionIndex {
  const TimelineReactionIndex({
    required this.redactedIds,
    required this.reactionsByTargetId,
  });

  factory TimelineReactionIndex.fromTimeline(Timeline timeline) {
    final redactedIds = <String>{};
    final reactionsByTargetId = <String, List<Event>>{};
    for (final candidate in timeline.events) {
      if (candidate.type == EventTypes.Redaction) {
        final redacts = candidate.redacts;
        if (redacts != null && redacts.isNotEmpty) {
          redactedIds.add(redacts);
        }
      } else if (candidate.type == EventTypes.Reaction) {
        final targetId = candidate.relationshipEventId;
        if (targetId != null && targetId.isNotEmpty) {
          reactionsByTargetId
              .putIfAbsent(targetId, () => <Event>[])
              .add(candidate);
        }
      }
    }
    return TimelineReactionIndex(
      redactedIds: redactedIds,
      reactionsByTargetId: reactionsByTargetId,
    );
  }

  static const TimelineReactionIndex empty = TimelineReactionIndex(
    redactedIds: <String>{},
    reactionsByTargetId: <String, List<Event>>{},
  );

  final Set<String> redactedIds;
  final Map<String, List<Event>> reactionsByTargetId;
}

/// Aggregates reactions on [targetEvent] from live timeline events and server
/// bundled `m.annotation` chunks while skipping redacted reactions and
/// deduplicating per sender so toggling a reaction reliably adds/removes it.
///
/// Pass a pre-built [reactionIndex] from [TimelineReactionIndex.fromTimeline]
/// during list rendering to avoid rescanning `timeline.events` per row.
List<ReactionSummary> summarizeReactions({
  required Event targetEvent,
  required Timeline timeline,
  required String? myUserId,
  TimelineReactionIndex? reactionIndex,
}) {
  final aggregated = targetEvent.aggregatedEvents(
    timeline,
    RelationshipTypes.reaction,
  );
  final directCandidates = reactionIndex != null
      ? reactionIndex.reactionsByTargetId[targetEvent.eventId]
      : null;
  final relations = targetEvent.unsigned?['m.relations'];
  final annotation = relations is Map ? relations['m.annotation'] : null;
  final chunk = annotation is Map ? annotation['chunk'] : null;

  // Zero-allocation fast path for the common case: no reactions on this row.
  if (reactionIndex != null &&
      aggregated.isEmpty &&
      (directCandidates == null || directCandidates.isEmpty) &&
      (chunk is! List || chunk.isEmpty)) {
    return const <ReactionSummary>[];
  }

  final counts = <String, int>{};
  final mineIds = <String, List<EventId>>{};
  final seenEventIds = <String>{};
  final sendersByKey = <String, Set<String>>{};
  final senderEntriesByKey = <String, List<ReactionSender>>{};
  final redactedCountsByKey = <String, int>{};
  final Set<String> redactedIds;
  if (reactionIndex != null) {
    redactedIds = reactionIndex.redactedIds;
  } else {
    redactedIds = <String>{};
    for (final candidate in timeline.events) {
      if (candidate.type == EventTypes.Redaction) {
        final redacts = candidate.redacts;
        if (redacts != null && redacts.isNotEmpty) {
          redactedIds.add(redacts);
        }
      }
    }
  }

  void inspectEvent(Event reaction) {
    final isRedacted =
        reaction.redacted ||
        reaction.type == EventTypes.Redaction ||
        redactedIds.contains(reaction.eventId);
    final key = _reactionKeyOf(reaction.content);
    if (key == null) return;
    if (!seenEventIds.add(reaction.eventId)) return;
    if (isRedacted) {
      redactedCountsByKey[key] = (redactedCountsByKey[key] ?? 0) + 1;
      return;
    }
    final sender = reaction.senderId;
    if (myUserId != null && sender == myUserId) {
      mineIds.putIfAbsent(key, () => <EventId>[]).add(reaction.eventId);
    }
    if (sender.isNotEmpty) {
      final senders = sendersByKey.putIfAbsent(key, () => <String>{});
      if (senders.add(sender)) {
        counts[key] = (counts[key] ?? 0) + 1;
        senderEntriesByKey
            .putIfAbsent(key, () => <ReactionSender>[])
            .add(ReactionSender(sender, time: reaction.originServerTs));
      }
    } else {
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }

  for (final reaction in aggregated) {
    inspectEvent(reaction);
  }

  if (reactionIndex != null) {
    if (directCandidates != null) {
      for (final candidate in directCandidates) {
        inspectEvent(candidate);
      }
    }
  } else {
    for (final candidate in timeline.events) {
      if (candidate.type != EventTypes.Reaction) continue;
      if (candidate.relationshipEventId != targetEvent.eventId) continue;
      inspectEvent(candidate);
    }
  }

  if (chunk is List) {
    for (final item in chunk) {
      if (item is! Map) continue;
      final key = _reactionKeyOf(item);
      if (key == null) continue;
      final id = item['event_id'];
      final sender = item['sender'];
      final chunkCount = item['count'];
      if (id is String) {
        if (redactedIds.contains(id) || !seenEventIds.add(id)) continue;
        if (myUserId != null && sender == myUserId) {
          mineIds.putIfAbsent(key, () => <EventId>[]).add(EventId(id));
        }
        if (sender is String && sender.isNotEmpty) {
          final senders = sendersByKey.putIfAbsent(key, () => <String>{});
          if (senders.add(sender)) {
            counts[key] = (counts[key] ?? 0) + 1;
            final ts = item['origin_server_ts'];
            senderEntriesByKey
                .putIfAbsent(key, () => <ReactionSender>[])
                .add(
                  ReactionSender(
                    sender,
                    time: ts is int
                        ? DateTime.fromMillisecondsSinceEpoch(ts)
                        : null,
                  ),
                );
          }
        } else {
          counts[key] = (counts[key] ?? 0) + 1;
        }
      } else if (chunkCount is int && chunkCount > 0) {
        final adjusted = chunkCount - (redactedCountsByKey[key] ?? 0);
        final existing = counts[key] ?? 0;
        if (adjusted > existing) {
          counts[key] = adjusted;
        }
      }
    }
  }

  final list = [
    for (final entry in counts.entries)
      if (entry.value > 0)
        ReactionSummary(
          entry.key,
          entry.value,
          mineIds[entry.key]?.isNotEmpty ?? false,
          mineIds[entry.key] ?? const <EventId>[],
          senders: senderEntriesByKey[entry.key] ?? const <ReactionSender>[],
        ),
  ]..sort((a, b) => b.count.compareTo(a.count));
  return list;
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.summary,
    required this.onTap,
    this.onLongPress,
  });

  final ReactionSummary summary;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final mine = summary.mine;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: mine ? palette.selected : palette.surface,
          border: Border.all(
            color: mine ? palette.accent.withValues(alpha: 0.5) : palette.line,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              summary.key,
              style: DetTheme.emojiTextStyle(13.5, height: 1.15),
            ),
            const SizedBox(width: 4),
            Text(
              '${summary.count}',
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                fontWeight: mine ? FontWeight.w600 : FontWeight.w500,
                color: mine ? palette.accent : palette.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    return switch (event.status) {
      EventStatus.sending => Icon(
        Icons.schedule,
        size: 12,
        color: context.det.textDim,
      ),
      EventStatus.error => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: context.l10n.sendFailedTapRetry,
            child: InkWell(
              onTap: () => MessageOutbox.instance.retryEvent(event),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 14,
                      color: context.det.danger,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      context.l10n.resend,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: context.det.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Tooltip(
            message: context.l10n.cancel,
            child: InkWell(
              onTap: () => event.cancelSend(),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.close, size: 13, color: context.det.textDim),
              ),
            ),
          ),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
  }
}
