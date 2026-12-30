import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pty_new/flutter_pty_new.dart';
import 'package:ghostty_dart/ghostty_dart.dart' show VtTerminalEffects;
import 'package:ghostty_dart_flutter/ghostty_dart_flutter.dart';

import 'ohos_root_shell.dart';
import 'osc7_pwd.dart';
import 'shell_integration.dart';
import 'terminal_backend.dart';
import 'terminal_session.dart';
import 'terminal_shell.dart';

/// 由本地伪终端（PTY）支撑的终端会话。
///
/// libghostty-vt 负责 VT 解析、屏幕缓冲与重绘；flutter_pty_new 负责真正
/// 跑 Shell。两者之间只连三根线：
///   * 后端输出 → `controller.writeBytes`
///   * `controller.onOutput` → 后端写入
///   * `controller.onResize` → 后端尺寸
///
/// 鸿蒙开发镜像上还会先探测回环 root telnetd：拿到特权通道就直接用它，
/// 拿不到再回退到应用 uid 的 PTY。普通 PTY 延迟到首次拿到真实行列数
/// （首帧布局完成）时才启动，避免用 80×24 的假尺寸起进程，让全屏程序
/// 一上来就按错误宽度排版。
class LocalPtySession implements ITerminalSession {
  LocalPtySession._({required this.shell});

  /// 创建一个本地终端会话。
  ///
  /// [shell] 仅用于测试注入；生产按平台自动推导。
  /// [theme] 是启动时的终端配色，之后可通过 [applyTheme] 覆盖。
  /// [workingDirectory] 是 Shell 的起始目录；`null` 表示沿用 [ShellSpec]
  /// 的缺省目录（通常是用户主目录）。
  /// [connectRoot] 仅用于测试注入 root 通道；生产按平台自行探测。
  static Future<LocalPtySession> create({
    ShellSpec? shell,
    VtTerminalTheme theme = VtTerminalTheme.defaultTheme,
    String? workingDirectory,
    Future<TerminalBackend?> Function()? connectRoot,
  }) async {
    final baseSpec =
        (shell ??
                resolveShellSpec(
                  operatingSystem: Platform.operatingSystem,
                  environment: Platform.environment,
                ))
            .copyWith(workingDirectory: workingDirectory);
    // root 通道必须在返回会话前确定，否则标签已经建好却要等首帧才知道
    // 用的是哪个身份。探测失败一律回退当前用户，不影响启动。
    final root = await _tryConnectRoot(connectRoot);
    final spec = root == null && shell == null
        ? await ShellIntegration.apply(baseSpec)
        : baseSpec;

    final session = LocalPtySession._(shell: spec);
    // 回调在视图开始写数据之后才会触发，此时控制器已经就绪。
    session._controller = VtTerminalController(
      theme: theme,
      onOutput: session._writeToBackend,
      onResize: (cols, rows, pixelWidth, pixelHeight) =>
          session._resize(cols, rows),
    );
    session._installPwdTracking();
    if (root != null) session._attach(root);
    return session;
  }

  /// 探测设备特权通道；没有 `connectRoot` 时只在鸿蒙上尝试回环 telnetd。
  static Future<TerminalBackend?> _tryConnectRoot(
    Future<TerminalBackend?> Function()? connectRoot,
  ) async {
    try {
      if (connectRoot != null) return await connectRoot();
      if (Platform.operatingSystem != 'ohos') return null;
      return await OhosRootShell.connect();
    } catch (error, stackTrace) {
      debugPrint('LocalPtySession: root 通道探测失败，回退当前用户: $error\n$stackTrace');
      return null;
    }
  }

  late final VtTerminalController _controller;

  @override
  VtTerminalController get controller => _controller;

  @override
  final FocusNode focusNode = FocusNode(debugLabel: 'terminal-pty');

  /// 当前工作目录变化回调；`null` 表示清空或完整重置。
  ValueChanged<String?>? _onPwdChanged;

  @override
  set onPwdChanged(ValueChanged<String?>? callback) => _onPwdChanged = callback;

  /// 监听 Shell/program 通过 OSC 7 / OSC 9;9 / OSC 1337 上报的目录。
  ///
  /// 回调在终端处理字节的过程中触发，延迟到微任务再交给上层，避免在
  /// libghostty 调用栈里触发界面或持久化逻辑。
  void _installPwdTracking() {
    final terminal = _controller.terminal;
    terminal.onPwdChanged = (raw) {
      final parsed = raw.isEmpty ? null : parseReportedPwd(raw);
      scheduleMicrotask(() {
        if (_disposed) return;
        _onPwdChanged?.call(parsed);
      });
    };
    terminal.onReset = () {
      scheduleMicrotask(() {
        if (_disposed) return;
        _onPwdChanged?.call(null);
      });
    };
  }

  @override
  void applyTheme(VtTerminalTheme theme) {
    if (_disposed) return;
    _controller.theme = theme;
  }

  /// 本次会话用于启动 Shell 的参数。
  final ShellSpec shell;

  TerminalBackend? _backend;
  StreamSubscription<Uint8List>? _output;
  bool _exited = false;
  bool _disposed = false;

  /// 终端尺寸的唯一入口，由 `VtTerminalView` 的 `onResize` 驱动。
  ///
  /// 首次调用启动 PTY；此后只转发尺寸变化。flutter_pty_new 的
  /// `Pty.resize(rows, cols)` 与 `onResize(cols, rows)` 参数顺序相反，
  /// 这里显式按 `(rows, cols)` 传参，避免全屏程序布局错乱。
  void _resize(int cols, int rows) {
    if (_disposed || _exited) return;
    if (cols <= 0 || rows <= 0) return;

    final backend = _backend;
    if (backend == null) {
      _startPty(cols, rows);
      return;
    }
    backend.resize(rows, cols);
  }

  /// 启动 PTY 并接好双向管线。
  ///
  /// 构造 `Pty` 即 spawn 进程；失败时不向上抛异常，而是把错误写进终端，
  /// 让界面仍有一个可解释的状态。
  void _startPty(int cols, int rows) {
    try {
      _attach(_createPty(cols, rows));
    } catch (error, stackTrace) {
      debugPrint('LocalPtySession: 启动 PTY 失败: $error\n$stackTrace');
      _markExited();
      controller.write('\r\n无法启动本地终端：$error\r\n');
    }
  }

  /// 接上后端：输出进终端，退出时标记会话结束。
  void _attach(TerminalBackend backend) {
    _backend = backend;
    _output = backend.output.listen(
      controller.writeBytes,
      onError: (Object _) => _markExited(),
    );
    unawaited(backend.exitCode.then((_) => _markExited()));
  }

  void _writeToBackend(Uint8List data) {
    if (_disposed || _exited || data.isEmpty) return;
    try {
      _backend?.write(data);
    } catch (error) {
      // PTY 已关闭时写入失败；进程退出会通过 exitCode 反映出来。
      debugPrint('LocalPtySession: 写入后端失败: $error');
    }
  }

  /// 创建 PTY 后端。
  ///
  /// flutter_pty_new 在 macOS 上固定以相对工作目录的路径
  /// `flutter_pty_new.framework/flutter_pty_new` 打开动态库，而 app 从
  /// `flutter run` 启动时工作目录是工程根目录，直接加载会失败。
  /// 这里在构造期间临时把工作目录切到 app bundle 的 `Contents/Frameworks`，
  /// 让库自身的相对路径命中；Shell 的起始目录因此必须显式指定。
  TerminalBackend _createPty(int cols, int rows) {
    final workingDirectory = shell.workingDirectory;
    if (Platform.operatingSystem == 'ohos') {
      // 鸿蒙的 flutter_pty_new 没有可用的 chdir spawn action，插件遇到
      // workingDirectory 会用 `sh -c "cd '<dir>' && exec '<shell>'"` 包一层，
      // 在 PC 模拟器的应用沙箱里二次 exec 会被拒绝。改为临时切换父进程工作
      // 目录后直接 spawn，让子进程继承该目录。
      return _spawnInheritingDirectory(cols, rows, workingDirectory);
    }
    if (!Platform.isMacOS) {
      return _spawn(cols, rows, workingDirectory);
    }
    final frameworks = _macosFrameworksDirectory();
    if (frameworks == null) {
      return _spawn(cols, rows, workingDirectory);
    }
    final original = Directory.current;
    Directory.current = frameworks;
    try {
      return _spawn(cols, rows, workingDirectory ?? original.path);
    } finally {
      Directory.current = original;
    }
  }

  /// 临时切换进程工作目录后直接 spawn，子进程继承该目录。
  ///
  /// `Pty.start` 在父进程里同步完成 spawn，期间没有其他 Dart 代码执行，
  /// 因此切换 `Directory.current` 不会影响别处解析相对路径。
  TerminalBackend _spawnInheritingDirectory(
    int cols,
    int rows,
    String? workingDirectory,
  ) {
    if (workingDirectory == null) return _spawn(cols, rows, null);
    final original = Directory.current;
    try {
      Directory.current = workingDirectory;
    } on FileSystemException {
      // 目录在启动瞬间被删除等异常情况：退回继承进程当前目录。
      return _spawn(cols, rows, null);
    }
    try {
      return _spawn(cols, rows, null);
    } finally {
      Directory.current = original;
    }
  }

  TerminalBackend _spawn(int cols, int rows, String? workingDirectory) {
    return _PtyTerminalBackend(
      Pty.start(
        shell.program,
        arguments: shell.arguments,
        workingDirectory: workingDirectory,
        environment: shell.environment,
        rows: rows,
        columns: cols,
      ),
    );
  }

  Directory? _macosFrameworksDirectory() {
    final contentsDir = File(Platform.resolvedExecutable).parent.parent;
    final frameworks = Directory('${contentsDir.path}/Frameworks');
    return frameworks.existsSync() ? frameworks : null;
  }

  void _markExited() {
    if (_disposed) return;
    _exited = true;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    final output = _output;
    _output = null;
    await output?.cancel();

    final backend = _backend;
    _backend = null;
    backend?.kill();

    _controller.terminal
      ..onPwdChanged = null
      ..onReset = null;
    _onPwdChanged = null;
    controller.dispose();
    focusNode.dispose();
  }
}

/// 把 flutter_pty_new 的 [Pty] 适配成 [TerminalBackend]。
class _PtyTerminalBackend implements TerminalBackend {
  _PtyTerminalBackend(this._pty);

  final Pty _pty;

  @override
  Stream<Uint8List> get output => _pty.output;

  @override
  Future<int> get exitCode => _pty.exitCode;

  @override
  void write(Uint8List data) => _pty.write(data);

  @override
  void resize(int rows, int columns) => _pty.resize(rows, columns);

  @override
  void kill() {
    try {
      // Unix 上交互式 bash/zsh 会忽略 SIGTERM，用 SIGHUP 才能像关窗口一样
      // 结束 Shell；Windows 没有信号，按默认终止。
      _pty.kill(
        Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sighup,
      );
    } catch (_) {
      // 进程可能已经自然退出，kill 失败不应阻塞资源释放。
    }
  }
}
