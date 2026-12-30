import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:t/features/settings/models/setting.dart';
import 'package:t/features/settings/providers/settings_provider.dart';
import 'package:t/features/settings/services/settings_store.dart';
import 'package:t/features/terminal/models/terminal_workspace_snapshot.dart';
import 'package:t/features/terminal/services/terminal_session_store.dart';
import 'package:t/features/terminal/services/terminal_workspace_persistence.dart';

void main() {
  group('TerminalWorkspaceSnapshot', () {
    test('JSON 往返保留窗口、活动标签与 cwd', () {
      const snapshot = TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            activeTabId: 'terminal-2',
            tabs: [
              SavedTab(
                id: 'terminal-1',
                title: '日志',
                customTitle: true,
                cwd: '/tmp',
              ),
              SavedTab(id: 'terminal-2', title: '终端 2', cwd: '/var'),
            ],
          ),
        ],
      );

      final restored = TerminalWorkspaceSnapshot.fromJson(snapshot.toJson())!;
      expect(restored.windows, hasLength(1));
      final window = restored.windows.single;
      expect(window.activeTabId, 'terminal-2');
      expect(window.tabs.map((tab) => tab.id), ['terminal-1', 'terminal-2']);
      expect(window.tabs.first.title, '日志');
      expect(window.tabs.first.customTitle, isTrue);
      expect(window.tabs.first.cwd, '/tmp');
      expect(window.tabs.last.cwd, '/var');
    });

    test('非法数据容错：版本不符、跳过坏项、去重、无效活动项回退', () {
      expect(
        TerminalWorkspaceSnapshot.fromJson({'version': 999, 'windows': []}),
        isNull,
      );
      expect(TerminalWorkspaceSnapshot.fromJson('not map'), isNull);

      final restored = TerminalWorkspaceSnapshot.fromJson({
        'version': 1,
        'windows': [
          {
            'activeTabId': 'missing',
            'tabs': [
              'bad',
              {'id': 'terminal-1', 'title': 'A'},
              {'id': 'terminal-1', 'title': '重复'},
              {
                'id': 'terminal-2',
                'title': 'B',
                'customTitle': true,
                'cwd': '',
              },
            ],
          },
          {'tabs': []},
        ],
      })!;
      expect(restored.windows, hasLength(1));
      expect(restored.windows.single.activeTabId, isNull);
      expect(restored.windows.single.tabs.map((tab) => tab.id), [
        'terminal-1',
        'terminal-2',
      ]);
      expect(restored.windows.single.tabs.last.customTitle, isTrue);
      expect(restored.windows.single.tabs.last.cwd, isNull);
    });
  });

  group('TerminalSessionStore', () {
    test('内存存储 save/load/clear', () async {
      final store = TerminalSessionStore.memory();
      expect(await store.load(), isNull);

      const snapshot = TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            tabs: [SavedTab(id: 'terminal-1', title: '终端 1', cwd: '/tmp')],
          ),
        ],
      );
      await store.save(snapshot);
      final loaded = await store.load();
      expect(loaded!.windows.single.tabs.single.cwd, '/tmp');

      await store.clear();
      expect(await store.load(), isNull);
    });

    test('文件存储读写、清空与损坏 JSON 回退', () async {
      final directory = Directory.systemTemp.createTempSync('t_session_store');
      addTearDown(() {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
      final store = TerminalSessionStore(
        directoryProvider: () async => directory,
      );

      const snapshot = TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            tabs: [SavedTab(id: 'terminal-1', title: '终端 1', cwd: '/tmp')],
          ),
        ],
      );
      await store.save(snapshot);
      final file = File('${directory.path}/terminals.json');
      expect(file.existsSync(), isTrue);
      expect((await store.load())!.windows, hasLength(1));

      file.writeAsStringSync('{broken');
      expect(await store.load(), isNull);

      await store.clear();
      expect(file.existsSync(), isFalse);
    });
  });

  group('TerminalWorkspacePersistence', () {
    late SettingsProvider settings;

    setUp(() {
      Setting.store = SettingsStore.memory();
      settings = SettingsProvider();
    });

    tearDown(() {
      settings.dispose();
    });

    testWidgets('结构变化短防抖、目录变化长防抖，flush 立即落盘', (tester) async {
      final store = TerminalSessionStore.memory();
      var snapshot = const TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            tabs: [SavedTab(id: 'terminal-1', title: '终端 1')],
          ),
        ],
      );
      final persistence = TerminalWorkspacePersistence(
        settings: settings,
        store: store,
        snapshot: () => snapshot,
      );
      addTearDown(persistence.dispose);

      persistence.scheduleSave();
      await tester.pump(const Duration(milliseconds: 250));
      expect(await store.load(), isNull);
      await tester.pump(const Duration(milliseconds: 60));
      expect((await store.load())?.windows, hasLength(1));

      snapshot = const TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            tabs: [SavedTab(id: 'terminal-1', title: '终端 1', cwd: '/new')],
          ),
        ],
      );
      persistence.scheduleSave(cwdOnly: true);
      await tester.pump(const Duration(milliseconds: 500));
      expect((await store.load())?.windows.single.tabs.single.cwd, isNull);
      await tester.pump(const Duration(milliseconds: 600));
      expect((await store.load())?.windows.single.tabs.single.cwd, '/new');

      snapshot = const TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            tabs: [SavedTab(id: 'terminal-1', title: '终端 1', cwd: '/flush')],
          ),
        ],
      );
      await persistence.flush();
      expect((await store.load())?.windows.single.tabs.single.cwd, '/flush');
    });

    testWidgets('关闭开关时清空存档并停止写入，重新开启后恢复保存', (tester) async {
      final store = TerminalSessionStore.memory();
      var snapshot = const TerminalWorkspaceSnapshot(
        windows: [
          SavedWindow(
            tabs: [SavedTab(id: 'terminal-1', title: '终端 1')],
          ),
        ],
      );
      final persistence = TerminalWorkspacePersistence(
        settings: settings,
        store: store,
        snapshot: () => snapshot,
      );
      addTearDown(persistence.dispose);

      persistence.scheduleSave();
      await tester.pump(const Duration(milliseconds: 350));
      expect(await store.load(), isNotNull);

      settings.setPersistTerminalTabs(false);
      await tester.pump();
      expect(await store.load(), isNull);

      persistence.scheduleSave();
      await tester.pump(const Duration(milliseconds: 500));
      expect(await store.load(), isNull);

      settings.setPersistTerminalTabs(true);
      await tester.pump(const Duration(milliseconds: 350));
      expect(await store.load(), isNotNull);
    });
  });
}
