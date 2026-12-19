import Cocoa
import FinderSync

/// 从主 App 写入的共享配置读取的菜单项。
private struct MenuItemConfig: Decodable {
  let id: String
  let label: String
  let targets: [String]?
}

/// t 的 Finder 右键菜单扩展：每次弹出菜单时读取配置并动态生成菜单项，
/// 点击后直接启动本扩展所属路径下的主 App 并传入上下文参数。
class FinderSync: FIFinderSync {
  /// 兜底用的唯一 URL scheme（与扩展 bundle id 对应）。
  private static var urlScheme: String {
    let id = Bundle.main.bundleIdentifier ?? ""
    return "oscontextmenu-"
      + id.lowercased().replacingOccurrences(of: ".", with: "-")
  }

  override init() {
    super.init()
    // 监控所有目录，让菜单项在任意位置右键时都可见。
    FIFinderSyncController.default().directoryURLs = [
      URL(fileURLWithPath: "/")
    ]
    log("init bundle=\(Bundle.main.bundleIdentifier ?? "") url=\(Bundle.main.bundleURL.path)")
  }

  override func menu(for menuKind: FIMenuKind) -> NSMenu {
    let menu = NSMenu(title: "")
    let items = loadItems()
    log("menu kind=\(menuKind.rawValue) items=\(items.count)")

    for item in items {
      let targets = Set(item.targets ?? ["files", "folders"])
      let visible: Bool
      switch menuKind {
      case .contextualMenuForItems:
        // 沙盒扩展里对选中项调用 resourceValues 可能失败，这里不区分文件/文件夹，
        // 只要菜单项面向选中项就展示；具体目录由主 App 解析。
        visible = targets.contains("files") || targets.contains("folders")
      case .contextualMenuForContainer:
        visible = targets.contains("background")
      case .contextualMenuForSidebar:
        visible = targets.contains("files") || targets.contains("folders")
      default:
        visible = false
      }
      guard visible else { continue }

      let menuItem = NSMenuItem(
        title: item.label,
        action: #selector(handleAction(_:)),
        keyEquivalent: ""
      )
      menuItem.target = self
      menuItem.representedObject = item.id
      menu.addItem(menuItem)
    }
    return menu
  }

  @objc func handleAction(_ sender: NSMenuItem) {
    let represented = sender.representedObject.map { String(describing: $0) } ?? "nil"
    log("action raw title=\(sender.title) tag=\(sender.tag) rep=\(represented)")
    let id = loadItems().first(where: { $0.label == sender.title })?.id
      ?? (sender.representedObject as? String)
    guard let id = id else {
      log("action id missing")
      return
    }
    let controller = FIFinderSyncController.default()
    let urls = controller.selectedItemURLs() ?? []
    let directory = controller.targetedURL()?.path
    log("action id=\(id) paths=\(urls.map { $0.path }) dir=\(directory ?? "")")
    launchContainingApp(
      id: id,
      paths: urls.map { $0.path },
      directory: directory
    )
  }

  /// 直接启动本扩展所属路径下的主 App，并传入上下文参数。
  ///
  /// 不经过 URL scheme 的 LaunchServices 路由，Debug/Release 或多副本时
  /// 点哪份扩展就启动哪份 App。
  private func launchContainingApp(
    id: String,
    paths: [String],
    directory: String?
  ) {
    let appURL = Bundle.main.bundleURL
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    writePendingAction(id: id, paths: paths, directory: directory)

    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.activates = true
    log("launch app=\(appURL.path) id=\(id) dir=\(directory ?? "")")
    NSWorkspace.shared.openApplication(
      at: appURL,
      configuration: configuration
    ) { _, error in
      if let error = error {
        self.log("launch failed: \(error)")
        // 兜底：直接按路径启动失败时退回 URL scheme。
        var components = URLComponents()
        components.scheme = FinderSync.urlScheme
        components.host = "action"
        var items = [URLQueryItem(name: "id", value: id)]
        if let directory = directory {
          items.append(URLQueryItem(name: "dir", value: directory))
        }
        for path in paths {
          items.append(URLQueryItem(name: "path", value: path))
        }
        components.queryItems = items
        if let url = components.url {
          self.log("fallback url=\(url.absoluteString)")
          NSWorkspace.shared.open(url)
        }
      } else {
        self.log("launch ok")
      }
    }
  }

  /// 把点击上下文写入扩展容器，主 App 启动时读取并消费。
  private func writePendingAction(
    id: String,
    paths: [String],
    directory: String?
  ) {
    guard
      let support = FileManager.default.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first
    else {
      return
    }
    let dir = support.appendingPathComponent(
      "os_context_menu",
      isDirectory: true
    )
    var action: [String: Any] = ["itemId": id, "paths": paths]
    if let directory = directory {
      action["directory"] = directory
    }
    do {
      try FileManager.default.createDirectory(
        at: dir,
        withIntermediateDirectories: true
      )
      let data = try JSONSerialization.data(
        withJSONObject: action,
        options: [.prettyPrinted, .sortedKeys]
      )
      try data.write(
        to: dir.appendingPathComponent("pending_action.json"),
        options: .atomic
      )
      log("wrote pending_action id=\(id)")
    } catch {
      log("write pending_action failed: \(error)")
    }
  }

  private func loadItems() -> [MenuItemConfig] {
    guard
      let support = FileManager.default.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first
    else {
      log("config: applicationSupportDirectory unavailable")
      return []
    }
    let url = support.appendingPathComponent(
      "os_context_menu/config.json"
    )
    guard let data = try? Data(contentsOf: url) else {
      log("config read failed path=\(url.path)")
      return []
    }
    guard let items = try? JSONDecoder().decode([MenuItemConfig].self, from: data)
    else {
      log("config decode failed path=\(url.path)")
      return []
    }
    return items
  }

  /// 把调试信息同时写到扩展容器里的 extension.log，便于排查扩展行为。
  private func log(_ message: String) {
    NSLog("[os_context_menu] \(message)")
    guard
      let support = FileManager.default.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first
    else {
      return
    }
    let directory = support.appendingPathComponent(
      "os_context_menu",
      isDirectory: true
    )
    let url = directory.appendingPathComponent("extension.log")
    let line = "\(Date()) \(message)\n"
    try? FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true
    )
    if let handle = try? FileHandle(forWritingTo: url) {
      handle.seekToEndOfFile()
      handle.write(Data(line.utf8))
      handle.closeFile()
    } else {
      try? Data(line.utf8).write(to: url, options: .atomic)
    }
  }
}
