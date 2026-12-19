import 'dart:async';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:panes/panes.dart';
import 'package:provider/provider.dart';

import 'context_menu_integration.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/terminal/providers/terminal_tabs_provider.dart';
import 'features/terminal/screens/terminal_screen.dart';
import 'features/update/widgets/update_prompt.dart';

/// 根 Navigator，供没有 [BuildContext] 的入口（如 macOS 应用菜单）打开对话框。
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// 启动自动检查更新全进程只触发一次；后续新建窗口的 TerminalApp 不再重复检查。
bool _startupUpdateChecked = false;

/// 应用根组件。
///
/// 终端区域由 ghostty_dart_flutter 自绘，其余界面使用 Material 组件。
class TerminalApp extends StatefulWidget {
  const TerminalApp({
    super.key,
    this.tabs,
    this.createInitialTab = true,
    this.navigatorKey,
    this.initialWorkingDirectory,
  });

  /// 多窗口时由窗口协调层提供；单窗口时由本组件创建。
  final TerminalTabsProvider? tabs;

  /// 新窗口只有在明确需要首个标签时才创建。
  final bool createInitialTab;

  final GlobalKey<NavigatorState>? navigatorKey;

  /// 冷启动右键菜单带入的目录，作为首个终端的起始目录。
  final String? initialWorkingDirectory;

  @override
  State<TerminalApp> createState() => _TerminalAppState();
}

class _TerminalAppState extends State<TerminalApp> {
  late final SettingsProvider _settings;
  late final TerminalTabsProvider _tabs;
  late final GlobalKey<NavigatorState> _navigatorKey;
  bool _ownsTabs = false;

  @override
  void initState() {
    super.initState();
    _settings = context.read<SettingsProvider>();
    _navigatorKey = widget.navigatorKey ?? rootNavigatorKey;
    _ownsTabs = widget.tabs == null;
    _tabs =
        widget.tabs ??
        TerminalTabsProvider(
          theme: _settings.terminalThemeFor(_resolvedBrightness()),
          initialWorkingDirectory: widget.initialWorkingDirectory,
          // 关闭最后一个终端后，按偏好决定是否退出应用。
          onLastTabClosed: () {
            if (_settings.quitWhenLastClosed) {
              unawaited(
                ServicesBinding.instance.exitApplication(AppExitType.required),
              );
            }
          },
        );

    // 单窗口构建没有窗口管理器：界面就绪后把系统右键菜单事件接到本组件标签。
    if (_ownsTabs) {
      unawaited(
        bindOsContextMenuHandler(
          (workingDirectory) => _tabs.createTab(
            workingDirectory: workingDirectory,
          ),
        ),
      );
    }

    // 启动时静默检查一次更新；失败不打扰用户，只有发现新版本才弹窗。
    // 多窗口下每个窗口都会构建 TerminalApp，因此用进程级标记保证只检查一次。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_startupUpdateChecked) return;
      final navigator = _navigatorKey.currentState;
      if (navigator != null && widget.createInitialTab) {
        _startupUpdateChecked = true;
        unawaited(checkForUpdates(navigator: navigator));
      }
    });
  }

  /// 应用主题解析后的亮度：固定深浅时取设置，自动时取系统亮度。
  Brightness _resolvedBrightness() => switch (_settings.themeMode) {
    ThemeMode.dark => Brightness.dark,
    ThemeMode.light => Brightness.light,
    ThemeMode.system =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
  };

  @override
  void dispose() {
    // 字号是延迟写入的，退出前补一次，避免丢掉最后几秒内的调整。
    unawaited(_settings.flushTerminalFontSize());
    if (_ownsTabs) _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, _) {
        // provider 放在 MaterialApp 之上，设置等覆盖层路由也能拿到标签状态。
        return ChangeNotifierProvider<TerminalTabsProvider>.value(
          value: _tabs,
          child: MaterialApp(
            title: 't',
            navigatorKey: _navigatorKey,
            debugShowCheckedModeBanner: false,
            theme: _buildTheme(Brightness.light),
            darkTheme: _buildTheme(Brightness.dark),
            themeMode: settings.themeMode,
            home: TerminalScreen(createInitialTab: widget.createInitialTab),
          ),
        );
      },
    );
  }
}

ThemeData _buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF2DD4BF),
    brightness: brightness,
  );
  final dark = brightness == Brightness.dark;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? const Color(0xFF0E1116)
        : const Color(0xFFF5F6F8),
    // 侧边栏分隔条跟随主题，避免浅色模式下还是一条深色线。
    extensions: [
      PaneThemeData(
        resizerColor: scheme.outlineVariant.withValues(alpha: 0.55),
        resizerHoverColor: scheme.primary,
        resizerFocusedColor: scheme.primary,
        resizerThickness: 1,
      ),
    ],
  );
}
