import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghostty_dart_flutter/ghostty_dart_flutter.dart'
    show VtTerminalController, VtTerminalTheme;
import 'package:t/features/settings/models/setting.dart';
import 'package:t/features/settings/providers/settings_provider.dart';
import 'package:t/features/settings/services/settings_store.dart';
import 'package:t/features/terminal/providers/terminal_tabs_provider.dart';
import 'package:t/features/terminal/services/terminal_session.dart';
import 'package:t/features/terminal/widgets/terminal_sidebar.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

class _FakeSession implements ITerminalSession {
  @override
  VtTerminalController get controller => throw UnimplementedError();

  @override
  final FocusNode focusNode = FocusNode();

  @override
  void applyTheme(VtTerminalTheme theme) {}

  @override
  ValueChanged<String?>? onPwdChanged;

  @override
  Future<void> dispose() async => focusNode.dispose();
}

void main() {
  Future<TerminalTabsProvider> pumpSidebar(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Setting.store = SettingsStore.memory();
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async => _FakeSession(),
    );
    addTearDown(provider.dispose);
    await provider.createTab();
    await provider.createTab();

    await tester.pumpWidget(
      ListenableBuilder(
        listenable: provider,
        builder: (context, _) => VeltrixApp(
          theme: VeltrixThemeData.light(),
          home: SizedBox(
            width: 280,
            height: 800,
            child: TerminalSidebar(
              provider: provider,
              onTabSelected: provider.selectTab,
              onOpenSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return provider;
  }

  Future<void> openRename(WidgetTester tester, String title) async {
    await tester.tapAt(
      tester.getCenter(find.text(title)),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  }

  testWidgets('上下文菜单首项重命名，失去焦点后保存', (tester) async {
    final provider = await pumpSidebar(tester);
    final id = provider.tabs.first.id;
    final initialTitle = provider.tabs.first.title;

    await openRename(tester, initialTitle);
    await tester.enterText(find.byType(TextField), '构建终端');
    // 模拟点击别处导致失焦。
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    expect(provider.tabs.first.title, '构建终端');
    expect(provider.tabs.first.customTitle, '构建终端');
    expect(provider.tabs.first.id, id);
  });

  testWidgets('Enter 保存、Esc 取消、空名回退默认', (tester) async {
    final provider = await pumpSidebar(tester);
    final defaultTitle = provider.tabs.first.defaultTitle;

    await openRename(tester, defaultTitle);
    await tester.enterText(find.byType(TextField), '日志');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(provider.tabs.first.title, '日志');

    await openRename(tester, '日志');
    await tester.enterText(find.byType(TextField), '临时名字');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(provider.tabs.first.title, '日志');

    await openRename(tester, '日志');
    await tester.enterText(find.byType(TextField), '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(provider.tabs.first.title, defaultTitle);
    expect(provider.tabs.first.customTitle, isNull);
  });
}
