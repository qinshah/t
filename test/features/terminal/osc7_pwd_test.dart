import 'package:flutter_test/flutter_test.dart';
import 'package:t/features/terminal/services/osc7_pwd.dart';

void main() {
  group('parseReportedPwd', () {
    test('空值与空路径返回 null', () {
      expect(parseReportedPwd(''), isNull);
      expect(parseReportedPwd('   '), isNull);
      expect(parseReportedPwd('file://host'), isNull);
    });

    test('OSC 7 file URI 剥掉 scheme 与 host', () {
      expect(parseReportedPwd('file://host/home/user'), '/home/user');
      expect(parseReportedPwd('file:///home/user'), '/home/user');
      expect(parseReportedPwd('file://host/'), '/');
    });

    test('解码百分号编码并保留非法转义', () {
      expect(
        parseReportedPwd('file://host/home/user%20name/%E4%B8%AD%E6%96%87'),
        '/home/user name/中文',
      );
      expect(parseReportedPwd('file://host/%ZZ'), '/%ZZ');
    });

    test('裸路径与 Windows 盘符路径', () {
      expect(parseReportedPwd('/tmp/a b'), '/tmp/a b');
      expect(parseReportedPwd(r'C:\Users\me'), r'C:\Users\me');
      expect(parseReportedPwd('file://host/C:/Users/me'), 'C:/Users/me');
    });
  });
}
