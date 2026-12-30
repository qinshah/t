/// 解析 Shell/program 上报的当前目录（OSC 7、OSC 9;9、OSC 1337）。
///
/// 空字符串或空路径返回 `null`；`file://` URI 会剥掉 scheme 与 authority，
/// 做百分号解码，并把 Windows 的 `/C:/...` 还原成 `C:/...`。
String? parseReportedPwd(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  String path;
  if (trimmed.startsWith('file://')) {
    final rest = trimmed.substring('file://'.length);
    final slash = rest.indexOf('/');
    if (slash < 0) return null;
    path = _decodePercent(rest.substring(slash));
    if (RegExp(r'^/[A-Za-z]:[/\\]').hasMatch(path)) {
      path = path.substring(1);
    }
  } else {
    path = _decodePercent(trimmed);
  }
  return path.isEmpty ? null : path;
}

String _decodePercent(String value) {
  if (!value.contains('%')) return value;
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}
