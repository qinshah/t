import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/terminal_workspace_snapshot.dart';

/// 终端工作区快照的磁盘存储；独立于 `preferences.json`。
class TerminalSessionStore {
  TerminalSessionStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  TerminalSessionStore.memory() : _directoryProvider = null;

  static const fileName = 'terminals.json';

  final Future<Directory> Function()? _directoryProvider;
  Map<String, Object?>? _memory;

  Future<void> _pending = Future<void>.value();

  Future<TerminalWorkspaceSnapshot?> load() async {
    final directoryProvider = _directoryProvider;
    if (directoryProvider == null) {
      return _memory == null
          ? null
          : TerminalWorkspaceSnapshot.fromJson(_memory);
    }
    try {
      final file = await _file(directoryProvider);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      return TerminalWorkspaceSnapshot.fromJson(decoded);
    } catch (error, stackTrace) {
      debugPrint('TerminalSessionStore: 读取终端列表失败: $error\n$stackTrace');
      return null;
    }
  }

  Future<void> save(TerminalWorkspaceSnapshot snapshot) {
    final data = snapshot.toJson();
    _memory = data;
    final directoryProvider = _directoryProvider;
    if (directoryProvider == null) return Future<void>.value();
    _pending = _pending.then((_) async {
      try {
        final file = await _file(directoryProvider);
        const encoder = JsonEncoder.withIndent('  ');
        final content = encoder.convert(data);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(content, flush: true);
        try {
          if (await file.exists()) await file.delete();
          await temp.rename(file.path);
        } catch (_) {
          await file.writeAsString(content, flush: true);
          if (await temp.exists()) await temp.delete();
        }
      } catch (error, stackTrace) {
        debugPrint('TerminalSessionStore: 保存终端列表失败: $error\n$stackTrace');
      }
    });
    return _pending;
  }

  Future<void> clear() {
    _memory = null;
    final directoryProvider = _directoryProvider;
    if (directoryProvider == null) return Future<void>.value();
    _pending = _pending.then((_) async {
      try {
        final file = await _file(directoryProvider);
        if (await file.exists()) await file.delete();
        final temp = File('${file.path}.tmp');
        if (await temp.exists()) await temp.delete();
      } catch (error, stackTrace) {
        debugPrint('TerminalSessionStore: 清空终端列表失败: $error\n$stackTrace');
      }
    });
    return _pending;
  }

  Future<void> flush() => _pending;

  Future<File> _file(Future<Directory> Function() directoryProvider) async {
    final directory = await directoryProvider();
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return File('${directory.path}${Platform.pathSeparator}$fileName');
  }
}
