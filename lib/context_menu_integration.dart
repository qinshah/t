import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:os_context_menu/os_context_menu.dart';

import 'features/settings/models/setting.dart';

/// 应用显示名，用于右键菜单文案。
const String appDisplayName = 't';

/// 右键菜单项 id；macOS Finder Sync 扩展按共享配置里的 id 回调。
const String contextMenuOpenHere = 'open_here';

/// 菜单项文案。
const String contextMenuOpenHereLabel = '在此处打开 $appDisplayName';

/// 设置项简介。
const String openFromContextMenuDescription =
    '在系统右键菜单中显示“$contextMenuOpenHereLabel”';

const ContextMenuItem _menuItem = ContextMenuItem(
  id: contextMenuOpenHere,
  label: contextMenuOpenHereLabel,
  targets: {ContextMenuTarget.folders, ContextMenuTarget.background},
);

/// 插件目前只覆盖桌面三端。
bool get _supported => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// 启动时按设置同步右键菜单项。
Future<void> setupOsContextMenu({required bool enabled}) async {
  if (!_supported) return;
  await syncOsContextMenu(enabled);
  if (Platform.isMacOS) {
    try {
      final extensionEnabled = await OsContextMenu.isExtensionEnabled();
      debugPrint('OsContextMenu: Finder 扩展状态=$extensionEnabled');
    } catch (error) {
      debugPrint('OsContextMenu: 读取 Finder 扩展状态失败: $error');
    }
  }
}

/// 启动早期读取并消费冷启动的右键菜单动作，返回首个终端的起始目录。
///
/// macOS 从原生侧取走缓存的 pending 动作（取完即清空）；Windows / Linux
/// 解析启动参数。消费后 [bindOsContextMenuHandler] 不会再收到这份动作，
/// 避免首窗口先建默认终端、再追加一个目标目录的终端。
Future<String?> consumeColdStartDirectory(List<String> args) async {
  if (!_supported) return null;
  ContextMenuAction? action;
  if (Platform.isMacOS) {
    try {
      final pending = await OsContextMenu.takePendingActions();
      if (pending.isNotEmpty) action = pending.first;
    } catch (error) {
      debugPrint('OsContextMenu: 读取冷启动动作失败: $error');
    }
  } else {
    action = parseLaunchAction(args);
  }
  if (action == null) return null;
  if (!Setting.openFromContextMenu.get()) {
    debugPrint('OsContextMenu: 右键菜单已关闭，忽略冷启动动作');
    return null;
  }
  final directories = resolveActionDirectories(action);
  if (directories.isEmpty) return null;
  return directories.first;
}

/// 解析 Windows / Linux 的 `--os-context-menu <id> <paths...>` 启动参数。
@visibleForTesting
ContextMenuAction? parseLaunchAction(List<String> args) {
  final index = args.indexOf('--os-context-menu');
  if (index < 0 || index + 1 >= args.length) return null;
  final itemId = args[index + 1];
  if (itemId.isEmpty) return null;
  final paths = args
      .sublist(index + 2)
      .where((arg) => arg.isNotEmpty)
      .toList(growable: false);
  return ContextMenuAction(itemId: itemId, paths: paths);
}

/// 按开关同步系统右键菜单：开则注册菜单项，关则按 id 删除。
Future<void> syncOsContextMenu(bool enabled) async {
  if (!_supported) return;
  try {
    if (enabled) {
      await OsContextMenu.sync(const [_menuItem]);
    } else {
      await OsContextMenu.unregister(ids: const [contextMenuOpenHere]);
    }
  } catch (error, stackTrace) {
    // 插件未就绪或宿主未嵌入 Finder 扩展时不影响应用主流程。
    debugPrint('OsContextMenu: 同步右键菜单失败: $error\n$stackTrace');
  }
}

/// 把菜单点击接到终端的「新建标签」动作上。
Future<void> bindOsContextMenuHandler(
  Future<void> Function(String? workingDirectory) openTab,
) async {
  if (!_supported) return;
  await OsContextMenu.onAction((action) async {
    if (!Setting.openFromContextMenu.get()) {
      debugPrint('OsContextMenu: 右键菜单已关闭，忽略 ${action.itemId}');
      return;
    }
    final directories = resolveActionDirectories(action);
    debugPrint('OsContextMenu: ${action.itemId} -> $directories');
    for (final directory in directories) {
      await openTab(directory);
    }
  });
}

/// 把菜单点击上下文解析成需要打开的目录列表。
///
/// 选中的目录用自身，文件用其父目录；空白处右键用当前目录；去重后逐个打开。
@visibleForTesting
List<String?> resolveActionDirectories(ContextMenuAction action) {
  if (action.itemId != contextMenuOpenHere) return const [];
  final candidates = action.paths.isNotEmpty
      ? action.paths
      : [if (action.directory != null) action.directory!];
  final directories = <String>[];
  for (final path in candidates) {
    final directory = _directoryOf(path, fallback: action.directory);
    if (directory != null && !directories.contains(directory)) {
      directories.add(directory);
    }
  }
  return directories.isEmpty ? [action.directory] : directories;
}

String? _directoryOf(String path, {String? fallback}) {
  final type = FileSystemEntity.typeSync(path);
  if (type == FileSystemEntityType.directory) return path;
  if (type == FileSystemEntityType.file ||
      type == FileSystemEntityType.link) {
    final parent = File(path).parent.path;
    if (parent.isNotEmpty) return parent;
  }
  return fallback;
}
