import 'dart:async';
import 'dart:ui' show AppExitResponse, AppExitType;

// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show DefaultMaterialLocalizations, Localizations;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

import 'context_menu_integration.dart';
import 'features/settings/models/setting.dart';
import 'features/settings/models/solarized_themes.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/terminal/models/terminal_workspace_snapshot.dart';
import 'features/terminal/providers/terminal_tabs_provider.dart';
import 'features/terminal/screens/terminal_screen.dart';
import 'features/terminal/services/terminal_session_store.dart';
import 'features/terminal/services/terminal_workspace_persistence.dart';
import 'features/update/widgets/update_prompt.dart';

/// 根 Navigator，供没有 [BuildContext] 的入口（如 macOS 应用菜单）打开对话框。
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// 启动自动检查更新全进程只触发一次；后续新建窗口的 TerminalApp 不再重复检查。
bool _startupUpdateChecked = false;

/// 应用根组件。
///
/// 终端区域由 ghostty_dart_flutter 自绘，其余可见界面使用 veltrix_ui 组件。
class TerminalApp extends StatefulWidget {
  const TerminalApp({
    super.key,
    this.tabs,
    this.createInitialTab = true,
    this.navigatorKey,
    this.initialWorkingDirectory,
    this.restoredWorkspace,
    this.sessionStore,
  });

  /// 多窗口时由窗口协调层提供；单窗口时由本组件创建。
  final TerminalTabsProvider? tabs;

  /// 新窗口只有在明确需要首个标签时才创建。
  final bool createInitialTab;

  final GlobalKey<NavigatorState>? navigatorKey;

  /// 冷启动右键菜单带入的目录，作为首个终端的起始目录。
  final String? initialWorkingDirectory;

  /// 上次退出时保存的工作区；单窗口模式据此恢复标签。
  final TerminalWorkspaceSnapshot? restoredWorkspace;

  /// 终端列表存储；单窗口模式由本组件持有并写入。
  final TerminalSessionStore? sessionStore;

  @override
  State<TerminalApp> createState() => _TerminalAppState();
}

class _TerminalAppState extends State<TerminalApp> with WidgetsBindingObserver {
  late final SettingsProvider _settings;
  late final TerminalTabsProvider _tabs;
  late final GlobalKey<NavigatorState> _navigatorKey;
  bool _ownsTabs = false;
  TerminalWorkspacePersistence? _persistence;
  bool _restoredInitialTabs = false;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings = context.read<SettingsProvider>();
    _navigatorKey = widget.navigatorKey ?? rootNavigatorKey;
    _ownsTabs = widget.tabs == null;
    final restoredWindow = _firstRestorableWindow(widget.restoredWorkspace);
    _restoredInitialTabs = restoredWindow != null;
    _tabs =
        widget.tabs ??
        TerminalTabsProvider(
          theme: _settings.terminalThemeFor(_resolvedBrightness()),
          initialWorkingDirectory: widget.initialWorkingDirectory,
          restoredWindow: restoredWindow,
          // 关闭最后一个终端后，按偏好决定是否退出应用。
          onLastTabClosed: () {
            if (_settings.quitWhenLastClosed) {
              unawaited(_exitAfterFlush());
            }
          },
        );

    // 单窗口构建没有窗口管理器：界面就绪后把系统右键菜单事件接到本组件标签。
    if (_ownsTabs) {
      _persistence = TerminalWorkspacePersistence(
        settings: _settings,
        store: widget.sessionStore ?? TerminalSessionStore.memory(),
        snapshot: _captureWorkspace,
      );
      _tabs.onChanged = () => _persistence?.scheduleSave();
      _tabs.onCwdChanged = () => _persistence?.scheduleSave(cwdOnly: true);
      unawaited(
        bindOsContextMenuHandler(
          (workingDirectory) =>
              _tabs.createTab(workingDirectory: workingDirectory),
        ),
      );
    }

    // 启动时静默检查一次更新；失败不打扰用户，只有发现新版本才弹窗。
    // 多窗口下每个窗口都会构建 TerminalApp，因此用进程级标记保证只检查一次。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_startupUpdateChecked) return;
      final navigator = _navigatorKey.currentState;
      if (navigator != null) {
        _startupUpdateChecked = true;
        unawaited(checkForUpdates(navigator: navigator));
      }
    });
  }

  SavedWindow? _firstRestorableWindow(TerminalWorkspaceSnapshot? workspace) {
    if (workspace == null) return null;
    for (final window in workspace.windows) {
      if (window.tabs.isNotEmpty) return window;
    }
    return null;
  }

  TerminalWorkspaceSnapshot _captureWorkspace() {
    return TerminalWorkspaceSnapshot(
      windows: [
        SavedWindow(
          activeTabId: _tabs.activeTab?.id,
          tabs: [
            for (final tab in _tabs.tabs)
              SavedTab(
                id: tab.id,
                title: tab.title,
                customTitle: tab.customTitle != null,
                cwd: tab.cwd,
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _exitAfterFlush() async {
    if (_exiting) return;
    _exiting = true;
    await _flushBeforeExit();
    await ServicesBinding.instance.exitApplication(AppExitType.required);
  }

  Future<void> _flushBeforeExit() async {
    try {
      await Future.wait<void>([
        _settings.flushTerminalFontSize(),
        if (_persistence != null) _persistence!.flush(),
      ]).timeout(const Duration(milliseconds: 800));
    } catch (_) {
      // 落盘失败不应阻塞退出。
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _flushBeforeExit();
    if (_ownsTabs) _tabs.dispose();
    return AppExitResponse.exit;
  }

  /// 应用主题解析后的亮度：固定深浅时取设置，自动时取系统亮度。
  Brightness _resolvedBrightness() => switch (_settings.themeMode) {
    ThemeMode.dark => Brightness.dark,
    ThemeMode.light => Brightness.light,
    ThemeMode.system =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
  };

  /// 系统深浅色变化时，自动模式需要重建界面主题。
  @override
  void didChangePlatformBrightness() {
    if (_settings.themeMode == ThemeMode.system && mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 字号是延迟写入的，退出前补一次，避免丢掉最后几秒内的调整。
    unawaited(_settings.flushTerminalFontSize());
    // flush 会同步采集当前标签快照，随后异步落盘；必须在 dispose 标签前调用。
    if (_persistence != null) {
      unawaited(_persistence!.flush());
      _persistence!.dispose();
    }
    if (_ownsTabs) _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, _) {
        // provider 放在 VeltrixApp 之上，设置等覆盖层路由也能拿到标签状态。
        return ChangeNotifierProvider<TerminalTabsProvider>.value(
          value: _tabs,
          child: VeltrixApp(
            title: 't',
            navigatorKey: _navigatorKey,
            theme: _buildTheme(_resolvedBrightness(), settings.themeColor),
            // SelectableText / SelectionArea 依赖 Material 的本地化来显示
            // 复制菜单；界面其余部分仍使用 Veltrix 组件。
            builder: (context, child) => Localizations.override(
              context: context,
              delegates: const [DefaultMaterialLocalizations.delegate],
              child: child,
            ),
            home: TerminalScreen(
              createInitialTab:
                  widget.createInitialTab && !_restoredInitialTabs,
            ),
          ),
        );
      },
    );
  }
}

VeltrixThemeData _buildTheme(Brightness brightness, ThemeColor color) {
  return switch (color) {
    ThemeColor.defaultTheme =>
      brightness == Brightness.dark
          ? VeltrixThemeData.dark()
          : VeltrixThemeData.light(),
    ThemeColor.solarized => SolarizedThemes.veltrixTheme(brightness),
  };
}
