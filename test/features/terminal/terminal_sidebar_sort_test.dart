import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghostty_dart_flutter/ghostty_dart_flutter.dart'
    show VtTerminalController, VtTerminalTheme;
import 'package:t/features/settings/models/setting.dart';
import 'package:t/features/settings/providers/settings_provider.dart';
import 'package:t/features/settings/services/settings_store.dart';
import 'package:t/features/terminal/providers/terminal_tabs_provider.dart';
import 'package:t/terminal_windowing.dart';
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
  testWidgets('拖拽标签后列表顺序更新', (tester) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Setting.store = SettingsStore.memory();
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    final manager = TerminalWindowManager(settings);
    addTearDown(manager.dispose);
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async => _FakeSession(),
    );
    addTearDown(provider.dispose);
    for (var i = 0; i < 3; i++) {
      await provider.createTab();
    }

    await tester.pumpWidget(
      TerminalWindowScope(
        window: manager.initial,
        child: VeltrixApp(
          theme: VeltrixThemeData.light(),
          home: ListenableBuilder(
            listenable: provider,
            builder: (context, _) => SizedBox(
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
      ),
    );
    await tester.pumpAndSettle();

    double topOf(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(topOf('终端 1') < topOf('终端 2'), isTrue);

    final start = tester.getCenter(find.text('终端 1'));
    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final target = tester.getCenter(find.text('终端 3'));
    await gesture.moveTo(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(provider.tabs.map((tab) => tab.title).toList(), [
      '终端 2',
      '终端 3',
      '终端 1',
    ]);
    expect(topOf('终端 1') > topOf('终端 3'), isTrue);
  });
}
