import 'package:flutter_test/flutter_test.dart';
import 'package:t/features/terminal/services/ohos_root_shell.dart';

void main() {
  test('没有 telnetd 监听时 connect 返回 null', () async {
    // 端口 1 上不会有 root telnetd；普通设备就是这种情况，会话应回退当前用户。
    final backend = await OhosRootShell.connect(
      port: 1,
      timeout: const Duration(milliseconds: 300),
    );

    expect(backend, isNull);
  });
}
