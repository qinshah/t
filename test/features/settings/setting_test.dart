import 'package:flutter_test/flutter_test.dart';
import 'package:t/features/settings/models/setting.dart';
import 'package:t/features/settings/services/settings_store.dart';

void main() {
  setUp(() {
    Setting.store = SettingsStore.memory();
  });

  tearDown(() {
    Setting.store = SettingsStore.memory();
  });

  test('默认值', () {
    expect(Setting.themeMode.get(), ThemeMode.system);
    expect(Setting.themeColor.get(), ThemeColor.defaultTheme);
    expect(Setting.terminalThemeMode.get(), ThemeMode.system);
    expect(Setting.terminalFontSize.get(), defaultTerminalFontSize);
    expect(Setting.persistTerminalTabs.get(), isTrue);
    expect(Setting.quitWhenLastClosed.get(), isTrue);
    expect(Setting.themeMode.isDefault, isTrue);
    expect(Setting.themeColor.isDefault, isTrue);
    expect(Setting.terminalThemeMode.isDefault, isTrue);
    expect(Setting.terminalFontSize.isDefault, isTrue);
    expect(Setting.persistTerminalTabs.isDefault, isTrue);
    expect(Setting.quitWhenLastClosed.isDefault, isTrue);
  });

  test('set 只存基本类型，get 时再解码', () async {
    await Setting.themeMode.set(ThemeMode.dark);

    expect(Setting.store.get<String>('themeMode'), 'dark');
    expect(Setting.themeMode.get(), ThemeMode.dark);
    expect(Setting.themeMode.isDefault, isFalse);
  });

  test('恢复默认会删除存储项', () async {
    await Setting.terminalThemeMode.set(ThemeMode.light);
    expect(Setting.store.get<String>('terminalThemeMode'), 'light');

    await Setting.terminalThemeMode.reset();

    expect(Setting.store.get<String>('terminalThemeMode'), isNull);
    expect(Setting.terminalThemeMode.get(), ThemeMode.system);
    expect(Setting.terminalThemeMode.isDefault, isTrue);
  });

  test('设置回默认值等同于删除', () async {
    await Setting.quitWhenLastClosed.set(false);
    expect(Setting.store.get<bool>('quitWhenLastClosed'), isFalse);

    await Setting.quitWhenLastClosed.set(true);

    expect(Setting.store.get<bool>('quitWhenLastClosed'), isNull);
    expect(Setting.quitWhenLastClosed.get(), isTrue);
  });

  test('未知的模式名回退自动', () async {
    await Setting.store.put('themeMode', 'unknown');

    expect(Setting.themeMode.get(), ThemeMode.system);
  });

  test('保存终端列表默认开启，关闭后落盘，恢复默认删除', () async {
    await Setting.persistTerminalTabs.set(false);
    expect(Setting.store.get<bool>('persistTerminalTabs'), isFalse);
    expect(Setting.persistTerminalTabs.get(), isFalse);
    expect(Setting.persistTerminalTabs.isDefault, isFalse);

    await Setting.persistTerminalTabs.reset();
    expect(Setting.store.get<bool>('persistTerminalTabs'), isNull);
    expect(Setting.persistTerminalTabs.get(), isTrue);
    expect(Setting.persistTerminalTabs.isDefault, isTrue);
  });

  test('主题色存名称，未知值回退默认', () async {
    await Setting.themeColor.set(ThemeColor.solarized);
    expect(Setting.store.get<String>('themeColor'), 'solarized');
    expect(Setting.themeColor.get(), ThemeColor.solarized);
    expect(Setting.themeColor.isDefault, isFalse);

    await Setting.themeColor.reset();
    expect(Setting.themeColor.get(), ThemeColor.defaultTheme);

    await Setting.store.put('themeColor', 'unknown');
    expect(Setting.themeColor.get(), ThemeColor.defaultTheme);
  });

  test('字号存数字，读取时取整；恢复默认删除存储项', () async {
    await Setting.store.put('terminalFontSize', 20.0);
    expect(Setting.terminalFontSize.get(), 20);

    await Setting.terminalFontSize.set(24);
    expect(Setting.store.get<num>('terminalFontSize'), 24);

    await Setting.terminalFontSize.reset();
    expect(Setting.store.get<num>('terminalFontSize'), isNull);
    expect(Setting.terminalFontSize.get(), defaultTerminalFontSize);
  });

  test('标签翻译复用 ThemeMode', () {
    expect(ThemeMode.system.label, '自动');
    expect(ThemeMode.dark.label, '暗色');
    expect(ThemeMode.light.label, '亮色');
  });
}
