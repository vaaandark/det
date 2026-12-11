import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../l10n/l10n.dart';
import '../../ui/det_switch.dart';
import '../../ui/theme.dart';

/// Manage Matrix `PushRuleKind.content` keyword notification & highlight rules.
class KeywordRulesPage extends StatefulWidget {
  const KeywordRulesPage({super.key, required this.client});

  final Client client;

  @override
  State<KeywordRulesPage> createState() => _KeywordRulesPageState();
}

class _KeywordRulesPageState extends State<KeywordRulesPage> {
  final _input = TextEditingController();
  List<PushRule> _rules = const [];
  bool _loading = true;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _load();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    _input.dispose();
    super.dispose();
  }

  void _onReconnected() {
    if (!mounted || _loading || _error == null) return;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ruleset = await widget.client.getPushRules();
      final custom = (ruleset.content ?? const <PushRule>[])
          .where((rule) => !rule.default$ && !rule.ruleId.startsWith('.m.'))
          .toList();
      if (!mounted) return;
      setState(() {
        _rules = custom;
        _loading = false;
      });
    } catch (error) {
      // Fall back to cached globalPushRules if offline.
      final cached =
          (widget.client.globalPushRules?.content ?? const <PushRule>[])
              .where((rule) => !rule.default$ && !rule.ruleId.startsWith('.m.'))
              .toList();
      if (!mounted) return;
      setState(() {
        _rules = cached;
        _error = cached.isEmpty ? error : null;
        _loading = false;
      });
    }
  }

  Future<void> _add() async {
    final keyword = _input.text.trim();
    if (keyword.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.client.setPushRule(PushRuleKind.content, keyword, [
        'notify',
        {'set_tweak': 'highlight'},
      ], pattern: keyword);
      _input.clear();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.keywordAdded)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(PushRule rule, bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.client.setPushRuleEnabled(
        PushRuleKind.content,
        rule.ruleId,
        enabled,
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(PushRule rule) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.client.deletePushRule(PushRuleKind.content, rule.ruleId);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.keywordRemoved)));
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
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: palette.ink,
      appBar: AppBar(
        title: Text(context.l10n.keywordNotifications),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: palette.line),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
              children: [
                Text(
                  context.l10n.keywordNotificationsHint,
                  style: textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        enabled: !_busy,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _add(),
                        decoration: InputDecoration(
                          hintText: context.l10n.keywordHint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: _busy ? null : _add,
                      child: Text(context.l10n.addKeyword),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (_loading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '$_error',
                      style: TextStyle(color: palette.danger),
                    ),
                  )
                else if (_rules.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.line),
                    ),
                    child: Center(
                      child: Text(
                        context.l10n.noKeywords,
                        style: textTheme.bodySmall,
                      ),
                    ),
                  )
                else
                  Material(
                    color: palette.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: palette.line),
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < _rules.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: palette.line),
                          ListTile(
                            leading: Icon(
                              Icons.alternate_email,
                              size: 18,
                              color: _rules[i].enabled
                                  ? palette.accent
                                  : palette.textDim,
                            ),
                            title: Text(
                              _rules[i].pattern ?? _rules[i].ruleId,
                              style: textTheme.bodyMedium,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                DetSwitch(
                                  value: _rules[i].enabled,
                                  onChanged: _busy
                                      ? null
                                      : (v) => _toggle(_rules[i], v),
                                ),
                                IconButton(
                                  tooltip: context.l10n.removeAttachment,
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: palette.danger,
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => _delete(_rules[i]),
                                ),
                              ],
                            ),
                          ),
                        ],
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
