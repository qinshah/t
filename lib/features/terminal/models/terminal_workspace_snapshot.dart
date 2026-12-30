/// 持久化的终端工作区快照；只包含基本类型，便于写成 JSON。
class TerminalWorkspaceSnapshot {
  const TerminalWorkspaceSnapshot({
    this.version = currentVersion,
    this.windows = const [],
  });

  static const int currentVersion = 1;

  final int version;
  final List<SavedWindow> windows;

  bool get hasRestorableTabs => windows.any((window) => window.tabs.isNotEmpty);

  Map<String, Object?> toJson() => {
    'version': version,
    'windows': [for (final window in windows) window.toJson()],
  };

  static TerminalWorkspaceSnapshot? fromJson(Object? json) {
    if (json is! Map) return null;
    final rawVersion = json['version'];
    if (rawVersion != currentVersion) return null;
    final rawWindows = json['windows'];
    if (rawWindows is! List) return null;

    final seenIds = <String>{};
    final windows = <SavedWindow>[];
    for (final rawWindow in rawWindows) {
      final window = SavedWindow.fromJson(rawWindow, seenIds: seenIds);
      if (window != null) windows.add(window);
    }
    return TerminalWorkspaceSnapshot(windows: windows);
  }
}

class SavedWindow {
  const SavedWindow({this.activeTabId, this.tabs = const []});

  final String? activeTabId;
  final List<SavedTab> tabs;

  Map<String, Object?> toJson() => {
    if (activeTabId != null) 'activeTabId': activeTabId,
    'tabs': [for (final tab in tabs) tab.toJson()],
  };

  static SavedWindow? fromJson(Object? json, {Set<String>? seenIds}) {
    if (json is! Map) return null;
    final rawTabs = json['tabs'];
    if (rawTabs is! List) return null;

    final tabs = <SavedTab>[];
    for (final rawTab in rawTabs) {
      final tab = SavedTab.fromJson(rawTab);
      if (tab == null) continue;
      if (seenIds != null && !seenIds.add(tab.id)) continue;
      tabs.add(tab);
    }
    if (tabs.isEmpty) return null;
    final active = json['activeTabId'];
    final activeId = active is String && tabs.any((tab) => tab.id == active)
        ? active
        : null;
    return SavedWindow(activeTabId: activeId, tabs: tabs);
  }
}

class SavedTab {
  const SavedTab({
    required this.id,
    required this.title,
    this.customTitle = false,
    this.cwd,
  });

  final String id;
  final String title;
  final bool customTitle;
  final String? cwd;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    if (customTitle) 'customTitle': true,
    if (cwd != null) 'cwd': cwd,
  };

  static SavedTab? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final title = json['title'];
    if (title is! String || title.isEmpty) return null;
    final custom = json['customTitle'] == true;
    final cwd = json['cwd'];
    return SavedTab(
      id: id,
      title: title,
      customTitle: custom,
      cwd: cwd is String && cwd.isNotEmpty ? cwd : null,
    );
  }
}
