import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

/// Renders an MSC3381 poll and lets the user vote or end it.
class PollCard extends StatefulWidget {
  const PollCard({super.key, required this.event, required this.timeline});

  final Event event;
  final Timeline timeline;

  @override
  State<PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<PollCard> {
  PollEventContent? _poll;
  bool _busy = false;

  Event get _event => widget.event;
  Room get _room => widget.event.room;

  @override
  void initState() {
    super.initState();
    try {
      _poll = _event.parsedPollEventContent;
    } catch (_) {
      _poll = null;
    }
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _loadResponses();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    super.dispose();
  }

  void _onReconnected() {
    if (mounted) _loadResponses();
  }

  Future<void> _loadResponses() async {
    try {
      await _event.fetchPollResponses(widget.timeline);
    } catch (_) {
      // Aggregated responses from sync still render even if this fails.
    }
    if (mounted) setState(() {});
  }

  Future<void> _vote(Set<String> mine, String answerId) async {
    final poll = _poll;
    if (poll == null || _busy) return;
    HapticFeedback.selectionClick();
    final max = poll.pollStartContent.maxSelections;
    final next = {...mine};
    if (max <= 1) {
      if (mine.length == 1 && mine.contains(answerId)) return;
      next
        ..clear()
        ..add(answerId);
    } else if (!next.remove(answerId)) {
      if (next.length >= max) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.pollMaxSelections(max))),
        );
        return;
      }
      next.add(answerId);
    }

    setState(() => _busy = true);
    try {
      await _event.answerPoll(next.toList());
      await _event.fetchPollResponses(widget.timeline);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _endPoll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.pollEndConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.pollEnd),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _event.endPoll();
      await _event.fetchPollResponses(widget.timeline);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final poll = _poll;
    if (poll == null) {
      return Text(_event.body, style: Theme.of(context).textTheme.bodyMedium);
    }
    final start = poll.pollStartContent;
    final responses = _event.getPollResponses(widget.timeline);
    final mine = responses[_room.client.userID] ?? const <String>{};
    final ended = _event.getPollHasBeenEnded(widget.timeline);
    final totals = <String, int>{
      for (final answer in start.answers) answer.id: 0,
    };
    for (final answers in responses.values) {
      for (final id in answers) {
        if (totals.containsKey(id)) totals[id] = totals[id]! + 1;
      }
    }
    final voters = responses.length;
    final canEnd =
        !ended && (_event.senderId == _room.client.userID || _room.canRedact);
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ended
              ? context.det.line
              : context.det.accent.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.poll_outlined, size: 16, color: context.det.accent),
              const SizedBox(width: 6),
              Text(
                ended ? context.l10n.pollEnded : context.l10n.poll,
                style: textTheme.labelSmall?.copyWith(
                  color: context.det.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            start.question.mText,
            style: textTheme.titleSmall?.copyWith(
              color: context.det.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          for (final answer in start.answers)
            _option(
              context,
              answer,
              count: totals[answer.id] ?? 0,
              voters: voters,
              selected: mine.contains(answer.id),
              multiple: start.maxSelections > 1,
              ended: ended,
              onTap: () => _vote(mine, answer.id),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(context.l10n.pollVotes(voters), style: textTheme.labelSmall),
              const Spacer(),
              if (_busy)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (canEnd)
                TextButton(
                  onPressed: _endPoll,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(context.l10n.pollEnd),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _option(
    BuildContext context,
    PollAnswer answer, {
    required int count,
    required int voters,
    required bool selected,
    required bool multiple,
    required bool ended,
    required VoidCallback onTap,
  }) {
    final fraction = voters == 0 ? 0.0 : count / voters;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: ended ? null : onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? context.det.accent : context.det.line,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fraction.clamp(0.0, 1.0),
                    child: ColoredBox(
                      color: context.det.accent.withValues(alpha: 0.14),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        multiple
                            ? (selected
                                  ? Icons.check_box
                                  : Icons.check_box_outline_blank)
                            : (selected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked),
                        size: 16,
                        color: selected
                            ? context.det.accent
                            : context.det.textDim,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          answer.mText,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: selected
                                    ? context.det.accent
                                    : context.det.text,
                              ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$count',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: context.det.textDim),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 34,
                        child: Text(
                          '${(fraction * 100).round()}%',
                          textAlign: TextAlign.right,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: context.det.textDim),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Poll composer with a question and 2-10 options.
Future<void> showCreatePollDialog({
  required BuildContext context,
  required Room room,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _CreatePollDialog(room: room),
  );
}

class _CreatePollDialog extends StatefulWidget {
  const _CreatePollDialog({required this.room});

  final Room room;

  @override
  State<_CreatePollDialog> createState() => _CreatePollDialogState();
}

class _CreatePollDialogState extends State<_CreatePollDialog> {
  final _question = TextEditingController();
  final _options = <TextEditingController>[
    TextEditingController(),
    TextEditingController(),
  ];
  bool _multiple = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _question.dispose();
    for (final option in _options) {
      option.dispose();
    }
    super.dispose();
  }

  void _addOption() {
    if (_options.length >= 10) return;
    setState(() => _options.add(TextEditingController()));
  }

  void _removeOption(int index) {
    if (_options.length <= 2) return;
    setState(() {
      _options.removeAt(index).dispose();
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final question = _question.text.trim();
    final answers = _options
        .map((controller) => controller.text.trim())
        .where((text) => text.isNotEmpty)
        .toList();
    if (question.isEmpty || answers.length < 2) {
      setState(() => _error = context.l10n.fillPollFields);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.room.startPoll(
        question: question,
        answers: [
          for (final answer in answers)
            PollAnswer(
              id: widget.room.client.generateUniqueTransactionId(),
              mText: answer,
            ),
        ],
        kind: PollKind.undisclosed,
        maxSelections: _multiple ? answers.length : 1,
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = context.l10n.actionFailed('$error'));
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.createPoll),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _question,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: context.l10n.pollQuestion,
                  hintText: context.l10n.pollQuestionHint,
                ),
              ),
              const SizedBox(height: 12),
              for (var index = 0; index < _options.length; index++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _options[index],
                          textInputAction: index == _options.length - 1
                              ? TextInputAction.done
                              : TextInputAction.next,
                          onSubmitted: index == _options.length - 1
                              ? (_) => _submit()
                              : null,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: context.l10n.pollOptionHint(index + 1),
                          ),
                        ),
                      ),
                      if (_options.length > 2)
                        IconButton(
                          onPressed: _busy ? null : () => _removeOption(index),
                          icon: const Icon(Icons.close, size: 18),
                          color: context.det.textDim,
                        ),
                    ],
                  ),
                ),
              TextButton.icon(
                onPressed: _busy ? null : _addOption,
                icon: const Icon(Icons.add, size: 18),
                label: Text(context.l10n.pollAddOption),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.pollMultiple),
                value: _multiple,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _multiple = value),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: context.det.danger, fontSize: 12),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(context.l10n.createPoll),
        ),
      ],
    );
  }
}
