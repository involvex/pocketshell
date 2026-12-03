import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:provider/provider.dart';
import 'package:xterm/xterm.dart';
import '../models/home_toolbar_action.dart';
import '../providers/app_lock_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/ssh_provider.dart';
import '../widgets/log_viewer.dart';
import '../widgets/host_key_dialog.dart';
import '../widgets/keyboard_interactive_dialog.dart';
import '../widgets/profile_manager.dart';
import '../widgets/key_manager.dart';
import '../widgets/keyboard_shortcut_bar.dart';
import '../widgets/connection_modal.dart';
import '../widgets/network_discovery.dart';
import '../widgets/ai_command_overlay.dart';
import '../widgets/ctrl_button_panel.dart';
import '../widgets/snippet_button_panel.dart';
import '../widgets/sftp_browser.dart';
import '../widgets/port_forwards_sheet.dart';
import '../widgets/terminal_search_bar.dart';
import '../screens/settings_screen.dart';
import '../screens/snippet_config_screen.dart';
import '../screens/agents_tab.dart';
import '../services/share_clone_handler.dart';
import '../services/share_intent_service.dart';
import '../services/share_upload_handler.dart';
import '../services/widget_launch_handler.dart';
import '../constants/agents.dart';
import '../constants/cloud_ai.dart';
import '../utils/error_redaction.dart';
import '../utils/terminal_clipboard.dart';
import '../utils/terminal_style_builder.dart';
import '../utils/terminal_themes.dart';
import '../utils/enter_mapping_input_handler.dart';
import '../utils/terminal_enter_mapping.dart';
import '../widgets/terminal_pinch_zoom.dart';
import '../widgets/terminal_selection_handles.dart';
import '../widgets/terminal_selection_input_guard.dart';
import '../widgets/terminal_selection_shield.dart';
import '../widgets/session_health_sheet.dart';
import '../widgets/terminal_selection_toolbar.dart';
import '../utils/terminal_scrollback_share.dart';

enum AppTab { client, agents, logs }

enum _TerminalOptionsAction { fullscreen, accessory, sftp, forwards }

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.pendingLaunch,
    this.pendingShareText,
    this.pendingShareFiles = const <SharedFile>[],
    this.initialTab = AppTab.client,
  });

  final WidgetLaunchAction? pendingLaunch;
  final String? pendingShareText;
  final List<SharedFile> pendingShareFiles;
  final AppTab initialTab;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late AppTab _selectedTab = _resolveInitialTab(widget.initialTab);
  bool _isFullScreen = false;
  bool _agentsChatOpen = false;
  bool _accessoryVisible = true;
  StreamSubscription<Uri?>? _widgetClickSub;
  StreamSubscription<String>? _shareSub;
  StreamSubscription<List<SharedFile>>? _shareFilesSub;
  final FocusNode _keyboardFocusNode = FocusNode();
  final GlobalKey<AgentsTabState> _agentsTabKey = GlobalKey<AgentsTabState>();
  SSHProvider? _ssh;

  void _toggleAccessory() {
    setState(() => _accessoryVisible = !_accessoryVisible);
  }

  @override
  void initState() {
    super.initState();
    _bindSshUiHooks();
    _loadConfig();
    if (!kIsWeb && Platform.isAndroid) {
      _widgetClickSub = HomeWidget.widgetClicked.listen(_onWidgetClicked);
      ShareIntentService.ensureListening();
      _shareSub = ShareIntentService.incoming.listen(_onSharedText);
      _shareFilesSub = ShareIntentService.incomingFiles.listen(_onSharedFiles);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keyboardFocusNode.requestFocus();
    });
  }

  void _bindSshUiHooks() {
    final ssh = Provider.of<SSHProvider>(context, listen: false);
    _ssh = ssh;
    ssh.onVerifyHostKeyPrompt =
        (prompt) => showUnknownHostKeyDialog(context, prompt);
    ssh.onHostKeyMismatch = ({
      required String host,
      required int port,
      required String expectedFingerprint,
      required String presentedFingerprint,
    }) {
      if (!mounted) return;
      // ignore: unawaited_futures
      showHostKeyChangedWarning(
        context,
        host: host,
        port: port,
        expectedFingerprint: expectedFingerprint,
        presentedFingerprint: presentedFingerprint,
      );
    };
    ssh.onUserInfoRequest = (request) {
      if (!mounted) {
        return Future<List<String>?>.value(null);
      }
      return showKeyboardInteractiveDialog(context, request);
    };
  }

  @override
  void dispose() {
    unawaited(_widgetClickSub?.cancel());
    unawaited(_shareSub?.cancel());
    unawaited(_shareFilesSub?.cancel());
    _keyboardFocusNode.dispose();
    final ssh = _ssh;
    if (ssh != null) {
      ssh.onVerifyHostKeyPrompt = null;
      ssh.onHostKeyMismatch = null;
      ssh.onUserInfoRequest = null;
    }
    super.dispose();
  }

  Future<void> _loadConfig() async {
    final ssh = Provider.of<SSHProvider>(context, listen: false);
    await ssh.loadConfig();
    if (!mounted) {
      return;
    }
    final pending = widget.pendingLaunch;
    if (pending != null) {
      await WidgetLaunchHandler.execute(
        context,
        pending,
        onTabSelected: _selectTab,
      );
    }
    if (!mounted) {
      return;
    }
    final List<SharedFile> shareFiles = widget.pendingShareFiles;
    if (shareFiles.isNotEmpty) {
      await ShareUploadHandler.execute(
        context,
        shareFiles,
        onTabSelected: _selectTab,
      );
      return;
    }
    final shareText = widget.pendingShareText;
    if (shareText != null && shareText.trim().isNotEmpty) {
      await ShareCloneHandler.execute(
        context,
        shareText,
        onTabSelected: _selectTab,
      );
    }
  }

  static AppTab _resolveInitialTab(AppTab tab) {
    if (!kAgentsEnabled && tab == AppTab.agents) {
      return AppTab.client;
    }
    return tab;
  }

  void _selectTab(AppTab tab) {
    if (!mounted) {
      return;
    }
    final AppTab resolved = _resolveInitialTab(tab);
    setState(() => _selectedTab = resolved);
  }

  void _onWidgetClicked(Uri? uri) {
    final action = WidgetLaunchHandler.parseUri(uri);
    if (action == null || !mounted) {
      return;
    }
    // ignore: unawaited_futures
    WidgetLaunchHandler.execute(
      context,
      action,
      onTabSelected: _selectTab,
    );
  }

  void _onSharedText(String text) {
    if (!mounted || text.trim().isEmpty) {
      return;
    }
    // ignore: unawaited_futures
    ShareIntentService.clearSharedText();
    // ignore: unawaited_futures
    ShareCloneHandler.execute(
      context,
      text,
      onTabSelected: _selectTab,
    );
  }

  void _onSharedFiles(List<SharedFile> files) {
    if (!mounted || files.isEmpty) {
      return;
    }
    // ignore: unawaited_futures
    ShareIntentService.clearSharedFiles();
    // ignore: unawaited_futures
    ShareUploadHandler.execute(
      context,
      files,
      onTabSelected: _selectTab,
    );
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      final ctrl = HardwareKeyboard.instance.isControlPressed;

      if (ctrl && event.logicalKey == LogicalKeyboardKey.keyN) {
        _showConnectionModal();
      } else if (ctrl && event.logicalKey == LogicalKeyboardKey.keyP) {
        _showProfileManager();
      } else if (ctrl && event.logicalKey == LogicalKeyboardKey.keyD) {
        _showNetworkDiscovery();
      } else if (ctrl && event.logicalKey == LogicalKeyboardKey.keyK) {
        _showKeyManager();
      }
    }
  }

  void _showConnectionModal() async {
    final ssh = Provider.of<SSHProvider>(context, listen: false);

    // If we have a last session saved, try quick-connect using it.
    if (ssh.lastSession != null) {
      final session = ssh.lastSession!;

      // Show a small progress dialog while connecting
      // ignore: unawaited_futures
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const AlertDialog(
          backgroundColor: Color(0xFF16213E),
          content: Row(
            children: [
              SizedBox(
                  width: 24, height: 24, child: CircularProgressIndicator()),
              SizedBox(width: 16),
              Text('Connecting...'),
            ],
          ),
        ),
      );

      try {
        await ssh.connectClient(
          host: session.host,
          port: session.port,
          username: session.username,
          password: session.password ?? '',
          startupCommand: session.startupCommand,
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(redactErrorForDisplay(e)),
              backgroundColor: Colors.red,
            ),
          );
        }
      } finally {
        if (mounted) Navigator.of(context).pop();
      }

      return;
    }

    // No last session — show the connection modal so the user can enter details.
    // ignore: unawaited_futures
    showDialog<void>(
      context: context,
      builder: (context) => const ConnectionModal(),
    );
  }

  void _showProfileManager() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const ProfileManager(),
    );
  }

  void _showNetworkDiscovery() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const NetworkDiscoverySheet(),
    );
  }

  void _showKeyManager() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const KeyManager(),
    );
  }

  void _showSnippetConfig() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const SnippetConfigScreen()),
    );
  }

  void _handleTerminalOptionsAction(
    BuildContext context,
    SSHProvider ssh,
    _TerminalOptionsAction action,
  ) {
    switch (action) {
      case _TerminalOptionsAction.fullscreen:
        setState(() => _isFullScreen = !_isFullScreen);
      case _TerminalOptionsAction.accessory:
        _toggleAccessory();
      case _TerminalOptionsAction.sftp:
        if (ssh.activeSession == null || !ssh.activeSession!.isConnected) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Connect to a session first')),
          );
          return;
        }
        final sessionId = ssh.activeSessionId!;
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('SFTP')),
              body: SftpBrowser(sessionId: sessionId),
            ),
          ),
        );
      case _TerminalOptionsAction.forwards:
        if (ssh.activeSession == null || !ssh.activeSession!.isConnected) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Connect to a session first')),
          );
          return;
        }
        showModalBottomSheet<void>(
          context: context,
          builder: (_) => const PortForwardsSheet(),
        );
    }
  }

  void _handleToolbarAction(HomeToolbarAction action) {
    switch (action) {
      case HomeToolbarAction.connect:
        _showConnectionModal();
      case HomeToolbarAction.profiles:
        _showProfileManager();
      case HomeToolbarAction.snippets:
        _showSnippetConfig();
      case HomeToolbarAction.discovery:
        _showNetworkDiscovery();
      case HomeToolbarAction.keys:
        _showKeyManager();
    }
  }

  List<Widget> _buildAppBarActions(SettingsProvider settings) {
    final List<HomeToolbarAction> unpinned = HomeToolbarActionX.displayOrder
        .where((HomeToolbarAction action) =>
            !settings.isToolbarActionPinned(action))
        .toList();

    final List<Widget> actions = <Widget>[
      Consumer<SSHProvider>(
        builder: (context, ssh, child) {
          if (ssh.sessions.any((s) => s.isConnected) &&
              _selectedTab == AppTab.client) {
            // Kept to two slots so narrow phones don't hit a RenderFlex
            // overflow: disconnect + a terminal-options menu.
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ssh.activeSession?.isConnected ?? false)
                  IconButton(
                    icon:
                        const Icon(Icons.power_settings_new, color: Colors.red),
                    tooltip: 'Disconnect',
                    onPressed: () async {
                      final active = ssh.activeSession;
                      if (active != null) {
                        await ssh.disconnectSession(active.id);
                      }
                    },
                  ),
                PopupMenuButton<_TerminalOptionsAction>(
                  tooltip: 'Terminal options',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (action) =>
                      _handleTerminalOptionsAction(context, ssh, action),
                  itemBuilder: (context) =>
                      <PopupMenuEntry<_TerminalOptionsAction>>[
                    CheckedPopupMenuItem<_TerminalOptionsAction>(
                      value: _TerminalOptionsAction.fullscreen,
                      checked: _isFullScreen,
                      child: Text(
                        _isFullScreen ? 'Exit Full Screen' : 'Full Screen',
                      ),
                    ),
                    CheckedPopupMenuItem<_TerminalOptionsAction>(
                      value: _TerminalOptionsAction.accessory,
                      checked: _accessoryVisible,
                      child: Text(
                        _accessoryVisible
                            ? 'Hide accessory panels'
                            : 'Show accessory panels',
                      ),
                    ),
                    const PopupMenuItem<_TerminalOptionsAction>(
                      value: _TerminalOptionsAction.sftp,
                      child: ListTile(
                        leading: Icon(Icons.folder_open),
                        title: Text('SFTP Browser'),
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    const PopupMenuItem<_TerminalOptionsAction>(
                      value: _TerminalOptionsAction.forwards,
                      child: ListTile(
                        leading: Icon(Icons.swap_horiz),
                        title: Text('Port forwards'),
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
              ],
            );
          }
          return const SizedBox.shrink();
        },
      ),
      Consumer<AppLockProvider>(
        builder: (context, lock, _) {
          if (!lock.enabled) {
            return const SizedBox.shrink();
          }
          return IconButton(
            icon: const Icon(Icons.lock_outline),
            tooltip: 'Lock now',
            onPressed: lock.lockNow,
          );
        },
      ),
    ];

    for (final HomeToolbarAction action in HomeToolbarActionX.displayOrder) {
      if (!settings.isToolbarActionPinned(action)) {
        continue;
      }
      actions.add(
        IconButton(
          icon: Icon(action.icon),
          tooltip: action.tooltip,
          onPressed: () => _handleToolbarAction(action),
        ),
      );
    }

    if (unpinned.isNotEmpty) {
      actions.add(
        PopupMenuButton<HomeToolbarAction>(
          tooltip: 'More',
          onSelected: _handleToolbarAction,
          itemBuilder: (BuildContext context) =>
              unpinned.map((HomeToolbarAction action) {
            return PopupMenuItem<HomeToolbarAction>(
              value: action,
              child: ListTile(
                leading: Icon(action.icon),
                title: Text(action.label),
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
            );
          }).toList(),
        ),
      );
    }

    actions.add(
      IconButton(
        icon: const Icon(Icons.settings),
        tooltip: 'Settings',
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const SettingsScreen()),
          );
        },
      ),
    );

    return actions;
  }

  static List<AppTab> get _tabs => <AppTab>[
        AppTab.client,
        if (kAgentsEnabled) AppTab.agents,
        AppTab.logs,
      ];

  bool _isMobilePlatform() {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// Top shortcut chips duplicate the bottom accessory keyboard while a
  /// Client session is connected on mobile.
  bool _shouldShowShortcutBar(SSHProvider ssh) {
    if (_isFullScreen) return false;
    if (!_isMobilePlatform()) return true;
    final clientAccessoryVisible = _selectedTab == AppTab.client &&
        _accessoryVisible &&
        ssh.sessions.any((s) => s.isConnected);
    return !clientAccessoryVisible;
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, child) {
        return Selector<SSHProvider, bool>(
          selector: (_, ssh) => ssh.sessions.any((s) => s.isConnected),
          builder: (context, anyConnected, child) {
            final ssh = context.read<SSHProvider>();
            final List<AppTab> tabs = _tabs;
            final navIndex =
                tabs.indexOf(_selectedTab).clamp(0, tabs.length - 1);

            // Automatically exit full screen if no sessions are connected
            if (_isFullScreen && !anyConnected) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() => _isFullScreen = false);
              });
            }

            final shouldDelegateAgentsBack = kAgentsEnabled &&
                _selectedTab == AppTab.agents &&
                _agentsChatOpen;

            return PopScope(
              canPop: !shouldDelegateAgentsBack,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && shouldDelegateAgentsBack) {
                  _agentsTabKey.currentState?.handleBack();
                }
              },
              child: KeyboardListener(
                focusNode: _keyboardFocusNode,
                onKeyEvent: _handleKeyEvent,
                child: Scaffold(
                  appBar: AppBar(
                    actions: _buildAppBarActions(settings),
                  ),
                  bottomNavigationBar: _isFullScreen
                      ? null
                      : NavigationBar(
                          selectedIndex: navIndex,
                          onDestinationSelected: (index) {
                            setState(() {
                              _selectedTab = tabs[index];
                            });
                          },
                          destinations: tabs.map((tab) {
                            return switch (tab) {
                              AppTab.client => const NavigationDestination(
                                  icon: Icon(Icons.computer),
                                  label: 'Client',
                                ),
                              AppTab.agents => const NavigationDestination(
                                  icon: Icon(Icons.smart_toy),
                                  label: 'Agents',
                                ),
                              AppTab.logs => const NavigationDestination(
                                  icon: Icon(Icons.article),
                                  label: 'Logs',
                                ),
                            };
                          }).toList(),
                        ),
                  body: Column(
                    children: [
                      // On mobile Client, the bottom CtrlButtonPanel already has
                      // Tab/arrows/Ctrl keys — hide the top bar to avoid duplicates.
                      if (_shouldShowShortcutBar(ssh))
                        const KeyboardShortcutBar(),
                      Expanded(
                        child: IndexedStack(
                          index: navIndex,
                          children: <Widget>[
                            ClientTab(
                              isFullScreen: _isFullScreen,
                              accessoryVisible: _accessoryVisible,
                            ),
                            if (kAgentsEnabled)
                              AgentsTab(
                                key: _agentsTabKey,
                                onChatOpenChanged: (open) {
                                  if (_agentsChatOpen != open) {
                                    setState(() => _agentsChatOpen = open);
                                  }
                                },
                              ),
                            const LogViewer(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class ClientTab extends StatefulWidget {
  final bool isFullScreen;
  final bool accessoryVisible;
  const ClientTab({
    required this.isFullScreen,
    required this.accessoryVisible,
    super.key,
  });

  @override
  State<ClientTab> createState() => _ClientTabState();
}

class _ClientTabState extends State<ClientTab> {
  final Map<String, TerminalController> _controllers =
      <String, TerminalController>{};
  final Map<String, GlobalKey<TerminalViewState>> _terminalViewKeys =
      <String, GlobalKey<TerminalViewState>>{};
  final Map<String, ScrollController> _scrollControllers =
      <String, ScrollController>{};
  bool _searchVisible = false;
  bool _aiOverlayVisible = false;
  final Map<String, EnterMappingInputHandler> _enterHandlers =
      <String, EnterMappingInputHandler>{};

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final scrollController in _scrollControllers.values) {
      scrollController.dispose();
    }
    super.dispose();
  }

  GlobalKey<TerminalViewState> _viewKeyFor(String sessionId) {
    return _terminalViewKeys.putIfAbsent(
      sessionId,
      () => GlobalKey<TerminalViewState>(),
    );
  }

  ScrollController _scrollControllerFor(String sessionId) {
    return _scrollControllers.putIfAbsent(
      sessionId,
      ScrollController.new,
    );
  }

  TerminalController _controllerFor(
    String sessionId,
    bool sendMouseTaps,
  ) {
    final existing = _controllers[sessionId];
    if (existing != null) {
      existing.setPointerInputs(
        sendMouseTaps
            ? const PointerInputs({PointerInput.tap})
            : const PointerInputs.none(),
      );
      return existing;
    }
    final controller = TerminalController(
      pointerInputs: sendMouseTaps
          ? const PointerInputs({PointerInput.tap})
          : const PointerInputs.none(),
    );
    _controllers[sessionId] = controller;
    return controller;
  }

  void _applyEnterMapping(Terminal terminal, TerminalEnterSends mapping) {
    final existing = _enterHandlers[identityHashCode(terminal).toString()];
    if (existing != null) {
      existing.mapping = mapping;
      terminal.inputHandler = existing;
      return;
    }
    final handler = EnterMappingInputHandler(mapping: mapping);
    _enterHandlers[identityHashCode(terminal).toString()] = handler;
    terminal.inputHandler = handler;
  }

  Widget _buildSessionTabBar(BuildContext context) {
    return Consumer<SSHProvider>(builder: (context, ssh, child) {
      final ColorScheme colors = Theme.of(context).colorScheme;
      final sessions = ssh.sessions;
      final chips = sessions.map((s) {
        final isActive = ssh.activeSessionId == s.id;
        return Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GestureDetector(
            onLongPress: () {
              // ignore: unawaited_futures
              showSessionHealthSheet(context, s);
            },
            child: InputChip(
              selected: isActive,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              labelPadding: const EdgeInsets.only(left: 2, right: 4),
              selectedColor: colors.primary.withValues(alpha: 0.22),
              side: BorderSide(
                color: isActive ? colors.primary : colors.outlineVariant,
              ),
              avatar: CircleAvatar(
                radius: 4,
                backgroundColor:
                    s.isConnected ? Colors.greenAccent : colors.error,
              ),
              label: Text(
                s.name,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                  color: isActive ? colors.primary : null,
                ),
              ),
              onPressed: () => ssh.switchActiveSession(s.id),
              deleteIcon: Icon(
                Icons.close,
                size: 16,
                color: isActive ? colors.primary : colors.onSurfaceVariant,
              ),
              onDeleted: () => ssh.removeSession(s.id),
            ),
          ),
        );
      }).toList();

      chips.add(
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: ActionChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            label: Icon(Icons.add, size: 18, color: colors.primary),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (c) => const ConnectionModal(),
            ),
          ),
        ),
      );

      final hasConnectedSession = ssh.sessions.any((s) => s.isConnected);
      final active = ssh.activeSession;

      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 4, 2),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: chips),
              ),
            ),
            if (hasConnectedSession && active != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.ios_share),
                tooltip: 'Share scrollback',
                onPressed: () {
                  // ignore: unawaited_futures
                  shareTerminalScrollback(
                    context,
                    active.terminal,
                    sessionName: active.name,
                  );
                },
              ),
            if (hasConnectedSession)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.search,
                  color: _searchVisible ? colors.primary : null,
                ),
                tooltip: _searchVisible
                    ? 'Close terminal search'
                    : 'Find in terminal',
                onPressed: () =>
                    setState(() => _searchVisible = !_searchVisible),
              ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<SSHProvider, SettingsProvider>(
      builder: (context, ssh, settings, child) {
        ssh.setTerminalEnterSends(settings.terminalEnterSends);

        final activeIds = ssh.sessions.map((s) => s.id).toSet();
        _controllers.removeWhere((id, controller) {
          if (activeIds.contains(id)) {
            return false;
          }
          controller.dispose();
          return true;
        });
        _terminalViewKeys.removeWhere((id, _) => !activeIds.contains(id));
        _scrollControllers.removeWhere((id, scrollController) {
          if (activeIds.contains(id)) {
            return false;
          }
          scrollController.dispose();
          return true;
        });

        final terminalTheme = settings.appTheme == AppTheme.hacker &&
                settings.terminalColorTheme == TerminalColorTheme.standard
            ? TerminalColorTheme.hacker.toTerminalTheme()
            : settings.terminalColorTheme.toTerminalTheme();

        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            children: <Widget>[
              if (!widget.isFullScreen) _buildSessionTabBar(context),
              if (_searchVisible &&
                  ssh.activeSession != null &&
                  ssh.activeSession!.isConnected)
                TerminalSearchBar(
                  key: ValueKey('search-${ssh.activeSession!.id}'),
                  terminal: ssh.activeSession!.terminal,
                  controller: _controllerFor(
                    ssh.activeSession!.id,
                    settings.sendMouseTaps,
                  ),
                  onClose: () => setState(() => _searchVisible = false),
                ),
              if (kCloudAiEnabled &&
                  _aiOverlayVisible &&
                  ssh.activeSession != null &&
                  ssh.activeSession!.isConnected)
                AiCommandOverlay(
                  onClose: () => setState(() => _aiOverlayVisible = false),
                ),
              Expanded(
                child: Consumer<SSHProvider>(builder: (context, ssh, child) {
                  final active = ssh.activeSession;
                  if (active == null) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Icon(
                              Icons.terminal,
                              size: 56,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No session',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Connect to a saved profile to open a terminal.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (c) => const ConnectionModal(),
                              ),
                              icon: const Icon(Icons.add),
                              label: const Text('Connect'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  if (!active.isConnected) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text('Not connected'),
                          if (active.lastError != null) ...[
                            const SizedBox(height: 12),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 24),
                              child: Text(
                                active.lastError!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.red.shade300,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              FilledButton.icon(
                                onPressed: () async {
                                  try {
                                    await ssh.connectSession(active.id);
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text('Reconnect failed: $e'),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(Icons.refresh),
                                label: const Text('Reconnect'),
                              ),
                              const SizedBox(width: 16),
                              OutlinedButton.icon(
                                onPressed: () => ssh.removeSession(active.id),
                                icon: const Icon(Icons.close),
                                label: const Text('Close'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.red,
                                  side: const BorderSide(color: Colors.red),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }

                  _applyEnterMapping(
                    active.terminal,
                    settings.terminalEnterSends,
                  );
                  final controller = _controllerFor(
                    active.id,
                    settings.sendMouseTaps,
                  );

                  final ScrollController scrollController =
                      _scrollControllerFor(active.id);

                  Future<void> pasteFromClipboard() async {
                    final text = await TerminalClipboard.readText();
                    if (text == null) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Clipboard is empty'),
                          ),
                        );
                      }
                      return;
                    }
                    ssh.sendString(text);
                  }

                  return TerminalSelectionInputGuard(
                    controller: controller,
                    child: Container(
                      color: terminalTheme.background,
                      child: Builder(
                        builder: (context) {
                          final GlobalKey<TerminalViewState> viewKey =
                              _viewKeyFor(active.id);
                          Widget terminalStack = Stack(
                            children: <Widget>[
                              TerminalView(
                                key: viewKey,
                                active.terminal,
                                controller: controller,
                                scrollController: scrollController,
                                padding: const EdgeInsets.all(8),
                                theme: terminalTheme,
                                textStyle:
                                    TerminalStyleBuilder.buildTerminalStyle(
                                  settings,
                                ),
                                autoResize: true,
                                onSecondaryTapDown: (_, __) {
                                  active.terminal.keyInput(
                                    TerminalKey.f10,
                                    shift: true,
                                  );
                                },
                              ),
                              TerminalSelectionShield(
                                viewKey: viewKey,
                                terminal: active.terminal,
                                controller: controller,
                              ),
                              Positioned.fill(
                                child: TerminalSelectionHandles(
                                  viewKey: viewKey,
                                  terminal: active.terminal,
                                  controller: controller,
                                  scrollController: scrollController,
                                ),
                              ),
                              Positioned.fill(
                                child: TerminalSelectionToolbar(
                                  viewKey: viewKey,
                                  terminal: active.terminal,
                                  controller: controller,
                                  scrollController: scrollController,
                                  onPaste: pasteFromClipboard,
                                ),
                              ),
                            ],
                          );

                          if (settings.terminalPinchToZoom) {
                            terminalStack = TerminalPinchZoom(
                              fontSize: settings.terminalFontSize,
                              minFontSize:
                                  SettingsProvider.kTerminalFontSizeMin,
                              maxFontSize:
                                  SettingsProvider.kTerminalFontSizeMax,
                              onChanged: (size) {
                                settings.setTerminalFontSize(
                                  size,
                                  persist: false,
                                );
                              },
                              onCommit: settings.setTerminalFontSize,
                              child: terminalStack,
                            );
                          }

                          return terminalStack;
                        },
                      ),
                    ),
                  );
                }),
              ),
              if (ssh.sessions.any((s) => s.isConnected) &&
                  widget.accessoryVisible)
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  alignment: Alignment.topCenter,
                  child: _AccessoryArea(
                    theme: Theme.of(context),
                    ssh: ssh,
                    terminal: ssh.activeSession?.terminal,
                    controller: ssh.activeSessionId == null
                        ? null
                        : _controllerFor(
                            ssh.activeSessionId!,
                            settings.sendMouseTaps,
                          ),
                    onAiGenerate: kCloudAiEnabled
                        ? () => setState(() => _aiOverlayVisible = true)
                        : null,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Renders the snippet + ctrl button panels. The snippet panel collapses to
/// a single chip when toggled off, letting AnimatedSize shrink the area.
class _AccessoryArea extends StatelessWidget {
  const _AccessoryArea({
    required this.theme,
    required this.ssh,
    this.onAiGenerate,
    this.terminal,
    this.controller,
  });

  final ThemeData theme;
  final SSHProvider ssh;
  final VoidCallback? onAiGenerate;
  final Terminal? terminal;
  final TerminalController? controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          const SnippetButtonPanel(),
          CtrlButtonPanel(
            onAiGenerate: onAiGenerate,
            terminal: terminal,
            controller: controller,
          ),
        ],
      ),
    );
  }
}
