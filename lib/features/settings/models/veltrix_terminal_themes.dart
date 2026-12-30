import 'dart:ui' show Brightness;

import 'package:flutter/painting.dart';
import 'package:ghostty_dart_flutter/ghostty_dart_flutter.dart'
    show VtTerminalTheme;

/// 与 veltrix_ui 默认界面主题配套的终端配色。
///
/// 底色与文字取 veltrix_ui 默认主题的亮/暗中性色，16 色沿用终端引擎的
/// xterm 默认色板。
abstract final class VeltrixTerminalThemes {
  /// 按亮度取对应的一套色板。
  static VtTerminalTheme of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static final dark = VtTerminalTheme.defaultTheme.copyWith(
    background: const Color(0xFF0A0A0A),
    foreground: const Color(0xFFFAFAFA),
    cursor: const Color(0xFFE5E5E5),
    selection: const Color(0x66E5E5E5),
  );

  static final light = VtTerminalTheme.defaultTheme.copyWith(
    background: const Color(0xFFFFFFFF),
    foreground: const Color(0xFF0A0A0A),
    cursor: const Color(0xFF171717),
    selection: const Color(0x33171717),
  );
}
