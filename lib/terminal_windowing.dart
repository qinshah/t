// ignore_for_file: invalid_use_of_internal_member
// ignore_for_file: implementation_imports
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/src/widgets/_window.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'context_menu_integration.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/terminal/models/terminal_workspace_snapshot.dart';
import 'features/terminal/providers/terminal_tabs_provider.dart';
import 'features/terminal/services/terminal_session_store.dart';
import 'features/terminal/services/terminal_workspace_persistence.dart';

const _flags = String.fromEnvironment('FLUTTER_ENABLED_FEATURE_FLAGS');

/// 只有明确开启官方 windowing 的桌面构建才创建额外 View。
bool get supportsMultipleWindows =>
    (Platform.isMacOS || Platform.isWindows || Platform.isLinux) &&
    _flags.split(',').contains('windowing');

/// 右键菜单目标；null 值留给菜单取消事件。
final class TerminalWindowTarget {
  const TerminalWindowTarget.newWindow() : window = null;
  const TerminalWindowTarget(this.window);

  final TerminalWindowState? window;
}

/// 应用级窗口与标签协调器。
class TerminalWindows extends StatefulWidget {
  const TerminalWindows({
    super.key,
    this.initialWorkingDirectory,
    this.restoredWorkspace,
    this.sessionStore,
  });

  /// 冷启动右键菜单带入的目录，作为首个窗口首个终端的起始目录。
  final String? initialWorkingDirectory;

  /// 上次退出时保存的工作区；按窗口恢复标签。
  final TerminalWorkspaceSnapshot? restoredWorkspace;

  /// 终端列表存储；未传时使用内存实现（测试）。
  final TerminalSessionStore? sessionStore;

  static NavigatorState? appMenuNavigator() {
    final navigator = _TerminalWindowsState
        .instance
        ?.manager
        .windows
        .lastOrNull
        ?.navigatorKey
        .currentState;
    return navigator ?? rootNavigatorKey.currentState;
  }

  @override
  State<TerminalWindows> createState() => _TerminalWindowsState();
}

class _TerminalWindowsState extends State<TerminalWindows>
    with WidgetsBindingObserver {
  static _TerminalWindowsState? instance;
  late final TerminalWindowManager manager;

  @override
  void initState() {
    super.initState();
    instance = this;
    WidgetsBinding.instance.addObserver(this);
    manager = TerminalWindowManager(
      context.read<SettingsProvider>(),
      initialWorkingDirectory: widget.initialWorkingDirectory,
      restoredWorkspace: widget.restoredWorkspace,
      sessionStore: widget.sessionStore,
    );
    unawaited(
      bindOsContextMenuHandler(
        (workingDirectory) =>
            manager.openTab(workingDirectory: workingDirectory),
      ),
    );
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (manager.exiting) return AppExitResponse.exit;
    manager._exitApplication();
    return AppExitResponse.cancel;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (instance == this) instance = null;
    manager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WindowManager(
      initialWindows: [for (final window in manager.windows) window.entry],
    );
  }
}

/// 当前窗口作用域；所有窗口的 UI 与操作完全一致。
class TerminalWindowScope extends InheritedWidget {
  const TerminalWindowScope({
    super.key,
    required this.window,
    required super.child,
  });

  final TerminalWindowState window;

  static TerminalWindowScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TerminalWindowScope>()!;

  /// 非 windowing 构建（单窗口）下返回 null，调用方据此降级。
  static TerminalWindowScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TerminalWindowScope>();

  @override
  bool updateShouldNotify(TerminalWindowScope oldWidget) =>
      window != oldWidget.window;
}

class _WindowDelegate with WindowControllerDelegate {
  _WindowDelegate({required this.onClose, required this.onDestroyed});

  final VoidCallback onClose;
  final VoidCallback onDestroyed;

  @override
  void onWindowCloseRequested(WindowController controller) => onClose();

  @override
  void onWindowDestroyed() => onDestroyed();
}

/// 一个主窗口持有的独立标签状态。
class TerminalWindowState {
  TerminalWindowState(
    this.number,
    this.manager,
    this.controller, {
    this.initialTab = false,
    String? initialWorkingDirectory,
    SavedWindow? restoredWindow,
  }) : tabs = TerminalTabsProvider(
         theme: manager.settings.terminalThemeFor(
           WidgetsBinding.instance.platformDispatcher.platformBrightness,
         ),
         initialWorkingDirectory: initialWorkingDirectory,
         restoredWindow: restoredWindow,
       ) {
    tabs.onLastTabClosed = () => manager._onLastTabClosed(this);
  }

  final int number;
  final bool initialTab;
  final TerminalWindowManager manager;
  final WindowController controller;
  final TerminalTabsProvider tabs;
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  late final WindowEntry entry;
  bool closing = false;
}

/// 管理所有平级主窗口，统一处理迁移、关窗与进程退出。
class TerminalWindowManager extends ChangeNotifier {
  TerminalWindowManager(
    this.settings, {
    String? initialWorkingDirectory,
    TerminalWorkspaceSnapshot? restoredWorkspace,
    TerminalSessionStore? sessionStore,
  }) {
    _persistence = TerminalWorkspacePersistence(
      settings: settings,
      store: sessionStore ?? TerminalSessionStore.memory(),
      snapshot: _captureWorkspace,
    );
    final restoredWindows =
        restoredWorkspace?.windows
            .where((window) => window.tabs.isNotEmpty)
            .toList() ??
        const <SavedWindow>[];
    if (restoredWindows.isEmpty) {
      initial = _createWindow(initialWorkingDirectory: initialWorkingDirectory);
    } else {
      TerminalWindowState? first;
      for (var i = 0; i < restoredWindows.length; i++) {
        final window = _createWindow(
          restoredWindow: restoredWindows[i],
          initialWorkingDirectory: i == 0 ? initialWorkingDirectory : null,
        );
        first ??= window;
      }
      initial = first!;
    }
  }

  final SettingsProvider settings;
  final List<TerminalWindowState> _windows = [];
  late final TerminalWindowState initial;
  late final TerminalWorkspacePersistence _persistence;
  WindowRegistry? _registry;
  bool _exiting = false;
  int _nextWindowNumber = 0;

  /// 是否已经进入退出流程。
  bool get exiting => _exiting;

  List<TerminalWindowState> get windows => List.unmodifiable(_windows);

  TerminalWorkspaceSnapshot _captureWorkspace() {
    return TerminalWorkspaceSnapshot(
      windows: [
        for (final window in _windows)
          if (!window.closing)
            SavedWindow(
              activeTabId: window.tabs.activeTab?.id,
              tabs: [
                for (final tab in window.tabs.tabs)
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

  List<TerminalWindowState> otherWindows(TerminalWindowState current) =>
      _windows.where((window) => window != current && !window.closing).toList();

  /// 新建窗口，并默认带 1 个终端。
  ///
  /// 只用于用户主动「新建窗口」的入口；「移动到…→新窗口」直接调
  /// [_createWindow]（`withInitialTab` 保持 false），否则目标窗口会多出一个
  /// 空终端。
  void createWindow({String? workingDirectory}) {
    if (_exiting) return;
    _createWindow(
      withInitialTab: true,
      initialWorkingDirectory: workingDirectory,
    );
  }

  /// 在既有窗口里开一个终端标签；没有存活窗口时新建一个带终端的窗口。
  Future<void> openTab({String? workingDirectory}) async {
    if (_exiting) return;
    final existing = _windows.where((window) => !window.closing).lastOrNull;
    if (existing == null) {
      _createWindow(
        withInitialTab: true,
        initialWorkingDirectory: workingDirectory,
      );
      return;
    }
    await existing.tabs.createTab(workingDirectory: workingDirectory);
  }

  /// 创建窗口。
  ///
  /// [withInitialTab] 为 true 时该窗口首帧自动建 1 个终端；首个窗口恒为 true，
  /// 其余窗口由调用来源决定。[initialWorkingDirectory] 只作用于该窗口首个终端。
  TerminalWindowState _createWindow({
    bool withInitialTab = false,
    String? initialWorkingDirectory,
    SavedWindow? restoredWindow,
  }) {
    late final TerminalWindowState window;
    final controller = WindowController(
      size: const Size(800, 600),
      title: 't',
      delegate: _WindowDelegate(
        onClose: () => closeWindow(window),
        onDestroyed: () => _onDestroyed(window),
      ),
    );
    window = TerminalWindowState(
      ++_nextWindowNumber,
      this,
      controller,
      initialTab:
          restoredWindow == null && (_windows.isEmpty || withInitialTab),
      initialWorkingDirectory: initialWorkingDirectory,
      restoredWindow: restoredWindow,
    );
    window.entry = WindowEntry(
      controller: controller,
      builder: (context) {
        _registry = WindowRegistry.of(context);
        return TerminalWindowScope(
          window: window,
          child: TerminalApp(
            tabs: window.tabs,
            createInitialTab: window.initialTab,
            navigatorKey: window.navigatorKey,
          ),
        );
      },
    );
    window.tabs.onChanged = () => _persistence.scheduleSave();
    window.tabs.onCwdChanged = () => _persistence.scheduleSave(cwdOnly: true);
    _windows.add(window);
    debugPrint(
      'TerminalWindowing: create window ${window.number} view=${controller.rootView.viewId}',
    );
    if (_windows.length > 1) {
      _registry?.register(window.entry);
      notifyListeners();
    }
    return window;
  }

  void moveTab(
    TerminalWindowState source,
    String id,
    TerminalWindowTarget target,
  ) {
    final targetWindow = target.window;
    if (source.closing || (targetWindow != null && targetWindow.closing)) {
      return;
    }
    debugPrint(
      'TerminalWindowing: move $id from window ${source.number} to ${targetWindow?.number ?? "new"}',
    );
    // 新窗口先加入窗口列表，源窗口被移空时就不会被误判为最后窗口。
    final destination = targetWindow ?? _createWindow();
    final tab = source.tabs.detachTab(id);
    if (tab == null) return;
    if (source.tabs.tabs.isEmpty) closeWindow(source);
    // 等源 TerminalPanel 卸载后再挂载到目标 View，避免 FocusNode 同时 attach。
    _afterFrame(() {
      destination.tabs.attachTab(tab);
    });
  }

  void _onLastTabClosed(TerminalWindowState window) {
    if (_windows.length > 1 || settings.quitWhenLastClosed) {
      closeWindow(window);
    }
  }

  /// 所有关窗入口共用，原生关闭按钮不受 quitWhenLastClosed 影响。
  void closeWindow(TerminalWindowState window) {
    if (window.closing || _exiting) return;
    final isLast = _windows.every((other) => other == window || other.closing);
    window.closing = true;
    _registry?.unregister(window.entry);
    notifyListeners();
    _persistence.scheduleSave();
    _afterFrame(() {
      window.tabs.dispose();
      _windows.remove(window);
      window.controller.destroy();
      if (isLast) _exitApplication();
    });
  }

  void _onDestroyed(TerminalWindowState window) {
    if (!window.closing) {
      window.closing = true;
      window.tabs.dispose();
      _windows.remove(window);
      notifyListeners();
      _persistence.scheduleSave();
      if (_windows.isEmpty) _exitApplication();
    }
  }

  void _exitApplication() {
    if (_exiting) return;
    _exiting = true;
    // 先同步采集最终快照并开始落盘，再释放会话；否则会存成空列表。
    final listFlush = _persistence.flush();
    for (final window in _windows) {
      window.tabs.dispose();
    }
    _windows.clear();
    debugPrint('TerminalWindowing: exit application');
    unawaited(_finishExit(listFlush));
  }

  Future<void> _finishExit(Future<void> listFlush) async {
    try {
      await Future.wait<void>([settings.flushTerminalFontSize(), listFlush])
          .timeout(const Duration(milliseconds: 800));
    } catch (_) {
      // 落盘失败不应阻塞退出。
    }
    _persistence.dispose();
    await ServicesBinding.instance.exitApplication(AppExitType.required);
  }

  @override
  void dispose() {
    _persistence.dispose();
    super.dispose();
  }

  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // macOS 销毁原生窗口会同步触发引擎帧回调，必须等 scheduler 回 idle。
      scheduleMicrotask(action);
    });
    WidgetsBinding.instance.scheduleFrame();
  }
}
