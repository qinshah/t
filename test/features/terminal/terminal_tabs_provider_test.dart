import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghostty_dart_flutter/ghostty_dart_flutter.dart'
    show VtTerminalController, VtTerminalTheme;
import 'package:t/features/terminal/providers/terminal_tabs_provider.dart';
import 'package:t/features/terminal/services/terminal_session.dart';

class _FakeSession implements ITerminalSession {
  @override
  VtTerminalController get controller => throw UnimplementedError();

  @override
  final FocusNode focusNode = FocusNode();

  @override
  void applyTheme(VtTerminalTheme theme) {}

  @override
  Future<void> dispose() async {
    focusNode.dispose();
  }
}

void main() {
  testWidgets('reorderTabs 按新顺序重排并保留激活项', (tester) async {
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async => _FakeSession(),
    );
    addTearDown(provider.dispose);

    await provider.createTab();
    await provider.createTab();
    await provider.createTab();
    final before = provider.tabs;
    provider.selectTab(before.first.id);

    final reversed = before.reversed.toList();
    provider.reorderTabs(reversed);
    expect(provider.tabs.map((tab) => tab.id), reversed.map((tab) => tab.id));
    expect(provider.activeTab?.id, before.first.id);

    // 非法排列（重复、缺失）不改变顺序。
    provider.reorderTabs([before.first, before.first, before.first]);
    expect(provider.tabs.map((tab) => tab.id), reversed.map((tab) => tab.id));
  });
}
