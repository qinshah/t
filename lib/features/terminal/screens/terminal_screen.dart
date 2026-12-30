import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

import '../../../app_breakpoints.dart';
import '../../../terminal_windowing.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../providers/terminal_tabs_provider.dart';
import '../widgets/terminal_panel.dart';
import '../widgets/terminal_sidebar.dart';

/// 侧边栏初始宽度，也是窄屏抽屉宽度。
const double _sidebarInitialWidth = 264;

/// 侧边栏可拖动的最小宽度。
const double _sidebarMinWidth = 200;

/// 侧边栏可拖动的最大宽度。
const double _sidebarMaxWidth = 420;

/// 多终端工作区。
///
/// 宽屏时标签列表常驻左侧，且可以通过分隔条拖动调宽；窄屏时收进顶部的
/// 抽屉入口。两种布局共享同一份标签状态，切换窗口宽度不会中断任何终端会话。
class TerminalScreen extends StatefulWidget {
  /// 创建终端工作区。
  const TerminalScreen({super.key, this.createInitialTab = true});

  final bool createInitialTab;

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  late final SettingsProvider _settings;
  late final TerminalTabsProvider _provider;

  /// 宽屏侧边栏宽度；窄屏时不渲染，但保留状态供跨断点切换后沿用。
  double _sidebarWidth = _sidebarInitialWidth;

  /// 当前应用主题的实际亮度；`随颜色` 时终端据此选深浅。
  Brightness _appBrightness =
      WidgetsBinding.instance.platformDispatcher.platformBrightness;

  @override
  void initState() {
    super.initState();
    _settings = context.read<SettingsProvider>();
    // 标签状态由应用层持有，设置等覆盖层也能访问。
    _provider = context.read<TerminalTabsProvider>();
    _settings.addListener(_syncTerminalTheme);
    // 有上次保存的标签时先恢复；否则启动即创建首个标签。焦点由 provider
    // 在标签建好后授予。createTab/restoreTabs 都会同步 notifyListeners，
    // initState 仍处于 build 阶段，因此推迟到首帧之后。
    if (_provider.hasPendingRestore) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_provider.restoreTabs());
      });
    } else if (widget.createInitialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_provider.createTab());
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 跟随的是应用主题解析后的深浅色，而不是裸的系统亮度：
    // 颜色模式为深/浅时，VeltrixTheme 的实际主题就是对应的亮度。
    _appBrightness = VeltrixTheme.of(context).brightness;
    _syncTerminalTheme();
  }

  @override
  void dispose() {
    _settings.removeListener(_syncTerminalTheme);
    super.dispose();
  }

  /// 偏好或应用主题深浅变化时，同步到所有已打开的会话。
  void _syncTerminalTheme() {
    _provider.updateTerminalTheme(_settings.terminalThemeFor(_appBrightness));
  }

  void _createTab() {
    if (_provider.isCreating) return;
    unawaited(_provider.createTab());
  }

  void _openSettings() {
    unawaited(showSettingsDialog<void>(context));
  }

  @override
  Widget build(BuildContext context) {
    // 返回键不退出应用；抽屉、对话框属于独立路由，返回仍会先关闭它们。
    return PopScope(
      canPop: false,
      child: ListenableBuilder(
        listenable: _provider,
        builder: (context, _) {
          final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
          return wide ? _buildWide(context) : _buildNarrow(context);
        },
      ),
    );
  }

  /// 宽屏与抽屉共用的同一个侧边栏实例配置。
  Widget _buildSidebar({bool inDrawer = false}) {
    return TerminalSidebar(
      provider: _provider,
      onTabSelected: _provider.selectTab,
      onOpenSettings: _openSettings,
      inDrawer: inDrawer,
    );
  }

  Widget _buildWide(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    return ColoredBox(
      color: theme.background,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final minFraction = (_sidebarMinWidth / width).clamp(0.0, 0.9);
          final maxFraction = (_sidebarMaxWidth / width).clamp(
            minFraction,
            0.9,
          );
          final initialFraction = (_sidebarWidth / width).clamp(
            minFraction,
            maxFraction,
          );
          return ResizablePanelGroup(
            onLayout: (sizes) {
              if (sizes.isEmpty) return;
              _sidebarWidth = (sizes.first * width).clamp(
                _sidebarMinWidth,
                _sidebarMaxWidth,
              );
            },
            children: [
              ResizablePanel(
                defaultSize: initialFraction,
                minSize: minFraction,
                maxSize: maxFraction,
                child: _buildSidebar(),
              ),
              const ResizableHandle(withHandle: true),
              ResizablePanel(child: _Workspace(provider: _provider)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNarrow(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    final title = _provider.activeTab?.title ?? '终端';
    return ColoredBox(
      color: theme.background,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.surface.fill,
                border: Border(bottom: BorderSide(color: theme.border)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  children: [
                    _HeaderIconButton(
                      icon: VeltrixIcons.menu,
                      tooltip: '打开侧边栏',
                      onPressed: () => unawaited(
                        showSheet<void>(
                          context: context,
                          side: VeltrixSide.left,
                          size: _sidebarInitialWidth,
                          builder: (_) => ListenableBuilder(
                            listenable: _provider,
                            builder: (context, _) =>
                                _buildSidebar(inDrawer: true),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.h4,
                      ),
                    ),
                    if (supportsMultipleWindows)
                      _HeaderIconButton(
                        icon: VeltrixIcons.circlePlus,
                        tooltip: '新建窗口',
                        onPressed: () =>
                            TerminalWindowScope.maybeOf(context)?.window.manager
                                .createWindow(),
                      ),
                    _HeaderIconButton(
                      icon: VeltrixIcons.plus,
                      tooltip: '新建终端',
                      loading: _provider.isCreating,
                      onPressed: _createTab,
                    ),
                    _HeaderIconButton(
                      icon: VeltrixIcons.settings,
                      tooltip: '设置',
                      onPressed: _openSettings,
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: _Workspace(provider: _provider)),
          ],
        ),
      ),
    );
  }
}

/// 窄屏顶部栏的小图标按钮。
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.loading = false,
  });

  final VeltrixIcons icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Button.icon(
        variant: ButtonVariant.ghost,
        size: ButtonSize.icon,
        icon: VeltrixIcon(icon, size: 18),
        semanticLabel: tooltip,
        loading: loading,
        onPressed: onPressed,
      ),
    );
  }
}

/// 终端内容区：所有会话常驻 widget 树，`IndexedStack` 只显示激活的那个。
///
/// 保活意味着切换标签不会丢滚动缓冲，也不会中断正在运行的程序。
class _Workspace extends StatelessWidget {
  const _Workspace({required this.provider});

  final TerminalTabsProvider provider;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final tabs = provider.tabs;
    if (tabs.isEmpty) return _EmptyState(provider: provider);

    final index = provider.activeIndex;
    return IndexedStack(
      index: index < 0 ? 0 : index,
      sizing: StackFit.expand,
      children: [
        for (final tab in tabs)
          TerminalPanel(
            key: ValueKey(tab.id),
            session: tab.session,
            fontSize: settings.terminalFontSize,
            onFontSizeChanged: settings.setTerminalFontSize,
            onZoomIn: settings.zoomIn,
            onZoomOut: settings.zoomOut,
            onZoomReset: settings.resetTerminalFontSize,
          ),
      ],
    );
  }
}

/// 没有标签时的空状态；创建会话失败时在这里展示原因。
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.provider});

  final TerminalTabsProvider provider;

  @override
  Widget build(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    final error = provider.lastError;
    final errorColor = theme.soft(
      theme.destructive,
      bordered: false,
      contrast: 5,
    );

    return ColoredBox(
      color: theme.background,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VeltrixIcon(
                  VeltrixIcons.terminal,
                  size: 48,
                  color: theme.mutedForeground,
                ),
                const SizedBox(height: 16),
                Text(
                  error == null ? '没有打开的终端' : '终端引擎启动失败',
                  style: theme.typography.h4,
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: VeltrixSurface(
                      color: errorColor,
                      borderRadius: 8,
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        '$error',
                        style: theme.typography.small.copyWith(
                          color: errorColor.on,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Button(
                  variant: ButtonVariant.primary,
                  leading: const VeltrixIcon(VeltrixIcons.plus),
                  onPressed: provider.isCreating
                      ? null
                      : () => unawaited(provider.createTab()),
                  child: const Text('新建终端'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
