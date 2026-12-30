import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghostty_dart_flutter/ghostty_dart_flutter.dart'
    show VtTerminalController, VtTerminalTheme;
import 'package:t/features/terminal/models/terminal_workspace_snapshot.dart';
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
  ValueChanged<String?>? onPwdChanged;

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

  test('重命名标签：保存自定义名，空名回退默认名', () async {
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async => _FakeSession(),
    );
    addTearDown(provider.dispose);
    await provider.createTab();
    final tab = provider.tabs.single;
    final defaultTitle = tab.defaultTitle;

    var changed = 0;
    provider.onChanged = () => changed++;

    provider.renameTab(tab.id, '  构建  ');
    expect(provider.tabs.single.title, '构建');
    expect(provider.tabs.single.customTitle, '构建');
    expect(changed, 1);

    // 重命名为相同值不触发保存。
    provider.renameTab(tab.id, '构建');
    expect(changed, 1);

    provider.renameTab(tab.id, '   ');
    expect(provider.tabs.single.title, defaultTitle);
    expect(provider.tabs.single.customTitle, isNull);
    expect(changed, 2);
  });

  test('OSC 7 目录回调更新 cwd，清空时回退创建目录', () async {
    final sessions = <_FakeSession>[];
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async {
        final session = _FakeSession();
        sessions.add(session);
        return session;
      },
    );
    addTearDown(provider.dispose);
    await provider.createTab(workingDirectory: '/tmp/start');
    var cwdChanges = 0;
    provider.onCwdChanged = () => cwdChanges++;

    sessions.single.onPwdChanged?.call('/tmp/next');
    expect(provider.tabs.single.cwd, '/tmp/next');
    expect(cwdChanges, 1);

    // 相同目录不重复触发保存。
    sessions.single.onPwdChanged?.call('/tmp/next');
    expect(cwdChanges, 1);

    // 完整重置/清空回退到创建目录。
    sessions.single.onPwdChanged?.call(null);
    expect(provider.tabs.single.cwd, '/tmp/start');
    expect(cwdChanges, 2);
  });

  test('跨窗口移动后目录回调改绑到新 provider', () async {
    final sessions = <_FakeSession>[];
    final source = TerminalTabsProvider(
      createSession: (theme, dir) async {
        final session = _FakeSession();
        sessions.add(session);
        return session;
      },
    );
    addTearDown(source.dispose);
    await source.createTab(workingDirectory: '/tmp/a');
    final tab = source.tabs.single;
    final detached = source.detachTab(tab.id)!;
    expect(sessions.single.onPwdChanged, isNull);

    final destination = TerminalTabsProvider(
      createSession: (theme, dir) async => _FakeSession(),
    );
    addTearDown(destination.dispose);
    destination.attachTab(detached);
    sessions.single.onPwdChanged?.call('/tmp/moved');
    expect(destination.tabs.single.cwd, '/tmp/moved');
  });

  test('restoreTabs 恢复 id、名称、目录与活动标签，跳过缺失目录', () async {
    final directory = Directory.systemTemp.createTempSync('t_restore_tab');
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    final requestedDirs = <String?>[];
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async {
        requestedDirs.add(dir);
        return _FakeSession();
      },
      restoredWindow: SavedWindow(
        activeTabId: 'terminal-900002',
        tabs: [
          SavedTab(
            id: 'terminal-900001',
            title: 'Build',
            customTitle: true,
            cwd: '${directory.path}/missing',
          ),
          SavedTab(
            id: 'terminal-900002',
            title: '终端 900002',
            cwd: directory.path,
          ),
        ],
      ),
    );
    addTearDown(provider.dispose);

    expect(provider.hasPendingRestore, isTrue);
    await provider.restoreTabs();
    expect(provider.hasPendingRestore, isFalse);
    expect(provider.tabs.map((tab) => tab.id), [
      'terminal-900001',
      'terminal-900002',
    ]);
    expect(provider.tabs.first.title, 'Build');
    expect(provider.tabs.first.customTitle, 'Build');
    expect(provider.tabs.first.defaultTitle, '终端 900001');
    expect(provider.tabs.first.cwd, isNull);
    expect(provider.tabs.last.cwd, directory.path);
    expect(provider.activeTab?.id, 'terminal-900002');
    expect(requestedDirs, [null, directory.path]);

    // 恢复后分配器已推进，新标签不会与恢复的 id 冲突。
    await provider.createTab();
    expect(provider.tabs.last.id, 'terminal-900003');
  });

  test('恢复时会额外打开冷启动目录的标签', () async {
    final requestedDirs = <String?>[];
    final provider = TerminalTabsProvider(
      createSession: (theme, dir) async {
        requestedDirs.add(dir);
        return _FakeSession();
      },
      initialWorkingDirectory: '/tmp/cold-start',
      restoredWindow: const SavedWindow(
        tabs: [SavedTab(id: 'terminal-990001', title: '终端 990001')],
      ),
    );
    addTearDown(provider.dispose);

    await provider.restoreTabs();
    expect(provider.tabs, hasLength(2));
    expect(requestedDirs, [null, '/tmp/cold-start']);
    expect(provider.activeTab?.id, provider.tabs.last.id);
    expect(provider.tabs.last.id, isNot('terminal-990001'));
  });
}
