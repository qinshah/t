import '../services/terminal_session.dart';

/// 一个终端标签：会话本身加上用于展示的名字与工作目录。
class TerminalTab {
  const TerminalTab({
    required this.id,
    required this.defaultTitle,
    required this.session,
    this.customTitle,
    this.initialCwd,
    this.cwd,
  });

  /// 稳定标识，用于关闭、选中与 widget key；不随标签顺序变化。
  final String id;

  /// 未重命名时的默认名字，形如「终端 N」。
  final String defaultTitle;

  /// 用户自定义的名字；为空时回退 [defaultTitle]。
  final String? customTitle;

  /// 该标签独占的终端会话。
  final ITerminalSession session;

  /// 创建/恢复时的起始目录；没有被 OSC 7 上报时作为兜底。
  final String? initialCwd;

  /// 当前工作目录；Shell 上报后更新。
  final String? cwd;

  /// 标签展示名，默认是「终端 N」。
  String get title {
    final custom = customTitle?.trim();
    return (custom == null || custom.isEmpty) ? defaultTitle : custom;
  }

  TerminalTab copyWith({
    String? defaultTitle,
    String? customTitle,
    bool clearCustomTitle = false,
    String? initialCwd,
    String? cwd,
    bool clearCwd = false,
  }) {
    return TerminalTab(
      id: id,
      defaultTitle: defaultTitle ?? this.defaultTitle,
      customTitle: clearCustomTitle ? null : (customTitle ?? this.customTitle),
      session: session,
      initialCwd: initialCwd ?? this.initialCwd,
      cwd: clearCwd ? null : (cwd ?? this.cwd),
    );
  }
}
