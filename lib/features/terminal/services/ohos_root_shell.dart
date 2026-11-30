import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'terminal_backend.dart';

/// 通过回环 telnetd 拿到 root 的后端。
///
/// 鸿蒙开发镜像会预起
/// `busybox telnetd -l /system/bin/sh -b 127.0.0.1`；应用沙箱内的 Shell 只能是
/// 应用 uid（`ls`、`id` 等命令会因权限或 PATH 缺失而不可用），这条回环连接
/// 是这些镜像上唯一能拿到 root 提示符的通道。
///
/// 它不是自有 PTY：没有作业控制、信号语义与真实退出码，退出码只在断开时完成。
/// 无人监听时 [connect] 返回 `null`——普通设备或非开发镜像都属于这种正常情况，
/// 调用方据此回退到当前用户。
class OhosRootShell implements TerminalBackend {
  OhosRootShell._(this._socket, this._rows, this._columns) {
    _subscription = _socket.listen(
      _handle,
      onDone: _close,
      onError: (_) => _close(),
    );
  }

  /// 连接特权通道；没有 root telnetd 时在 [timeout] 内返回 `null`。
  ///
  /// 超时保持很短：普通设备会先被连接拒绝（立即失败），只有异常网络才会
  /// 走到超时，不至于拖慢新建标签。
  static Future<OhosRootShell?> connect({
    InternetAddress? address,
    int port = 23,
    int rows = 24,
    int columns = 80,
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    Socket socket;
    try {
      socket = await Socket.connect(
        address ?? InternetAddress.loopbackIPv4,
        port,
        timeout: timeout,
      );
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    }
    return OhosRootShell._(socket, rows, columns);
  }

  static const int _iac = 255;
  static const int _will = 251;
  static const int _wont = 252;
  static const int _do = 253;
  static const int _dont = 254;
  static const int _sb = 250;
  static const int _se = 240;
  static const int _optEcho = 1;
  static const int _optSga = 3;
  static const int _optNaws = 31;

  static const int _stateData = 0;
  static const int _stateIac = 1;
  static const int _stateCommand = 2;
  static const int _stateSubneg = 3;
  static const int _stateSubnegIac = 4;

  final Socket _socket;
  final StreamController<Uint8List> _output = StreamController<Uint8List>();
  final Completer<int> _exitCode = Completer<int>();
  late final StreamSubscription<Uint8List> _subscription;

  int _rows;
  int _columns;
  int _state = _stateData;
  int _pendingCommand = 0;
  bool _peerAskedForWindowSize = false;

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void write(Uint8List data) {
    final out = BytesBuilder();
    for (var i = 0; i < data.length; i++) {
      final byte = data[i];
      if (byte == _iac) {
        // 数据里的 0xFF 必须转义成两个 0xFF，否则会被当成 IAC。
        out.addByte(_iac);
        out.addByte(_iac);
      } else if (byte == 0x0d) {
        // telnet 的行结束是 CRLF；回车键只发 CR 时补一个 LF。
        out.addByte(0x0d);
        if (i + 1 >= data.length || data[i + 1] != 0x0a) out.addByte(0x0a);
      } else {
        out.addByte(byte);
      }
    }
    _send(out.takeBytes());
  }

  @override
  void resize(int rows, int columns) {
    _rows = rows;
    _columns = columns;
    if (_peerAskedForWindowSize) _sendWindowSize();
  }

  @override
  void kill() {
    _subscription.cancel();
    _socket.destroy();
    _close();
  }

  void _handle(Uint8List data) {
    final out = <int>[];
    for (final byte in data) {
      switch (_state) {
        case _stateData:
          if (byte == _iac) {
            _state = _stateIac;
          } else {
            out.add(byte);
          }
        case _stateIac:
          if (byte == _iac) {
            out.add(_iac);
            _state = _stateData;
          } else if (byte == _sb) {
            _state = _stateSubneg;
          } else if (byte == _will ||
              byte == _wont ||
              byte == _do ||
              byte == _dont) {
            _pendingCommand = byte;
            _state = _stateCommand;
          } else {
            _state = _stateData;
          }
        case _stateCommand:
          _negotiate(_pendingCommand, byte);
          _state = _stateData;
        case _stateSubneg:
          if (byte == _iac) _state = _stateSubnegIac;
        case _stateSubnegIac:
          _state = byte == _se ? _stateData : _stateSubneg;
      }
    }
    if (out.isNotEmpty && !_output.isClosed) {
      _output.add(Uint8List.fromList(out));
    }
  }

  void _negotiate(int command, int option) {
    if (command == _do) {
      if (option == _optNaws) {
        _peerAskedForWindowSize = true;
        _send([_iac, _will, _optNaws]);
        _sendWindowSize();
      } else {
        _send([_iac, _wont, option]);
      }
    } else if (command == _will) {
      // 回显留在对端：Shell 依赖终端回显用户的输入。
      _send([
        _iac,
        (option == _optEcho || option == _optSga) ? _do : _dont,
        option,
      ]);
    }
  }

  void _sendWindowSize() {
    final columns = _columns <= 0 ? 80 : _columns;
    final rows = _rows <= 0 ? 24 : _rows;
    _send([
      _iac,
      _sb,
      _optNaws,
      (columns >> 8) & 0xff,
      columns & 0xff,
      (rows >> 8) & 0xff,
      rows & 0xff,
      _iac,
      _se,
    ]);
  }

  void _send(List<int> data) {
    try {
      _socket.add(data);
    } on SocketException {
      _close();
    }
  }

  void _close() {
    if (!_output.isClosed) _output.close();
    if (!_exitCode.isCompleted) _exitCode.complete(0);
  }
}
