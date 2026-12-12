part of 'room_list_page.dart';

extension _RoomListMenus on _RoomListPageState {
  Future<void> _toggleNotifications() async {
    if (_togglingNotifications) return;
    _togglingNotifications = true;
    try {
      if (DetNotifications.isEnabled) {
        await DetNotifications.setEnabled(false);
        if (!mounted) return;
        DetToast.show(context, context.l10n.notificationsOff);
      } else {
        final ok = await DetNotifications.setEnabled(true);
        if (!mounted) return;
        if (ok) {
          DetToast.show(context, context.l10n.notificationsOn);
        } else {
          DetToast.show(
            context,
            context.l10n.notificationsDenied,
            isError: true,
            actionLabel: DetNotifications.canOpenSystemNotificationSettings
                ? context.l10n.openSystemSettings
                : null,
            onAction: DetNotifications.canOpenSystemNotificationSettings
                ? () => unawaited(
                    DetNotifications.openSystemNotificationSettings(),
                  )
                : null,
          );
        }
      }
      if (mounted) _updateState(() {});
    } finally {
      _togglingNotifications = false;
    }
  }

  String _themeName(BuildContext context, DetThemeId id) => switch (id) {
    DetThemeId.lime => context.l10n.themeLime,
    DetThemeId.graphite => context.l10n.themeGraphite,
    DetThemeId.violet => context.l10n.themeViolet,
    DetThemeId.sunset => context.l10n.themeSunset,
  };

  Future<void> _showAppearance() async {
    final settings = widget.settings;
    final desktop = isDesktopUi(context);
    Widget buildBody(BuildContext sheetContext) {
      return ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final brightness = switch (settings.themeMode) {
            ThemeMode.light => Brightness.light,
            ThemeMode.dark => Brightness.dark,
            ThemeMode.system => MediaQuery.platformBrightnessOf(sheetContext),
          };
          final theme = DetTheme.build(
            settings.themeId,
            brightness,
            platform: defaultTargetPlatform,
          );
          // The route captures the theme that was active when it opened, so
          // rebuild the sheet/dialog with the live theme as the user picks one.
          return Theme(
            data: theme,
            child: Builder(
              builder: (inner) {
                final palette = inner.det;
                final textTheme = Theme.of(inner).textTheme;
                return Container(
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: desktop
                        ? BorderRadius.circular(16)
                        : const BorderRadius.vertical(top: Radius.circular(28)),
                    border: desktop
                        ? Border.all(color: palette.line)
                        : Border(top: BorderSide(color: palette.line)),
                  ),
                  child: SafeArea(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        desktop ? 18 : 12,
                        20,
                        22,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!desktop) ...[
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: palette.line,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                          ] else ...[
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    inner.l10n.appearance,
                                    style: textTheme.titleLarge,
                                  ),
                                ),
                                IconButton(
                                  tooltip: inner.l10n.close,
                                  onPressed: () => Navigator.pop(sheetContext),
                                  icon: const Icon(Icons.close, size: 18),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          Text(
                            inner.l10n.brightness,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ThemeMode>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: ThemeMode.system,
                                  label: Text(inner.l10n.systemBrightness),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.light,
                                  label: Text(inner.l10n.lightTheme),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.dark,
                                  label: Text(inner.l10n.darkTheme),
                                ),
                              ],
                              selected: {settings.themeMode},
                              onSelectionChanged: (value) {
                                settings.setThemeMode(value.first);
                              },
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            inner.l10n.chatLayout,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ChatLayout>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: ChatLayout.bubble,
                                  icon: const Icon(
                                    Icons.chat_bubble_outline,
                                    size: 16,
                                  ),
                                  label: Text(inner.l10n.chatLayoutBubble),
                                ),
                                ButtonSegment(
                                  value: ChatLayout.stream,
                                  icon: const Icon(
                                    Icons.view_agenda_outlined,
                                    size: 16,
                                  ),
                                  label: Text(inner.l10n.chatLayoutStream),
                                ),
                              ],
                              selected: {settings.chatLayout},
                              onSelectionChanged: (value) {
                                settings.setChatLayout(value.first);
                              },
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            inner.l10n.fontSize,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<double>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: 0.88,
                                  label: Text(inner.l10n.fontSizeSmall),
                                ),
                                ButtonSegment(
                                  value: 1.0,
                                  label: Text(inner.l10n.fontSizeNormal),
                                ),
                                ButtonSegment(
                                  value: 1.12,
                                  label: Text(inner.l10n.fontSizeLarge),
                                ),
                                ButtonSegment(
                                  value: 1.26,
                                  label: Text(inner.l10n.fontSizeExtraLarge),
                                ),
                              ],
                              selected: {
                                [0.88, 1.0, 1.12, 1.26].reduce(
                                  (a, b) =>
                                      (settings.fontScale - a).abs() <=
                                          (settings.fontScale - b).abs()
                                      ? a
                                      : b,
                                ),
                              },
                              onSelectionChanged: (value) {
                                settings.setFontScale(value.first);
                              },
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            inner.l10n.colorTheme,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              for (
                                var i = 0;
                                i < DetThemeId.values.length;
                                i++
                              ) ...[
                                if (i > 0) const SizedBox(width: 10),
                                Expanded(
                                  child: _ThemeSwatchCard(
                                    label: _themeName(
                                      inner,
                                      DetThemeId.values[i],
                                    ),
                                    preview: DetTheme.palette(
                                      DetThemeId.values[i],
                                      brightness,
                                    ),
                                    selected:
                                        settings.themeId ==
                                        DetThemeId.values[i],
                                    onTap: () =>
                                        settings.setTheme(DetThemeId.values[i]),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      );
    }

    if (desktop) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 28,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: buildBody(dialogContext),
          ),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      builder: buildBody,
    );
  }

  Future<void> _showLanguage() async {
    final settings = widget.settings;
    final desktop = isDesktopUi(context);
    await showAdaptiveSheet<void>(
      context: context,
      desktopMaxWidth: 360,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Widget item(Locale? locale, String label) => ListTile(
            title: Text(label),
            trailing: settings.locale?.languageCode == locale?.languageCode
                ? Icon(Icons.check, color: context.det.accent, size: 20)
                : null,
            onTap: () {
              settings.setLocale(locale);
              setSheetState(() {});
            },
          );
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(20, desktop ? 16 : 0, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.language,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (desktop)
                        IconButton(
                          tooltip: context.l10n.close,
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(Icons.close, size: 18),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ),
                item(null, context.l10n.languageSystem),
                item(const Locale('zh'), context.l10n.chinese),
                item(const Locale('en'), context.l10n.english),
                const SizedBox(height: 12),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showAccounts() async {
    await showAdaptiveSheet<void>(
      context: context,
      desktopMaxWidth: 400,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(
            0,
            isDesktopUi(sheetContext) ? 8 : 0,
            0,
            12,
          ),
          children: [
            ListTile(
              leading: Icon(Icons.person_outline, color: context.det.accent),
              title: Text(context.l10n.profile),
              onTap: () {
                Navigator.pop(sheetContext);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilePage(client: widget.client),
                  ),
                );
              },
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                context.l10n.accounts,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final account in widget.accounts)
              ListTile(
                leading: account.id == widget.activeAccountId
                    ? UserAvatar(
                        client: widget.client,
                        userId: account.userId,
                        displayName: account.userId.replaceFirst('@', ''),
                        avatarUrl: _ownAvatarUrl(),
                        size: 38,
                        radius: 12,
                      )
                    : InitialAvatar(
                        id: account.userId,
                        label: account.userId.replaceFirst('@', ''),
                        size: 38,
                        radius: 12,
                      ),
                title: Text(
                  account.userId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  account.homeserver,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: account.id == widget.activeAccountId
                    ? Icon(Icons.check, color: context.det.accent, size: 20)
                    : null,
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (account.id != widget.activeAccountId) {
                    widget.onSwitchAccount(account);
                  }
                },
              ),
            const Divider(),
            ListTile(
              leading: Icon(
                Icons.add_circle_outline,
                color: context.det.accent,
              ),
              title: Text(context.l10n.addAccount),
              onTap: () {
                Navigator.pop(sheetContext);
                widget.onAddAccount();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.logoutConfirmTitle),
        content: Text(context.l10n.logoutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.logout),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await LiveLocationController.instance.stopAll();
      await widget.client.logout();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.logoutFailed('$error'));
    }
  }

  Future<void> _maybeCheckStartupUpdate() async {
    if (_RoomListPageState._startupUpdateChecked || !widget.client.isLogged()) {
      return;
    }
    _RoomListPageState._startupUpdateChecked = true;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    try {
      final info = await AppUpdater.checkForUpdate(widget.client);
      if (!mounted) return;
      if (info.hasUpdate) {
        _updateState(() => _availableUpdate = info);
        if (widget.settings.skippedUpdateTag != info.latestTag) {
          await AppUpdateDialog.show(
            context,
            info: info,
            settings: widget.settings,
          );
        }
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('room_list_page:2420', e, s);
      // Silent startup check: never bother user on transient offline failures.
    }
  }

  Future<void> _checkUpdatesManually() async {
    if (_checkingUpdates) return;
    _updateState(() => _checkingUpdates = true);
    DetToast.show(
      context,
      context.l10n.checkingUpdates,
      duration: const Duration(seconds: 2),
    );
    try {
      final info = await AppUpdater.checkForUpdate(widget.client);
      if (!mounted) return;
      DetToast.dismiss();
      if (info.hasUpdate) {
        _updateState(() => _availableUpdate = info);
        await AppUpdateDialog.show(
          context,
          info: info,
          settings: widget.settings,
        );
      } else {
        DetToast.show(context, context.l10n.upToDate(detVersion));
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(
        context,
        context.l10n.updateCheckFailed('$error'),
        isError: true,
      );
    } finally {
      if (mounted) _updateState(() => _checkingUpdates = false);
    }
  }

  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DetMark(size: 48),
            const SizedBox(height: 14),
            const DetWordmark(size: 26),
            const SizedBox(height: 6),
            Text(
              'v$detVersion',
              style: TextStyle(color: context.det.textDim, fontSize: 12),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.aboutBody,
              textAlign: TextAlign.center,
              style: TextStyle(color: context.det.textDim, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _checkUpdatesManually();
            },
            child: Text(context.l10n.checkForUpdates),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.ok),
          ),
        ],
      ),
    );
  }

  Future<void> _showMainMenu({required bool wide}) async {
    Widget buildContent(BuildContext sheetContext, {required bool isDialog}) {
      final palette = sheetContext.det;
      final textTheme = Theme.of(sheetContext).textTheme;
      final userId = widget.client.userID ?? '';
      final displayName = userId.isNotEmpty
          ? (widget.client.userID?.localpart ?? userId)
          : 'det';

      void runAfterClose(VoidCallback action) {
        Navigator.pop(sheetContext);
        action();
      }

      Widget iconBadge(IconData icon, {bool danger = false}) {
        final boxSize = isDialog ? 28.0 : 32.0;
        return Container(
          width: boxSize,
          height: boxSize,
          decoration: BoxDecoration(
            color: danger
                ? palette.danger.withValues(alpha: 0.12)
                : palette.inkSoft,
            borderRadius: BorderRadius.circular(isDialog ? 8 : 9),
            border: Border.all(
              color: danger
                  ? palette.danger.withValues(alpha: 0.25)
                  : palette.line,
            ),
          ),
          child: Icon(
            icon,
            size: isDialog ? 15.5 : 17,
            color: danger ? palette.danger : palette.accent,
          ),
        );
      }

      Widget menuRow({
        required IconData icon,
        required String title,
        VoidCallback? onTap,
        Widget? trailing,
        bool danger = false,
      }) {
        return InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: isDialog ? 6 : 9,
            ),
            child: Row(
              children: [
                iconBadge(icon, danger: danger),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: danger ? palette.danger : palette.text,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                trailing ??
                    Icon(Icons.chevron_right, size: 18, color: palette.textDim),
              ],
            ),
          ),
        );
      }

      Widget groupCard(List<Widget> rows) {
        return Material(
          color: palette.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: palette.line),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 58, color: palette.line),
                rows[i],
              ],
            ],
          ),
        );
      }

      return StatefulBuilder(
        builder: (context, setSheetState) {
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isDialog ? 460 : double.infinity,
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.94,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isDialog)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 10, 0),
                    child: Row(
                      children: [
                        const DetWordmark(size: 19),
                        const Spacer(),
                        IconButton(
                          tooltip: sheetContext.l10n.close,
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: Icon(
                            Icons.close,
                            size: 19,
                            color: palette.textDim,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      isDialog ? 4 : 2,
                      16,
                      isDialog ? 12 : 24,
                    ),
                    children: [
                      // Account card: Profile + Switch account.
                      Container(
                        padding: EdgeInsets.all(isDialog ? 10 : 12),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: palette.line),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => runAfterClose(
                                  () => Navigator.of(this.context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          ProfilePage(client: widget.client),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    UserAvatar(
                                      client: widget.client,
                                      userId: userId,
                                      displayName: displayName,
                                      avatarUrl: _ownAvatarUrl(),
                                      size: 40,
                                      radius: 12,
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.titleSmall,
                                          ),
                                          if (userId.isNotEmpty)
                                            Text(
                                              userId,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.labelSmall,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => runAfterClose(_showAccounts),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                ),
                              ),
                              child: Text(sheetContext.l10n.switchAccount),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        menuRow(
                          icon: Icons.palette_outlined,
                          title: sheetContext.l10n.appearance,
                          onTap: () => runAfterClose(_showAppearance),
                        ),
                        menuRow(
                          icon: Icons.translate,
                          title: sheetContext.l10n.language,
                          onTap: () => runAfterClose(_showLanguage),
                        ),
                        if (DetProxy.isSupported)
                          menuRow(
                            icon: Icons.lan_outlined,
                            title: sheetContext.l10n.proxySettings,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.settings.proxyMode !=
                                    ProxyMode.system)
                                  Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.accent.withValues(
                                        alpha: 0.14,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      widget.settings.proxyMode ==
                                              ProxyMode.custom
                                          ? sheetContext.l10n.proxyModeCustom
                                          : sheetContext.l10n.proxyModeDirect,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ),
                                Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                  color: palette.textDim,
                                ),
                              ],
                            ),
                            onTap: () => runAfterClose(
                              () => showProxySettingsDialog(
                                context: this.context,
                                settings: widget.settings,
                                probeUri: widget.client.homeserver,
                              ),
                            ),
                          ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        ValueListenableBuilder<bool>(
                          valueListenable: DetNotifications.enabledNotifier,
                          builder: (context, liveNotificationsOn, _) {
                            return menuRow(
                              icon: liveNotificationsOn
                                  ? Icons.notifications_active_outlined
                                  : Icons.notifications_off_outlined,
                              title: liveNotificationsOn
                                  ? sheetContext.l10n.turnOffNotifications
                                  : sheetContext.l10n.turnOnNotifications,
                              onTap: () async {
                                HapticFeedback.selectionClick();
                                await _toggleNotifications();
                                setSheetState(() {});
                              },
                              trailing: DetSwitch(
                                value: liveNotificationsOn,
                                interactive: false,
                              ),
                            );
                          },
                        ),
                        menuRow(
                          icon: Icons.alternate_email,
                          title: sheetContext.l10n.keywordNotifications,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    KeywordRulesPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                        if (PushService.supported)
                          menuRow(
                            icon: Icons.bolt_outlined,
                            title: sheetContext.l10n.unifiedPush,
                            onTap: () => runAfterClose(
                              () => Navigator.of(this.context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const UnifiedPushPage(),
                                ),
                              ),
                            ),
                          ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        menuRow(
                          icon: Icons.shield_outlined,
                          title: sheetContext.l10n.securityTitle,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    SecurityPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                        menuRow(
                          icon: Icons.person_off_outlined,
                          title: sheetContext.l10n.ignoredUsers,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    IgnoredUsersPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        menuRow(
                          icon: Icons.code,
                          title: sheetContext.l10n.devTools,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    DevToolsPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                        menuRow(
                          icon: Icons.system_update_alt_rounded,
                          title: sheetContext.l10n.checkForUpdates,
                          trailing: _availableUpdate != null
                              ? Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.accent.withValues(
                                      alpha: 0.16,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    _availableUpdate!.latestTag,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: palette.accent,
                                    ),
                                  ),
                                )
                              : null,
                          onTap: () => runAfterClose(_checkUpdatesManually),
                        ),
                        menuRow(
                          icon: Icons.info_outline,
                          title: sheetContext.l10n.aboutDet,
                          onTap: () => runAfterClose(_showAbout),
                        ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 10),
                      Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: palette.danger.withValues(alpha: 0.3),
                          ),
                        ),
                        child: menuRow(
                          icon: Icons.logout,
                          title: sheetContext.l10n.logout,
                          danger: true,
                          trailing: const SizedBox.shrink(),
                          onTap: () => runAfterClose(_logout),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    if (wide || isDesktopUi(context)) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
          backgroundColor: dialogContext.det.ink,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 16,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: dialogContext.det.line),
          ),
          child: buildContent(dialogContext, isDialog: true),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.ink,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) =>
          SafeArea(child: buildContent(sheetContext, isDialog: false)),
    );
  }
}
