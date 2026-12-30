import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:os_context_menu/os_context_menu.dart';
import 'package:provider/provider.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

import '../../../app_breakpoints.dart';
import '../../../context_menu_integration.dart';
import '../../about/widgets/about_dialog.dart';
import '../../terminal/providers/terminal_tabs_provider.dart';
import '../../terminal/services/image_demo.dart';
import '../../update/widgets/update_prompt.dart';
import '../models/setting.dart';
import '../providers/settings_provider.dart';

/// 打开设置对话框。
///
/// 对话框的形态由 [_ResponsiveSettingsDialog] 在每次布局时按当前宽度决定：
/// 宽屏保留内边距并限制最大尺寸；窄屏去掉内边距、铺满窗口。两种形态都
/// 是同一个覆盖层，窗口在对话框打开期间跨过断点也会实时调整。
///
/// 这里直接 push [DialogRoute]：开启 windowing 时 Material 的 `showDialog`
/// 会尝试创建原生对话框窗口并在 macOS 上触发
/// `Multiview can only be enabled before adding any view controllers` 崩溃。
/// [DialogRoute] 是普通路由，渲染在同一个窗口内。
Future<T?> showSettingsDialog<T>(BuildContext context) {
  return showSettingsDialogOn<T>(Navigator.of(context, rootNavigator: true));
}

/// 通过根 [NavigatorState] 打开设置对话框。
///
/// 供没有 [BuildContext] 的入口（如 macOS 应用菜单）使用。
Future<T?> showSettingsDialogOn<T>(NavigatorState navigator) {
  final theme = VeltrixTheme.of(navigator.overlay!.context);
  return navigator.push<T>(
    DialogRoute<T>(
      builder: (context) => const _ResponsiveSettingsDialog(),
      barrierColor: theme.barrierColor,
      barrierBlur: theme.barrierBlur,
      barrierDismissible: true,
    ),
  );
}

/// 按当前宽度调整同一个设置面板的内边距与尺寸约束。
///
/// 两种形态都是普通覆盖层，不会触发系统级全屏：
/// - 窄屏：铺满窗口；
/// - 宽屏：居中并限制内容最大 520×560。
///
/// 依赖 `MediaQuery`，窗口尺寸变化时会自动重建。
class _ResponsiveSettingsDialog extends StatelessWidget {
  const _ResponsiveSettingsDialog();

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    final theme = VeltrixTheme.of(context);
    if (!wide) {
      return SizedBox.expand(
        key: const ValueKey('settings-dialog'),
        child: ColoredBox(
          color: theme.surface.fill,
          child: const _SettingsBody(),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          key: const ValueKey('settings-dialog'),
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
          child: VeltrixSurface(
            color: theme.surface,
            borderRadius: theme.radius * 1.5,
            elevation: 3,
            clipChild: true,
            child: const _SettingsBody(),
          ),
        ),
      ),
    );
  }
}

/// 设置内容本体；窄屏与宽屏的对话框共用。
class _SettingsBody extends StatelessWidget {
  const _SettingsBody();

  @override
  Widget build(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    return SafeArea(
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                child: Row(
                  children: [
                    Expanded(child: Text('设置', style: theme.typography.h4)),
                    Tooltip(
                      message: '关闭',
                      child: Button.icon(
                        variant: ButtonVariant.ghost,
                        size: ButtonSize.iconSm,
                        icon: const VeltrixIcon(VeltrixIcons.close, size: 16),
                        semanticLabel: '关闭',
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  children: [
                    _PreferenceTile(
                      icon: VeltrixIcons.sun,
                      title: '深色模式',
                      subtitle: '自动跟随系统；暗色 / 亮色固定界面深浅。',
                      modified: !settings.isThemeModeDefault,
                      onReset: settings.resetThemeMode,
                      control: _themeModeControl(
                        settings.themeMode,
                        settings.setThemeMode,
                      ),
                    ),
                    _PreferenceTile(
                      icon: VeltrixIcons.palette,
                      title: '主题色',
                      subtitle: '默认使用 veltrix_ui 自带色板；Solarized 与应用终端配色一致。',
                      modified: !settings.isThemeColorDefault,
                      onReset: settings.resetThemeColor,
                      control: _themeColorControl(
                        settings.themeColor,
                        settings.setThemeColor,
                      ),
                    ),
                    _PreferenceTile(
                      icon: VeltrixIcons.moon,
                      title: '终端深色模式',
                      subtitle: '自动时跟随应用主题深浅；也可单独固定为暗色或亮色。',
                      modified: !settings.isTerminalThemeModeDefault,
                      onReset: settings.resetTerminalThemeMode,
                      control: _themeModeControl(
                        settings.terminalThemeMode,
                        settings.setTerminalThemeMode,
                      ),
                    ),
                    _PreferenceTile(
                      icon: VeltrixIcons.type,
                      title: '终端字号',
                      subtitle:
                          '范围 $minTerminalFontSize–$maxTerminalFontSize，默认 '
                          '$defaultTerminalFontSize；Ctrl + 滚轮或手势缩放也可调整。',
                      modified: !settings.isTerminalFontSizeDefault,
                      onReset: settings.resetTerminalFontSize,
                      control: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 110,
                            child: Slider(
                              value: settings.terminalFontSize.toDouble(),
                              min: minTerminalFontSize.toDouble(),
                              max: maxTerminalFontSize.toDouble(),
                              divisions:
                                  maxTerminalFontSize - minTerminalFontSize,
                              semanticLabel: '终端字号',
                              onChanged: (value) =>
                                  settings.setTerminalFontSize(value.round()),
                            ),
                          ),
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${settings.terminalFontSize}',
                              textAlign: TextAlign.end,
                              style: theme.typography.small.copyWith(
                                color: theme.mutedForeground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _PreferenceTile(
                      icon: VeltrixIcons.save,
                      title: '保存终端列表',
                      subtitle: '保存各窗口的终端名称、顺序与工作目录，下次启动自动恢复。',
                      modified: !settings.isPersistTerminalTabsDefault,
                      onReset: settings.resetPersistTerminalTabs,
                      onPressed: () => settings.setPersistTerminalTabs(
                        !settings.persistTerminalTabs,
                      ),
                      control: Switch(
                        value: settings.persistTerminalTabs,
                        onChanged: settings.setPersistTerminalTabs,
                        semanticLabel: '保存终端列表',
                      ),
                    ),
                    _PreferenceTile(
                      icon: VeltrixIcons.logOut,
                      title: '自动退出',
                      subtitle: '关闭最后一个终端后自动退出应用。',
                      modified: !settings.isQuitWhenLastClosedDefault,
                      onReset: settings.resetQuitWhenLastClosed,
                      onPressed: () => settings.setQuitWhenLastClosed(
                        !settings.quitWhenLastClosed,
                      ),
                      control: Switch(
                        value: settings.quitWhenLastClosed,
                        onChanged: settings.setQuitWhenLastClosed,
                        semanticLabel: '自动退出',
                      ),
                    ),
                    _PreferenceTile(
                      icon: VeltrixIcons.folderOpen,
                      title: '系统右键菜单',
                      subtitle: openFromContextMenuDescription,
                      modified: !settings.isOpenFromContextMenuDefault,
                      onReset: settings.resetOpenFromContextMenu,
                      onPressed: () => settings.setOpenFromContextMenu(
                        !settings.openFromContextMenu,
                      ),
                      control: Switch(
                        value: settings.openFromContextMenu,
                        onChanged: settings.setOpenFromContextMenu,
                        semanticLabel: '系统右键菜单',
                      ),
                    ),
                    if (Platform.isMacOS && settings.openFromContextMenu)
                      const _ContextMenuExtensionPanel(),
                    const Divider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          Button(
                            variant: ButtonVariant.ghost,
                            onPressed: () => unawaited(
                              checkForUpdates(
                                navigator: Navigator.of(
                                  context,
                                  rootNavigator: true,
                                ),
                                manual: true,
                              ),
                            ),
                            child: const Text('检查更新'),
                          ),
                          Button(
                            variant: ButtonVariant.ghost,
                            onPressed: () =>
                                unawaited(_runImageRenderTest(context)),
                            child: const Text('图片渲染测试'),
                          ),
                          Button(
                            variant: ButtonVariant.ghost,
                            onPressed: () => unawaited(openAppAbout(context)),
                            child: const Text('关于 t'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// macOS：右键菜单开关打开时，展示 Finder 扩展权限状态与刷新/跳转按钮。
class _ContextMenuExtensionPanel extends StatefulWidget {
  const _ContextMenuExtensionPanel();

  @override
  State<_ContextMenuExtensionPanel> createState() =>
      _ContextMenuExtensionPanelState();
}

class _ContextMenuExtensionPanelState extends State<_ContextMenuExtensionPanel>
    with WidgetsBindingObserver {
  bool? _enabled;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 用户从系统设置返回后自动刷新一次权限状态。
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() => _checking = true);
    bool? enabled;
    try {
      enabled = await OsContextMenu.isExtensionEnabled();
    } catch (error) {
      debugPrint('OsContextMenu: 读取 Finder 扩展状态失败: $error');
    }
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _checking = false;
    });
  }

  Future<void> _openSettings() async {
    try {
      await OsContextMenu.openExtensionSettings();
    } catch (error) {
      debugPrint('OsContextMenu: 打开扩展设置失败: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    final status = _checking
        ? '正在检查权限…'
        : switch (_enabled) {
            true => 'Finder 扩展已启用',
            false => 'Finder 扩展未启用，请点击“前往设置”开启',
            _ => '无法读取 Finder 扩展状态',
          };

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            status,
            style: theme.typography.small.copyWith(
              color: theme.mutedForeground,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Button(
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                onPressed: _checking ? null : () => unawaited(_refresh()),
                child: const Text('刷新权限'),
              ),
              const SizedBox(width: 8),
              Button(
                variant: ButtonVariant.primary,
                size: ButtonSize.sm,
                onPressed: () => unawaited(_openSettings()),
                child: const Text('前往设置'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 新开一个普通终端标签，并往里面插入 Kitty 图片动画。
Future<void> _runImageRenderTest(BuildContext context) async {
  final tabs = context.read<TerminalTabsProvider>();
  // 先关掉设置，新标签在覆盖层后面才看得见。
  Navigator.of(context, rootNavigator: true).pop();

  await tabs.createTab();
  final session = tabs.activeTab?.session;
  if (tabs.lastError != null || session == null) return;

  try {
    await playImageDemo(session.controller);
  } catch (error, stackTrace) {
    debugPrint('图片渲染测试失败: $error\n$stackTrace');
  }
}

/// 自动 / 暗色 / 亮色三段选择器；两个深浅设置共用。
Widget _themeModeControl(ThemeMode value, ValueChanged<ThemeMode> onChanged) {
  return ToggleButtons<ThemeMode>(
    items: [
      for (final mode in ThemeMode.values)
        ToggleButtonsItem<ThemeMode>(value: mode, label: Text(mode.label)),
    ],
    value: {value},
    onChanged: (next) {
      if (next.isNotEmpty) onChanged(next.first);
    },
    type: ToggleButtonsType.single,
    variant: ToggleVariant.standard,
    size: ToggleSize.sm,
    allowEmpty: false,
    semanticLabel: '深色模式',
  );
}

/// 主题色二选一控件。
Widget _themeColorControl(
  ThemeColor value,
  ValueChanged<ThemeColor> onChanged,
) {
  return ToggleButtons<ThemeColor>(
    items: [
      for (final color in ThemeColor.values)
        ToggleButtonsItem<ThemeColor>(value: color, label: Text(color.label)),
    ],
    value: {value},
    onChanged: (next) {
      if (next.isNotEmpty) onChanged(next.first);
    },
    type: ToggleButtonsType.single,
    variant: ToggleVariant.standard,
    size: ToggleSize.sm,
    allowEmpty: false,
    semanticLabel: '主题色',
  );
}

/// 单个设置项：图标 + 标题/简介在左，恢复按钮与控件在右。
///
/// 开关类设置通过 [onPressed] 让整行都可点击切换。
class _PreferenceTile extends StatelessWidget {
  const _PreferenceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.modified,
    required this.onReset,
    required this.control,
    this.onPressed,
  });

  /// 左侧图标。
  final VeltrixIcons icon;

  /// 设置项名称。
  final String title;

  /// 下一行的简介。
  final String subtitle;

  /// 是否已偏离默认值；只有偏离时才显示恢复按钮。
  final bool modified;

  /// 点击恢复按钮时调用。
  final VoidCallback onReset;

  /// 右侧控件。
  final Widget control;

  /// 点击整行时调用；开关项用于切换状态。
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        variant: ListTileVariant.outline,
        leading: IconTile(icon: VeltrixIcon(icon, size: 18)),
        title: Text(title),
        description: Text(subtitle),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (modified)
              Tooltip(
                message: '恢复默认',
                child: Button.icon(
                  variant: ButtonVariant.ghost,
                  size: ButtonSize.iconSm,
                  icon: const VeltrixIcon(VeltrixIcons.rotateCcw, size: 16),
                  semanticLabel: '恢复默认',
                  onPressed: onReset,
                ),
              ),
            const SizedBox(width: 4),
            control,
          ],
        ),
        onPressed: onPressed,
        semanticLabel: title,
      ),
    );
  }
}
