import 'dart:async';
import 'dart:typed_data';

/// 终端字节流的后端。
///
/// 界面只关心「字节往哪写、从哪读」，不关心背后是伪终端还是设备特权通道。
/// 本地 PTY（flutter_pty_new）与鸿蒙 root telnet 通道都实现该接口，
/// [LocalPtySession] 据此在两者之间选择。
abstract interface class TerminalBackend {
  /// 后端输出；VT 解析由 ghostty 负责，这里只透传原始字节。
  Stream<Uint8List> get output;

  /// 后端结束时完成。telnet 通道拿不到真实退出码，断开时以 0 完成。
  Future<int> get exitCode;

  /// 把键盘输入写进后端。
  void write(Uint8List data);

  /// 调整终端尺寸；实现方自己把 `(rows, columns)` 翻译成后端协议。
  void resize(int rows, int columns);

  /// 终止后端；重复调用必须安全。
  void kill();
}
