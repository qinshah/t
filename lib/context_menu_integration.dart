import 'dart:async';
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

/// 启动时按设置同步右键菜单项，并解析 Windows / Linux 的冷启动参数。
Future<void> setupOsContextMenu(List<String> args, {required bool enabled}) async {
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
  unawaited(OsContextMenu.handleLaunchArgs(args));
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
