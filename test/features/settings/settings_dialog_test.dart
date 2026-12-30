import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:t/features/settings/models/setting.dart';
import 'package:t/features/settings/providers/settings_provider.dart';
import 'package:t/features/settings/services/settings_store.dart';
import 'package:t/features/settings/widgets/settings_dialog.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

void main() {
  late SettingsProvider settings;

  setUp(() {
    Setting.store = SettingsStore.memory();
    settings = SettingsProvider();
  });

  tearDown(() {
    settings.dispose();
  });

  Widget host() {
    return ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: VeltrixApp(
        theme: VeltrixThemeData.light(),
        home: Builder(
          builder: (context) => Center(
            child: Button(
              onPressed: () => showSettingsDialog<void>(context),
              child: const Text('打开设置'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
  }

  final dialogPanel = find.byKey(const ValueKey('settings-dialog'));
  final resetButton = find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == '恢复默认',
  );

  testWidgets('宽屏使用不占满的对话框，并展示配置项与入口', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);

    expect(find.text('深色模式'), findsOneWidget);
    expect(find.text('主题色'), findsOneWidget);
    expect(find.text('终端深色模式'), findsOneWidget);
    expect(find.text('终端字号'), findsOneWidget);
    expect(find.text('自动退出'), findsOneWidget);
    expect(find.text('终端配色'), findsNothing);
    expect(dialogPanel, findsOneWidget);
    final size = tester.getSize(dialogPanel);
    // 宽屏对话框限制最大尺寸，不是铺满窗口。
    expect(size.width, lessThanOrEqualTo(520));
    expect(size.height, lessThanOrEqualTo(560));
    // 默认值下没有恢复按钮。
    expect(resetButton, findsNothing);
    expect(find.text('自动'), findsNWidgets(2));
    expect(find.text('暗色'), findsNWidgets(2));
    expect(find.text('亮色'), findsNWidgets(2));

    await tester.scrollUntilVisible(find.text('检查更新'), 200);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('图片渲染测试'), findsOneWidget);
    expect(find.text('关于 t'), findsOneWidget);
  });

  testWidgets('主题色可切换为 Solarized 并恢复默认', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);

    await tester.tap(find.text('Solarized'));
    await tester.pumpAndSettle();
    expect(settings.themeColor, ThemeColor.solarized);
    expect(resetButton, findsOneWidget);

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    expect(settings.themeColor, ThemeColor.defaultTheme);
    expect(resetButton, findsNothing);
  });

  testWidgets('窄屏铺满窗口', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host());
    await openDialog(tester);

    expect(tester.getSize(dialogPanel), const Size(400, 800));
    expect(find.text('深色模式'), findsOneWidget);
    expect(find.text('终端深色模式'), findsOneWidget);
  });

  testWidgets('宽屏点击对话框外部关闭', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);
    expect(dialogPanel, findsOneWidget);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(dialogPanel, findsNothing);
  });

  testWidgets('对话框打开后跨过断点会实时切换形态', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);
    final wideSize = tester.getSize(dialogPanel);
    expect(wideSize.width, lessThanOrEqualTo(520));
    expect(wideSize.height, lessThanOrEqualTo(560));

    // 不关闭对话框，直接把窗口缩到断点以下。
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    expect(tester.getSize(dialogPanel), const Size(400, 800));
    expect(find.text('终端深色模式'), findsOneWidget);

    // 再拉宽，应该恢复成不占满的居中对话框。
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    final restoredSize = tester.getSize(dialogPanel);
    expect(restoredSize.width, lessThanOrEqualTo(520));
    expect(restoredSize.height, lessThanOrEqualTo(560));
  });

  testWidgets('修改后出现恢复按钮，点击回到默认', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);

    // 第一行是界面深色模式；两个分段控件都含「暗色」，这里点第一处。
    await tester.tap(find.text('暗色').first);
    await tester.pumpAndSettle();
    expect(settings.themeMode, ThemeMode.dark);
    expect(resetButton, findsOneWidget);

    settings.setTerminalThemeMode(ThemeMode.light);
    await tester.pump();
    expect(resetButton, findsNWidgets(2));

    await tester.tap(resetButton.first);
    await tester.pumpAndSettle();
    expect(settings.themeMode, ThemeMode.system);
    expect(settings.terminalThemeMode, ThemeMode.light);
    expect(resetButton, findsOneWidget);
  });

  testWidgets('终端字号滑动条范围为 4–64，修改与恢复默认', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.min, minTerminalFontSize.toDouble());
    expect(slider.max, maxTerminalFontSize.toDouble());
    expect(slider.value, defaultTerminalFontSize.toDouble());
    expect(find.text('$defaultTerminalFontSize'), findsOneWidget);

    settings.setTerminalFontSize(24);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 24);
    expect(find.text('24'), findsOneWidget);
    expect(resetButton, findsOneWidget);

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    expect(settings.terminalFontSize, defaultTerminalFontSize);
    expect(find.text('$defaultTerminalFontSize'), findsOneWidget);
    expect(resetButton, findsNothing);

    // 清掉延迟写入的定时器，避免测试结束时还有 pending timer。
    await settings.flushTerminalFontSize();
  });

  testWidgets('自动退出开关可修改并恢复默认', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);
    expect(settings.quitWhenLastClosed, isTrue);

    await tester.scrollUntilVisible(find.text('自动退出'), 200);
    await tester.pumpAndSettle();
    final quitSwitch = find.byWidgetPredicate(
      (widget) => widget is Switch && widget.semanticLabel == '自动退出',
    );
    await tester.tap(quitSwitch);
    await tester.pumpAndSettle();
    expect(settings.quitWhenLastClosed, isFalse);
    expect(resetButton, findsOneWidget);

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    expect(settings.quitWhenLastClosed, isTrue);
    expect(resetButton, findsNothing);
  });

  testWidgets('点击开关项整行也能切换', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);
    expect(settings.quitWhenLastClosed, isTrue);

    await tester.tap(find.text('自动退出'));
    await tester.pumpAndSettle();
    expect(settings.quitWhenLastClosed, isFalse);

    await tester.tap(find.text('自动退出'));
    await tester.pumpAndSettle();
    expect(settings.quitWhenLastClosed, isTrue);
  });

  testWidgets('保存终端列表开关默认开启，可关闭与恢复', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);
    expect(settings.persistTerminalTabs, isTrue);

    await tester.scrollUntilVisible(find.text('保存终端列表'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存终端列表'));
    await tester.pumpAndSettle();
    expect(settings.persistTerminalTabs, isFalse);
    expect(resetButton, findsOneWidget);

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    expect(settings.persistTerminalTabs, isTrue);
    expect(resetButton, findsNothing);
  });

  testWidgets('系统右键菜单开关默认开启，可关闭与恢复', (tester) async {
    await tester.pumpWidget(host());
    await openDialog(tester);
    expect(settings.openFromContextMenu, isTrue);

    await tester.scrollUntilVisible(find.text('系统右键菜单'), 200);
    await tester.pumpAndSettle();
    expect(find.text('在系统右键菜单中显示“在此处打开 t”'), findsOneWidget);
    if (Platform.isMacOS) {
      expect(find.text('刷新权限'), findsOneWidget);
      expect(find.text('前往设置'), findsOneWidget);
    }

    final menuSwitch = find.byType(Switch).last;
    await tester.tap(menuSwitch);
    await tester.pumpAndSettle();
    expect(settings.openFromContextMenu, isFalse);
    if (Platform.isMacOS) {
      expect(find.text('刷新权限'), findsNothing);
    }

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    expect(settings.openFromContextMenu, isTrue);
  });
}
