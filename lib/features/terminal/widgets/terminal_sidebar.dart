import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

import '../../../terminal_windowing.dart';

import '../models/terminal_tab.dart';
import '../providers/terminal_tabs_provider.dart';

/// 多终端标签列表。
///
/// 宽屏时作为常驻侧边栏，窄屏时作为抽屉内容；两处直接复用同一个
/// widget，布局与操作完全一致。处于抽屉中时，操作完成后会自动收起抽屉。
class TerminalSidebar extends StatefulWidget {
  /// 创建标签侧边栏。
  const TerminalSidebar({
    super.key,
    required this.provider,
    required this.onTabSelected,
    required this.onOpenSettings,
    this.inDrawer = false,
  });

  /// 标签与会话的唯一来源。
  final TerminalTabsProvider provider;

  /// 选中标签后的回调。
  final ValueChanged<String> onTabSelected;

  /// 打开设置。
  final VoidCallback onOpenSettings;

  /// 是否处于窄屏抽屉中；操作完成后需要关闭抽屉路由。
  final bool inDrawer;

  @override
  State<TerminalSidebar> createState() => _TerminalSidebarState();
}

class _TerminalSidebarState extends State<TerminalSidebar> {
  String? _editingTabId;

  /// 抽屉里的侧边栏在操作后需要收起；常驻侧边栏不受影响。
  void _closeDrawerIfNeeded(BuildContext context) {
    if (widget.inDrawer) Navigator.of(context).maybePop();
  }

  /// 新建一个带终端的窗口；只有开启 windowing 的构建才会渲染该入口。
  void _createWindow(BuildContext context) {
    TerminalWindowScope.maybeOf(context)?.window.manager.createWindow();
    _closeDrawerIfNeeded(context);
  }

  void _startRename(String id) {
    setState(() => _editingTabId = id);
  }

  void _finishRename(String id, String? title) {
    if (_editingTabId != id) return;
    if (title != null) widget.provider.renameTab(id, title);
    if (!mounted) return;
    setState(() => _editingTabId = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    final tabs = widget.provider.tabs;
    final editingId = tabs.any((tab) => tab.id == _editingTabId)
        ? _editingTabId
        : null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.surface.fill,
        border: Border(right: BorderSide(color: theme.border)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
              child: Row(
                children: [
                  VeltrixIcon(
                    VeltrixIcons.terminal,
                    size: 20,
                    color: theme.primary.accent,
                  ),
                  const SizedBox(width: 8),
                  Text('t', style: theme.typography.h4),
                  const Spacer(),
                  Text(
                    '${tabs.length}',
                    style: theme.typography.small.copyWith(
                      color: theme.mutedForeground,
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (supportsMultipleWindows)
                    _SidebarIconButton(
                      icon: VeltrixIcons.circlePlus,
                      tooltip: '新建窗口',
                      onPressed: () => _createWindow(context),
                    ),
                  _SidebarIconButton(
                    icon: VeltrixIcons.plus,
                    tooltip: '新建终端',
                    loading: widget.provider.isCreating,
                    onPressed: () {
                      unawaited(widget.provider.createTab());
                      _closeDrawerIfNeeded(context);
                    },
                  ),
                  _SidebarIconButton(
                    icon: VeltrixIcons.settings,
                    tooltip: '设置',
                    onPressed: () {
                      _closeDrawerIfNeeded(context);
                      widget.onOpenSettings();
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: tabs.isEmpty
                  ? Center(
                      child: Text(
                        '没有打开的终端',
                        style: theme.typography.small.copyWith(
                          color: theme.mutedForeground,
                        ),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: LayoutBuilder(
                        builder: (context, constraints) =>
                            Sortable<TerminalTab>(
                              items: tabs,
                              itemId: (tab) => tab.id,
                              itemLabel: (tab) => tab.title,
                              isItemEnabled: (tab) => tab.id != editingId,
                              maxHeight: constraints.hasBoundedHeight
                                  ? constraints.maxHeight
                                  : null,
                              spacing: 0,
                              onReorder: widget.provider.reorderTabs,
                              itemBuilder: (context, tab, index) => _TabTile(
                                key: ValueKey(tab.id),
                                tab: tab,
                                selected:
                                    tab.id == widget.provider.activeTab?.id,
                                editing: tab.id == editingId,
                                onStartRename: () => _startRename(tab.id),
                                onCommitRename: (value) =>
                                    _finishRename(tab.id, value),
                                onCancelRename: () =>
                                    _finishRename(tab.id, null),
                                onTap: () {
                                  widget.onTabSelected(tab.id);
                                  _closeDrawerIfNeeded(context);
                                },
                                onClose: () => widget.provider.closeTab(tab.id),
                              ),
                            ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 侧边栏头部的小图标按钮，统一带悬停提示。
class _SidebarIconButton extends StatelessWidget {
  const _SidebarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.loading = false,
  });

  final VeltrixIcons icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Button.icon(
        variant: ButtonVariant.ghost,
        size: ButtonSize.iconSm,
        icon: VeltrixIcon(icon, size: 16),
        semanticLabel: tooltip,
        loading: loading,
        onPressed: onPressed,
      ),
    );
  }
}

class _TabTile extends StatelessWidget {
  const _TabTile({
    super.key,
    required this.tab,
    required this.selected,
    required this.editing,
    required this.onStartRename,
    required this.onCommitRename,
    required this.onCancelRename,
    required this.onTap,
    required this.onClose,
  });

  final TerminalTab tab;
  final bool selected;
  final bool editing;
  final VoidCallback onStartRename;
  final ValueChanged<String> onCommitRename;
  final VoidCallback onCancelRename;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scope = supportsMultipleWindows
        ? TerminalWindowScope.maybeOf(context)
        : null;
    if (scope == null) {
      return ContextMenu(
        enabled: !editing,
        children: [_renameMenuItem()],
        child: _tile(context),
      );
    }
    return ListenableBuilder(
      // 窗口列表变化影响「窗口 N」项；标签数量变化影响「新窗口」是否可用，
      // 两者都要监听，否则删/加标签后菜单不会重建。
      listenable: Listenable.merge([scope.window.manager, scope.window.tabs]),
      builder: (context, _) {
        // 只有 1 个标签时把唯一标签搬去新窗口等于原地换窗口，禁用该项。
        final canMoveToNewWindow = scope.window.tabs.tabs.length > 1;
        return ContextMenu(
          enabled: !editing,
          children: [
            _renameMenuItem(),
            SubmenuButton(
              label: const Text('移动到…'),
              leading: const VeltrixIcon(VeltrixIcons.move),
              children: [
                for (final window in scope.window.manager.otherWindows(
                  scope.window,
                ))
                  MenuItemButton(
                    leading: const VeltrixIcon(VeltrixIcons.terminal),
                    onSelected: () => scope.window.manager.moveTab(
                      scope.window,
                      tab.id,
                      TerminalWindowTarget(window),
                    ),
                    child: Text('窗口 ${window.number}'),
                  ),
                MenuItemButton(
                  leading: const VeltrixIcon(VeltrixIcons.circlePlus),
                  enabled: canMoveToNewWindow,
                  onSelected: () => scope.window.manager.moveTab(
                    scope.window,
                    tab.id,
                    const TerminalWindowTarget.newWindow(),
                  ),
                  child: const Text('新窗口'),
                ),
              ],
            ),
          ],
          child: _tile(context),
        );
      },
    );
  }

  Widget _renameMenuItem() {
    return MenuItemButton(
      leading: const VeltrixIcon(VeltrixIcons.pencil),
      onSelected: onStartRename,
      child: const Text('重命名'),
    );
  }

  Widget _tile(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    final foreground = selected ? theme.foreground : theme.mutedForeground;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        size: ListTileSize.sm,
        leading: VeltrixIcon(
          VeltrixIcons.terminal,
          size: 16,
          color: foreground,
        ),
        title: editing
            ? _TabRenameField(
                initialText: tab.title,
                selected: selected,
                onCommit: onCommitRename,
                onCancel: onCancelRename,
              )
            : Text(
                tab.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textStyle.copyWith(
                  fontWeight: selected ? FontWeight.w600 : null,
                  color: theme.foreground,
                ),
              ),
        trailing: Tooltip(
          message: '关闭终端',
          child: Button.icon(
            variant: ButtonVariant.ghost,
            size: ButtonSize.iconXs,
            icon: const VeltrixIcon(VeltrixIcons.close, size: 14),
            semanticLabel: '关闭终端',
            onPressed: onClose,
          ),
        ),
        variant: selected ? ListTileVariant.muted : ListTileVariant.plain,
        color: selected ? theme.secondary : null,
        onPressed: editing ? null : onTap,
        semanticLabel: tab.title,
      ),
    );
  }
}

/// 行内重命名输入框：自动聚焦全选，Enter / 失焦提交，Esc 取消。
class _TabRenameField extends StatefulWidget {
  const _TabRenameField({
    required this.initialText,
    required this.selected,
    required this.onCommit,
    required this.onCancel,
  });

  final String initialText;
  final bool selected;
  final ValueChanged<String> onCommit;
  final VoidCallback onCancel;

  @override
  State<_TabRenameField> createState() => _TabRenameFieldState();
}

class _TabRenameFieldState extends State<_TabRenameField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _focusNode = FocusNode(debugLabel: 'tab-rename');
    _focusNode.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _finished) return;
      _focusNode.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus && !_finished) _commit();
  }

  void _commit() {
    if (_finished) return;
    _finished = true;
    widget.onCommit(_controller.text);
  }

  void _cancel() {
    if (_finished) return;
    _finished = true;
    _focusNode.unfocus();
    widget.onCancel();
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        autofocus: true,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        style: theme.textStyle.copyWith(
          fontSize: 13,
          height: 20 / 13,
          fontWeight: widget.selected ? FontWeight.w600 : null,
          color: theme.foreground,
        ),
        semanticLabel: '重命名终端',
        onSubmitted: (_) => _commit(),
        onEditingComplete: _commit,
      ),
    );
  }
}
