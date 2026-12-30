import 'dart:async';

import '../../settings/providers/settings_provider.dart';
import '../models/terminal_workspace_snapshot.dart';
import 'terminal_session_store.dart';

/// 把窗口/标签变化防抖写入 `terminals.json`，并响应「保存终端列表」开关。
class TerminalWorkspacePersistence {
  TerminalWorkspacePersistence({
    required SettingsProvider settings,
    required this.store,
    required this.snapshot,
    this.structuralDelay = const Duration(milliseconds: 300),
    this.cwdDelay = const Duration(seconds: 1),
  }) : _settings = settings,
       _enabled = settings.persistTerminalTabs {
    _settings.addListener(_onSettingsChanged);
  }

  final SettingsProvider _settings;
  final TerminalSessionStore store;
  final TerminalWorkspaceSnapshot Function() snapshot;
  final Duration structuralDelay;
  final Duration cwdDelay;

  Timer? _timer;
  bool _enabled = true;
  bool _pendingStructural = false;
  bool _disposed = false;

  /// 标签结构或窗口变化后调用；目录变化用 [cwdOnly] 延长防抖。
  void scheduleSave({bool cwdOnly = false}) {
    if (_disposed || !_enabled) return;
    _pendingStructural = _pendingStructural || !cwdOnly;
    _timer?.cancel();
    final delay = _pendingStructural ? structuralDelay : cwdDelay;
    _timer = Timer(delay, () {
      _timer = null;
      _pendingStructural = false;
      unawaited(_saveNow());
    });
  }

  /// 立即落盘当前快照；调用时同步采集快照，随后等待磁盘写入完成。
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    _pendingStructural = false;
    if (_disposed || !_enabled) return store.flush();
    return _saveNow().then((_) => store.flush());
  }

  Future<void> _saveNow() {
    if (_disposed || !_enabled) return Future<void>.value();
    // 同步采集：调用方可能在 flush 后立刻释放会话、清空标签列表。
    final data = snapshot();
    return store.save(data);
  }

  void _onSettingsChanged() {
    final enabled = _settings.persistTerminalTabs;
    if (enabled == _enabled) return;
    _enabled = enabled;
    if (!enabled) {
      _timer?.cancel();
      _timer = null;
      _pendingStructural = false;
      unawaited(store.clear());
    } else {
      scheduleSave();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _settings.removeListener(_onSettingsChanged);
  }
}
