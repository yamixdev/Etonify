part of 'subscriptions_page.dart';

class _AddSubscriptionLayout {
  _AddSubscriptionLayout(double width, TextScaler scaler)
    : stacked = width < 36 + scaler.scale(240),
      headerHeight = 78.0 + (scaler.scale(54) - 54).clamp(0.0, double.infinity),
      labelExtra = (scaler.scale(40) - 40).clamp(0, double.infinity).toDouble();

  static const horizontalPadding = 18.0;
  static const headerGap = 8.0;
  static const bottomGap = 16.0;
  static const groupGap = 12.0;
  static const actionGap = 4.0;
  final bool stacked;
  final double headerHeight;
  final double labelExtra;

  double get primaryHeight => (stacked ? 52 : 90) + labelExtra;
  double get secondaryHeight => 48 + labelExtra / 2;

  double quickHeight(double bottomPadding) =>
      headerHeight +
      headerGap +
      (stacked ? 3 * primaryHeight + 2 * actionGap : primaryHeight) +
      groupGap +
      (stacked ? 2 * secondaryHeight + actionGap : secondaryHeight) +
      bottomGap +
      bottomPadding;
}

class _AddSubscriptionSheet extends StatefulWidget {
  const _AddSubscriptionSheet({
    required this.onAdd,
    required this.layout,
    this.addingSource = false,
    this.addingToLocalList = false,
    required this.scrollController,
    required this.onClose,
    required this.onModeChanged,
    required this.onHeaderDragStart,
    required this.onHeaderDragUpdate,
    required this.onHeaderDragEnd,
  });

  final Future<bool> Function(_AddResult result) onAdd;
  final _AddSubscriptionLayout layout;
  final bool addingSource;
  final bool addingToLocalList;
  final ScrollController scrollController;
  final ValueChanged<bool> onClose;
  final ValueChanged<_AddSubscriptionSheetMode> onModeChanged;
  final ValueChanged<DragStartDetails> onHeaderDragStart;
  final ValueChanged<DragUpdateDetails> onHeaderDragUpdate;
  final ValueChanged<DragEndDetails> onHeaderDragEnd;

  @override
  State<_AddSubscriptionSheet> createState() => _AddSubscriptionSheetState();
}

enum _AddSubscriptionSheetMode { quick, manual }

class _AddSubscriptionSheetState extends State<_AddSubscriptionSheet> {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  final _customUserAgentController = TextEditingController();
  final _customHwidController = TextEditingController();
  late _AddSubscriptionSheetMode _mode = widget.addingToLocalList
      ? _AddSubscriptionSheetMode.manual
      : _AddSubscriptionSheetMode.quick;
  bool _busy = false;
  bool _useCustomUserAgent = false;
  bool _sendHwid = false;
  bool _useCustomHwid = false;
  bool _createLocalList = false;
  bool _quickAdd = false;
  int _autoRefreshMinutes = 360;
  String? _stage;
  bool _cancelRequested = false;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    _customUserAgentController.dispose();
    _customHwidController.dispose();
    super.dispose();
  }

  SubscriptionInfo? _manualRequestInfo() {
    final customUserAgent = _useCustomUserAgent
        ? _customUserAgentController.text.trim()
        : '';
    final customHwid =
        (_sendHwid || SubscriptionFetcher.sendHwidToProviders) && _useCustomHwid
        ? _customHwidController.text.trim()
        : '';
    if (customUserAgent.isEmpty && !_sendHwid && customHwid.isEmpty) {
      return null;
    }
    return SubscriptionInfo(
      customUserAgent: customUserAgent.isEmpty ? null : customUserAgent,
      requireHwid: _sendHwid,
      customHwid: customHwid.isEmpty ? null : customHwid,
    );
  }

  void _setError(String message) {
    setState(() {
      _busy = false;
      _stage = null;
    });
    AppNotice.show(context, message, tone: AppNoticeTone.error);
  }

  Future<void> _submitResult(
    _AddResult result, {
    bool keepCurrentStage = false,
  }) async {
    if (_busy && !keepCurrentStage) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    if (!keepCurrentStage) {
      setState(() {
        _busy = true;
        _stage = l10n.addSubscriptionImporting;
      });
    } else {
      setState(() {
        _stage = l10n.addSubscriptionImporting;
      });
    }
    try {
      final added = await widget.onAdd(
        result.withCancellation(() => _cancelRequested),
      );
      if (!mounted) {
        return;
      }
      if (!added) {
        setState(() {
          _busy = false;
          _stage = null;
        });
        return;
      }
      setState(
        () => _stage = widget.addingSource
            ? l10n.sourceAdded
            : l10n.addSubscriptionDone,
      );
      await Future<void>.delayed(const Duration(milliseconds: 260));
      if (mounted) {
        widget.onClose(true);
      }
    } on SubscriptionImportCancelledException {
      if (mounted && !_cancelRequested) {
        setState(() {
          _busy = false;
          _stage = null;
        });
      }
    } on _LocalizedSubscriptionPageError catch (e) {
      if (mounted) {
        _setError(e.message);
      }
    } catch (e) {
      if (mounted) {
        _setError(subscriptionErrorMessage(e, l10n));
      }
    }
  }

  void _submit() {
    final input = _urlController.text.trim();
    final name = _nameController.text.trim();
    if (widget.addingToLocalList) {
      if (input.isEmpty) {
        _setError(AppLocalizations.of(context).localListContentRequired);
        return;
      }
      unawaited(
        _submitResult(
          _AddResult.file(name: '', fileContent: input, sourceName: null),
        ),
      );
      return;
    }
    if (_createLocalList) {
      if (name.isEmpty) {
        _setError(AppLocalizations.of(context).localListNameRequired);
        return;
      }
      unawaited(
        _submitResult(
          _AddResult.file(
            name: name,
            fileContent: input,
            sourceName: null,
            createLocalList: true,
            quickAdd: _quickAdd,
          ),
        ),
      );
      return;
    }
    if (input.isEmpty) {
      _setError(AppLocalizations.of(context).invalidUrl);
      return;
    }
    if (HappCryptoLinkDecoder.isSupportedSubscriptionUrl(input)) {
      unawaited(
        _submitResult(
          _AddResult.url(
            input,
            name,
            requestInfo: _manualRequestInfo(),
            autoRefreshMinutes: _autoRefreshMinutes,
          ),
        ),
      );
      return;
    }
    unawaited(
      _submitResult(
        _AddResult.file(
          name: name,
          fileContent: input,
          sourceName: 'manual import',
        ),
      ),
    );
  }

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    _urlController.text = text;
    _urlController.selection = TextSelection.collapsed(offset: text.length);
  }

  Future<void> _importFromClipboard() async {
    if (_busy) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _stage = l10n.addSubscriptionReadingClipboard;
    });
    final data = await Clipboard.getData('text/plain');
    if (!mounted) {
      return;
    }
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _setError(l10n.clipboardEmpty);
      return;
    }
    final name = _nameController.text.trim();
    if (HappCryptoLinkDecoder.isSupportedSubscriptionUrl(text)) {
      await _submitResult(
        _AddResult.url(text, name, autoRefreshMinutes: _autoRefreshMinutes),
        keepCurrentStage: true,
      );
      return;
    }
    await _submitResult(
      _AddResult.file(name: name, fileContent: text, sourceName: 'clipboard'),
      keepCurrentStage: true,
    );
  }

  Future<void> _scanQr() async {
    if (_busy) {
      return;
    }
    FocusScope.of(context).unfocus();
    final scannedUrl = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _SubscriptionQrScannerPage()),
    );
    if (!mounted || scannedUrl == null || scannedUrl.isEmpty) return;
    if (!isSupportedSubscriptionQrContent(scannedUrl)) {
      _setError(AppLocalizations.of(context).invalidQrSubscription);
      return;
    }
    if (!HappCryptoLinkDecoder.isSupportedSubscriptionUrl(scannedUrl)) {
      await _submitResult(
        _AddResult.file(
          name: _nameController.text.trim(),
          fileContent: scannedUrl,
          sourceName: 'QR',
        ),
      );
      return;
    }
    await _submitResult(
      _AddResult.url(
        scannedUrl,
        _nameController.text.trim(),
        autoRefreshMinutes: _autoRefreshMinutes,
      ),
    );
  }

  Future<void> _pickFile() async {
    if (_busy) {
      return;
    }
    FocusScope.of(context).unfocus();
    final l10n = AppLocalizations.of(context);
    try {
      final file = await FilePicker.pickFile();
      if (!mounted || file == null) return;
      _cancelRequested = false;
      setState(() {
        _busy = true;
        _stage = l10n.addSubscriptionReadingFile;
      });
      final content = await readSubscriptionFile(file);
      if (!mounted || _cancelRequested) return;
      if (content.contains(EtonifyBackupService.settingsMagic)) {
        _setError(l10n.backupUseSettingsImport);
        return;
      }
      await _submitResult(
        _AddResult.file(
          name: _nameController.text.trim(),
          fileContent: content,
          sourceName: file.name,
        ),
        keepCurrentStage: true,
      );
    } catch (error) {
      AppLogStore.warning(
        'subscription',
        'Selected subscription file could not be read: '
            '${error.runtimeType}: $error',
      );
      if (mounted && !_cancelRequested) {
        _setError(l10n.invalidSubscriptionFile);
      }
    }
  }

  void _cancelAndClose() {
    _cancelRequested = true;
    widget.onClose(false);
  }

  void _showManual() {
    if (_busy) {
      return;
    }
    setState(() {
      _mode = _AddSubscriptionSheetMode.manual;
    });
    widget.onModeChanged(_mode);
  }

  void _showQuick() {
    if (_busy || _mode == _AddSubscriptionSheetMode.quick) {
      return;
    }
    setState(() {
      _mode = _AddSubscriptionSheetMode.quick;
    });
    widget.onModeChanged(_mode);
  }

  Future<void> _showHelp() {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsDocumentationPage.importGuide(),
      ),
    );
  }

  String _formatRefreshInterval(AppLocalizations l10n, int minutes) {
    if (minutes <= 0) {
      return l10n.disabledLabel;
    }
    if (minutes % (60 * 24) == 0) {
      return l10n.refreshIntervalDaysShort(minutes ~/ (60 * 24));
    }
    if (minutes % 60 == 0) {
      return l10n.refreshIntervalHoursShort(minutes ~/ 60);
    }
    return l10n.refreshIntervalMinutesShort(minutes);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final localMode = _createLocalList || widget.addingToLocalList;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mediaQuery = MediaQuery.of(context);
    final bottomPadding =
        mediaQuery.padding.bottom + mediaQuery.viewInsets.bottom;
    final layout = widget.layout;
    final headerHeight = layout.headerHeight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final quickContentHeight = layout.quickHeight(bottomPadding);
        final contentCanScroll =
            _mode == _AddSubscriptionSheetMode.manual ||
            quickContentHeight > constraints.maxHeight + .5;
        return PopScope(
          canPop:
              _mode == _AddSubscriptionSheetMode.quick ||
              widget.addingToLocalList ||
              _busy,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) {
              _cancelRequested = true;
              return;
            }
            if (!didPop && !_busy) {
              _showQuick();
            }
          },
          child: Stack(
            children: [
              SingleChildScrollView(
                controller: widget.scrollController,
                physics: contentCanScroll
                    ? null
                    : const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  _AddSubscriptionLayout.horizontalPadding,
                  headerHeight + _AddSubscriptionLayout.headerGap,
                  _AddSubscriptionLayout.horizontalPadding,
                  _AddSubscriptionLayout.bottomGap + bottomPadding,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedSwitcher(
                      duration: _kSubscriptionSheetAnimationDuration,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeOutCubic,
                      layoutBuilder: (currentChild, previousChildren) =>
                          currentChild ?? const SizedBox.shrink(),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: RepaintBoundary(child: child),
                      ),
                      child: _busy
                          ? _AddSubscriptionLoadingCard(
                              key: const ValueKey('loading'),
                              stage: _stage ?? l10n.addSubscriptionImporting,
                            )
                          : _mode == _AddSubscriptionSheetMode.quick
                          ? _AddSubscriptionQuickOptions(
                              key: const ValueKey('quick'),
                              layout: layout,
                              onScanQr: _scanQr,
                              onClipboard: _importFromClipboard,
                              onPickFile: _pickFile,
                              onManual: _showManual,
                              onHelp: _showHelp,
                            )
                          : _AddSubscriptionManualCard(
                              key: const ValueKey('manual'),
                              createLocalList: _createLocalList,
                              addingToLocalList: widget.addingToLocalList,
                              quickAdd: _quickAdd,
                              onLocalListChanged:
                                  widget.addingSource ||
                                      widget.addingToLocalList
                                  ? null
                                  : (value) {
                                      setState(() => _createLocalList = value);
                                    },
                              onQuickAddChanged: (value) {
                                setState(() => _quickAdd = value);
                              },
                              urlController: _urlController,
                              nameController: _nameController,
                              customUserAgentController:
                                  _customUserAgentController,
                              customHwidController: _customHwidController,
                              contentLabel: widget.addingToLocalList
                                  ? l10n.localListPasteContentLabel
                                  : _createLocalList
                                  ? l10n.localListContentLabel
                                  : l10n.subscriptionUrlOrContent,
                              contentHint: localMode
                                  ? null
                                  : l10n.subscriptionUrlOrContentHint,
                              nameLabel: _createLocalList
                                  ? l10n.localListNameLabel
                                  : l10n.subscriptionName,
                              customUserAgentLabel: l10n.customUserAgentTitle,
                              customUserAgentSubtitle:
                                  l10n.customUserAgentSubtitle,
                              userAgentHint:
                                  SubscriptionFetcher.defaultUserAgent,
                              sendHwidLabel: l10n.sendHwidTitle,
                              sendHwidSubtitle:
                                  SubscriptionFetcher.sendHwidToProviders
                                  ? l10n.sendHwidGlobalEnabledSubtitle
                                  : l10n.sendHwidSubtitle,
                              customHwidLabel: l10n.customHwidTitle,
                              customHwidSubtitle: l10n.customHwidSubtitle,
                              customHwidSwitchLabel: l10n.useCustomHwidTitle,
                              customHwidSwitchSubtitle:
                                  l10n.useCustomHwidSubtitle,
                              pasteTooltip: l10n.pasteAction,
                              addLabel: l10n.add,
                              autoUpdateLabel: l10n.autoUpdateTitle,
                              autoUpdateValue: l10n.refreshesEvery(
                                _formatRefreshInterval(
                                  l10n,
                                  _autoRefreshMinutes,
                                ),
                              ),
                              autoRefreshMinutes: _autoRefreshMinutes,
                              formatAutoRefreshOption: (minutes) =>
                                  _formatRefreshInterval(l10n, minutes),
                              useCustomUserAgent: _useCustomUserAgent,
                              sendHwid:
                                  _sendHwid ||
                                  SubscriptionFetcher.sendHwidToProviders,
                              useCustomHwid: _useCustomHwid,
                              onPasteUrl: _pasteUrl,
                              onSubmit: _submit,
                              onUseCustomUserAgentChanged: (value) {
                                setState(() => _useCustomUserAgent = value);
                              },
                              onSendHwidChanged: (value) {
                                setState(() {
                                  _sendHwid = value;
                                  if (!value) {
                                    _useCustomHwid = false;
                                  }
                                });
                              },
                              onUseCustomHwidChanged: (value) {
                                setState(() => _useCustomHwid = value);
                              },
                              onAutoRefreshMinutesChanged: (value) {
                                setState(() => _autoRefreshMinutes = value);
                              },
                            ),
                    ),
                  ],
                ),
              ),
              Align(
                alignment: Alignment.topCenter,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragStart: widget.onHeaderDragStart,
                  onVerticalDragUpdate: widget.onHeaderDragUpdate,
                  onVerticalDragEnd: widget.onHeaderDragEnd,
                  child: SizedBox(
                    height: headerHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            cs.surface,
                            cs.surface.withValues(alpha: .97),
                            cs.surface.withValues(alpha: .0),
                          ],
                          stops: const [0, .78, 1],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          18,
                          8,
                          8,
                          0,
                        ),
                        child: Column(
                          children: [
                            const AppBottomSheetDragHandle(),
                            const Gap(6),
                            Expanded(
                              child: Row(
                                children: [
                                  if (_mode ==
                                          _AddSubscriptionSheetMode.manual &&
                                      !widget.addingToLocalList)
                                    IconButton(
                                      tooltip: MaterialLocalizations.of(
                                        context,
                                      ).backButtonTooltip,
                                      onPressed: _busy ? null : _showQuick,
                                      icon: const Icon(
                                        Icons.arrow_back_rounded,
                                      ),
                                    ),
                                  Expanded(
                                    child: Text(
                                      _mode == _AddSubscriptionSheetMode.quick
                                          ? widget.addingSource
                                                ? l10n.addProfileSource
                                                : l10n.addSubscriptionQuickTitle
                                          : l10n.addSubscriptionManual,
                                      maxLines: 2,
                                      style: theme.textTheme.titleLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0,
                                          ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: l10n.close,
                                    onPressed: _cancelAndClose,
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AddSubscriptionQuickOptions extends StatelessWidget {
  const _AddSubscriptionQuickOptions({
    super.key,
    required this.layout,
    required this.onScanQr,
    required this.onClipboard,
    required this.onPickFile,
    required this.onManual,
    required this.onHelp,
  });

  final _AddSubscriptionLayout layout;
  final VoidCallback onScanQr;
  final VoidCallback onClipboard;
  final VoidCallback onPickFile;
  final VoidCallback onManual;
  final VoidCallback onHelp;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final primary = [
      (Icons.qr_code_scanner_rounded, l10n.sourceScanQr, onScanQr),
      (
        Icons.content_paste_rounded,
        l10n.addSubscriptionFromClipboard,
        onClipboard,
      ),
      (Icons.add_rounded, l10n.addSubscriptionManual, onManual),
    ];

    Widget group(List<Widget> buttons) => Flex(
      direction: layout.stacked ? Axis.vertical : Axis.horizontal,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: _AddSubscriptionLayout.actionGap,
      children: layout.stacked
          ? buttons
          : [for (final button in buttons) Expanded(child: button)],
    );

    Widget secondary(IconData icon, String label, VoidCallback onPressed) =>
        OutlinedButton.icon(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(icon, size: 20),
          label: Text(label, textAlign: TextAlign.center),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: layout.stacked ? null : layout.primaryHeight,
          child: group([
            for (final (index, (icon, label, onPressed)) in primary.indexed)
              SizedBox(
                height: layout.primaryHeight,
                child: _AddSubscriptionAction(
                  icon: icon,
                  title: label,
                  onPressed: onPressed,
                  stacked: layout.stacked,
                  first: index == 0,
                  last: index == primary.length - 1,
                ),
              ),
          ]),
        ),
        const Gap(_AddSubscriptionLayout.groupGap),
        SizedBox(
          height: layout.stacked ? null : layout.secondaryHeight,
          child: group([
            SizedBox(
              height: layout.secondaryHeight,
              child: secondary(
                Icons.file_open_rounded,
                l10n.importFromFile,
                onPickFile,
              ),
            ),
            SizedBox(
              height: layout.secondaryHeight,
              child: secondary(
                Icons.help_outline_rounded,
                l10n.subscriptionImportHelpAction,
                onHelp,
              ),
            ),
          ]),
        ),
      ],
    );
  }
}

class _AddSubscriptionAction extends StatelessWidget {
  const _AddSubscriptionAction({
    required this.icon,
    required this.title,
    required this.onPressed,
    required this.stacked,
    required this.first,
    required this.last,
  });

  final IconData icon;
  final String title;
  final VoidCallback onPressed;
  final bool stacked;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    const outer = Radius.circular(22);
    const inner = Radius.circular(8);
    final radius = BorderRadiusDirectional.only(
      topStart: first ? outer : inner,
      topEnd: (stacked ? first : last) ? outer : inner,
      bottomStart: (stacked ? last : first) ? outer : inner,
      bottomEnd: last ? outer : inner,
    );
    final label = Text(
      title,
      textAlign: stacked ? TextAlign.start : TextAlign.center,
    );
    return FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        padding: stacked
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 6)
            : const EdgeInsets.fromLTRB(8, 12, 8, 6),
        shape: RoundedRectangleBorder(borderRadius: radius),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: stacked
          ? Row(
              children: [
                Icon(icon, size: 24),
                const Gap(12),
                Expanded(child: label),
              ],
            )
          : Column(
              children: [
                Icon(icon, size: 24),
                const Gap(6),
                Flexible(child: label),
              ],
            ),
    );
  }
}

class _AddSubscriptionLoadingCard extends StatelessWidget {
  const _AddSubscriptionLoadingCard({super.key, required this.stage});

  final String stage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AppLoadingIndicator(size: 28, color: cs.primary),
                const Gap(12),
                Expanded(
                  child: Text(
                    stage,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const Gap(16),
            const AppLinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

class _AddSubscriptionManualCard extends StatelessWidget {
  const _AddSubscriptionManualCard({
    super.key,
    required this.createLocalList,
    required this.addingToLocalList,
    required this.quickAdd,
    required this.onLocalListChanged,
    required this.onQuickAddChanged,
    required this.urlController,
    required this.nameController,
    required this.customUserAgentController,
    required this.customHwidController,
    required this.contentLabel,
    required this.contentHint,
    required this.nameLabel,
    required this.customUserAgentLabel,
    required this.customUserAgentSubtitle,
    required this.userAgentHint,
    required this.sendHwidLabel,
    required this.sendHwidSubtitle,
    required this.customHwidLabel,
    required this.customHwidSubtitle,
    required this.customHwidSwitchLabel,
    required this.customHwidSwitchSubtitle,
    required this.pasteTooltip,
    required this.addLabel,
    required this.autoUpdateLabel,
    required this.autoUpdateValue,
    required this.autoRefreshMinutes,
    required this.formatAutoRefreshOption,
    required this.useCustomUserAgent,
    required this.sendHwid,
    required this.useCustomHwid,
    required this.onPasteUrl,
    required this.onSubmit,
    required this.onUseCustomUserAgentChanged,
    required this.onSendHwidChanged,
    required this.onUseCustomHwidChanged,
    required this.onAutoRefreshMinutesChanged,
  });

  final TextEditingController urlController;
  final TextEditingController nameController;
  final TextEditingController customUserAgentController;
  final TextEditingController customHwidController;
  final String contentLabel;
  final String? contentHint;
  final bool createLocalList;
  final bool addingToLocalList;
  final bool quickAdd;
  final ValueChanged<bool>? onLocalListChanged;
  final ValueChanged<bool> onQuickAddChanged;
  final String nameLabel;
  final String customUserAgentLabel;
  final String customUserAgentSubtitle;
  final String userAgentHint;
  final String sendHwidLabel;
  final String sendHwidSubtitle;
  final String customHwidLabel;
  final String customHwidSubtitle;
  final String customHwidSwitchLabel;
  final String customHwidSwitchSubtitle;
  final String pasteTooltip;
  final String addLabel;
  final String autoUpdateLabel;
  final String autoUpdateValue;
  final int autoRefreshMinutes;
  final String Function(int minutes) formatAutoRefreshOption;
  final bool useCustomUserAgent;
  final bool sendHwid;
  final bool useCustomHwid;
  final VoidCallback onPasteUrl;
  final VoidCallback onSubmit;
  final ValueChanged<bool> onUseCustomUserAgentChanged;
  final ValueChanged<bool> onSendHwidChanged;
  final ValueChanged<bool> onUseCustomHwidChanged;
  final ValueChanged<int> onAutoRefreshMinutesChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: cs.outlineVariant.withValues(alpha: .36)),
    );
    final focusedFieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: cs.primary, width: 1.4),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(
                      contentLabel,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ),
                const Gap(8),
                IconButton.filledTonal(
                  tooltip: pasteTooltip,
                  onPressed: onPasteUrl,
                  icon: const Icon(Icons.content_paste_rounded),
                ),
              ],
            ),
            const Gap(4),
            Semantics(
              label: contentLabel,
              child: TextField(
                controller: urlController,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                textAlign: TextAlign.start,
                textAlignVertical: TextAlignVertical.top,
                autocorrect: false,
                enableSuggestions: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  hintText: contentHint,
                  hintMaxLines: 3,
                  contentPadding: const EdgeInsetsDirectional.fromSTEB(
                    16,
                    14,
                    16,
                    14,
                  ),
                  filled: true,
                  fillColor: cs.surfaceContainerLowest,
                  border: fieldBorder,
                  enabledBorder: fieldBorder,
                  focusedBorder: focusedFieldBorder,
                ),
              ),
            ),
            if (onLocalListChanged != null) ...[
              const Gap(4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.localListLabel),
                value: createLocalList,
                onChanged: onLocalListChanged,
              ),
            ],
            if (!addingToLocalList) ...[
              const Gap(10),
              TextField(
                controller: nameController,
                textInputAction: TextInputAction.done,
                inputFormatters: [noNewlineInputFormatter],
                decoration: InputDecoration(
                  isDense: true,
                  labelText: nameLabel,
                  prefixIcon: const Icon(Icons.label_outline_rounded),
                  filled: true,
                  fillColor: cs.surfaceContainerLowest,
                  border: fieldBorder,
                  enabledBorder: fieldBorder,
                  focusedBorder: focusedFieldBorder,
                ),
                onSubmitted: (_) => onSubmit(),
              ),
            ],
            const Gap(12),
            if (createLocalList)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.localListQuickAddLabel),
                subtitle: Text(l10n.localListQuickAddDescription),
                value: quickAdd,
                onChanged: (value) => onQuickAddChanged(value ?? false),
              ),
            if (!createLocalList && !addingToLocalList) ...[
              Container(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: .36),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            autoUpdateLabel,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            autoUpdateValue,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                    const Gap(10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final minutes in _kAutoRefreshOptions)
                          ChoiceChip(
                            label: Text(formatAutoRefreshOption(minutes)),
                            selected: autoRefreshMinutes == minutes,
                            onSelected: (_) =>
                                onAutoRefreshMinutesChanged(minutes),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Gap(8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tune_rounded),
                title: Text(
                  customUserAgentLabel,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                subtitle: Text('$customUserAgentSubtitle · HWID'),
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(customUserAgentLabel),
                    subtitle: Text(customUserAgentSubtitle),
                    value: useCustomUserAgent,
                    onChanged: onUseCustomUserAgentChanged,
                  ),
                  if (useCustomUserAgent) ...[
                    TextField(
                      controller: customUserAgentController,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [noNewlineInputFormatter],
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: customUserAgentLabel,
                        hintText: userAgentHint,
                        prefixIcon: const Icon(Icons.badge_outlined),
                        filled: true,
                        fillColor: cs.surfaceContainerLowest,
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: focusedFieldBorder,
                      ),
                      onSubmitted: (_) => onSubmit(),
                    ),
                    const Gap(8),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(sendHwidLabel),
                    subtitle: Text(sendHwidSubtitle),
                    value: sendHwid,
                    onChanged: SubscriptionFetcher.sendHwidToProviders
                        ? null
                        : onSendHwidChanged,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(customHwidSwitchLabel),
                    subtitle: Text(customHwidSwitchSubtitle),
                    value: sendHwid && useCustomHwid,
                    onChanged: sendHwid ? onUseCustomHwidChanged : null,
                  ),
                  if (sendHwid && useCustomHwid) ...[
                    TextField(
                      controller: customHwidController,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [noNewlineInputFormatter],
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: customHwidLabel,
                        helperText: customHwidSubtitle,
                        prefixIcon: const Icon(Icons.fingerprint_rounded),
                        filled: true,
                        fillColor: cs.surfaceContainerLowest,
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: focusedFieldBorder,
                      ),
                      onSubmitted: (_) => onSubmit(),
                    ),
                    const Gap(8),
                  ],
                ],
              ),
            ],
            const Gap(14),
            FilledButton.icon(
              onPressed: onSubmit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.add_rounded),
              label: Text(addLabel),
            ),
          ],
        ),
      ),
    );
  }
}
