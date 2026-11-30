---
doc_type: research
project: t
status: draft
updated_at: 2026-11-30
---

# 技术预研 — 多主窗口方案可行性核验

本文件是 architecture 阶段的输入材料，只记录**已核实的事实**与**核实方法**。
未核实项明确标注，不用假设填空。

核验环境：Flutter `3.50.0+ohos-0.0.1-pre`（mise `oh3.50`，Engine `bf601093ad`，2026-11-09）。
引擎源码路径：`<FLUTTER_ROOT>/engine/src/flutter`，其中 `FLUTTER_ROOT = ~/.local/share/mise/installs/flutter/oh3.50`。

---

## 1. 关键结论摘要

| # | 结论 | 证据强度 |
|---|---|---|
| C1 | Flutter 官方「单引擎多 View」多窗口 API **已存在于本机 SDK**，macOS / Linux / Win32 / OHOS 均有实现 | 强（源码实读） |
| C1b | **本机已开启 windowing**：`~/.config/flutter/settings` 中 `"enable-windowing": true` | 强（配置文件实读） |
| C1c | **本机存在官方参考示例** `examples/multiple_windows`，含 macOS/Linux/Windows/OHOS 四平台完整 runner | 强（目录实读） |
| C2 | 该 API 仍标注 `@internal` + 「Do not use this API」，且 `windowingFeature` 在 `features.dart` 中**无 `enabledByDefault`**（依赖本机 `flutter config` 开启，新机器默认关闭） | 强（源码实读） |
| C2b | `WindowControllerDelegate.onWindowCloseRequested` **支持「延迟或阻止窗口关闭」**，判定表 #8/#9 可实现 | 强（源码实读） |
| C3 | macOS 的 `enableMultiView` 在**非 public 头文件**，应用侧无法合法调用；但 `FlutterWindowController` 内部已封装好整条路径 | 强（源码实读） |
| C4 | Windows 的 `FlutterDesktopViewControllerCreate(w, h, engine)` 在 **public 头**中导出，接受 engine 参数，即「多 View 共用一引擎」在 Windows 公开 API 层是可能的 | 强（源码实读） |
| C5 | Linux 的 `fl_view_new_for_engine(FlEngine*)` 在 **public 头** `fl_view.h` 中导出 | 强（源码实读） |
| C6 | `desktop_multi_window` 0.3.1 每窗口创建独立 engine（`FlutterViewController(project:)`），会话无法跨窗口迁移 | 强（pub.dev 元数据 + 上游源码） |
| C7 | `flutter_context_menu` 0.4.2 是纯 Dart 包，与本项目 SDK 约束兼容 | 强（pub.dev API 实读） |
| C8 | macOS `applicationShouldTerminateAfterLastWindowClosed` 当前返回 `true`，与需求冲突 | 强（本仓库源码） |
| C9 | Windows `window.SetQuitOnClose(true)` 当前关窗即退出，与需求冲突 | 强（本仓库源码） |

---

## 2. Flutter 官方 windowing API（本机 SDK 实读）

### 2.1 框架层已存在完整 API

`<FLUTTER_ROOT>/packages/flutter/lib/src/widgets/` 下存在以下文件（`ls` 实读，含时间戳）：

```
_window.dart            92405 B
_window_io.dart          1538 B
_window_macos.dart      37443 B
_window_linux.dart      59147 B
_window_win32.dart      63174 B
_window_ohos.dart       51413 B
_window_web.dart          865 B
_window_positioner.dart 20788 B
```

`_window.dart` 中公开的类型声明（`grep "^abstract class\|^class \|^mixin \|^sealed class\|^enum \|^final class"` 实读）：

| 类型 | 行号 | 作用 |
|---|---|---|
| `sealed class BaseWindowController extends ChangeNotifier` | 66 | 窗口控制器基类 |
| `mixin class WindowControllerDelegate` | 117 | 窗口事件回调 |
| `abstract class WindowController extends BaseWindowController` | 197 | 主窗口控制器 |
| `abstract class DialogWindowController` | 549 | 对话框窗口 |
| `abstract class TooltipWindowController` | 804 | 提示窗口 |
| `abstract class PopupWindowController` | 965 | 弹出窗口 |
| `abstract class SatelliteWindowController` | 1192 | 附属窗口 |
| `abstract class WindowingOwner` | 1386 | 平台窗口工厂 |
| `class Window extends StatelessWidget` | 1595 | 声明一个窗口 |
| `class DialogWindow` / `TooltipWindow` / `PopupWindow` / `SatelliteWindow` | 1696 / 1740 / 1806 / 1864 | 各类窗口 Widget |
| `class WindowScope extends InheritedModel` | 1931 | 窗口作用域 |
| `class WindowRegistry extends ChangeNotifier` | 2417 | **窗口注册表** |
| `class WindowEntry` | 2547 | 注册表条目 |
| `class WindowManager extends StatefulWidget` | 2597 | 窗口管理根 Widget |

配套的 Dart 引擎侧能力：`platformDispatcher.views`（`Iterable<FlutterView>`，
`<FLUTTER_ROOT>/bin/cache/pkg/sky_engine/lib/ui/platform_dispatcher.dart:198` 实读），
框架侧 `View`（`src/widgets/view.dart:75`）、`ViewCollection`（`view.dart:667`）、
`runWidget`（`src/widgets/binding.dart:2286`）。

**含义**：Flutter 官方多窗口路线在本机 SDK 里已是完整可用的代码，不是「需要自己写」的东西。

### 2.2 但它是实验特性，默认关闭

`<FLUTTER_ROOT>/packages/flutter/lib/src/foundation/_features.dart:1-24` 原文：

```dart
/// Whether the windowing feature is enabled for the current
/// application.
///
/// Do not use this API. Flutter will make breaking changes
/// to this API, even in patch versions.
///
/// If this returns `false`, `@internal` APIs in the following
/// files will throw an `UnsupportedError`:
///   1. packages/flutter/lib/src/widgets/_window.dart
///   ...
/// See: https://github.com/flutter/flutter/issues/30701.
@internal
bool isWindowingEnabled = debugEnabledFeatureFlags.contains('windowing');
```

`<FLUTTER_ROOT>/packages/flutter_tools/lib/src/features.dart:276-285` 原文：

```dart
const windowingFeature = Feature(
  name: 'support for windowing on macOS, Linux, and Windows',
  configSetting: 'enable-windowing',
  environmentOverride: 'FLUTTER_WINDOWING',
  runtimeId: 'windowing',
  master: FeatureChannelSetting(available: true),
);
```

**判定**：`master: FeatureChannelSetting(available: true)` **没有** `enabledByDefault: true`，
对比同文件里 `lldbDebugging` / `uiSceneMigration` 都有 `enabledByDefault: true`。
即 `windowing` 在 master 上「可用但默认关闭」，需显式开启；stable/beta 通道未声明，即不可用。

**但本机已显式开启**（`~/.config/flutter/settings` 实读）：

```json
{
  "ohos-sdk": "/Applications/DevEco-Studio.app/Contents/sdk",
  "enable-swift-package-manager": true,
  "enable-native-assets": true,
  "enable-dart-data-assets": true,
  "enable-windowing": true,
  "enable-macos-arm64-only": true
}
```

**选型约束（已收敛）**：
- 本机可用，且官方提供了 `examples/multiple_windows` 参考实现（macOS / Linux / Windows / OHOS 四平台 runner 齐全）。
- 但**新开发机与 CI 默认关闭**，必须在 README / CI / AGENTS.md 写明
  `flutter config --enable-windowing`，否则 windowing API 会抛 `UnsupportedError`。
- API 仍标注 `@internal`，上游声明会在 patch 版本做 breaking change ⇒ 必须收敛到适配层 + 固定 SDK 版本。

### 2.3 三平台原生侧的真实可用性

#### macOS

- `enableMultiView` 声明在 `shell/platform/darwin/macos/framework/Source/FlutterEngine_Internal.h:248`，
  实现于 `Source/FlutterEngine.mm:1087-1093`：
  ```objc
  - (void)enableMultiView {
    if (!_multiViewEnabled) {
      NSAssert(self.viewController == nil,
               @"Multiview can only be enabled before adding any view controllers.");
      _multiViewEnabled = YES;
    }
  }
  ```
- **public 头** `Headers/FlutterEngine.h` 中 `grep enableMultiView` **无结果** →
  应用侧（Runner）不能合法调用。
- 但引擎**内部**已封装完整路径：`Source/FlutterWindowController.mm:637/645/653/661` 四处调用
  `[engine enableMultiView]`，分别对应 `CreateRegularWindow` / `CreateDialogWindow` /
  `CreateTooltipWindow` / `CreatePopupWindow`（`InternalFlutter_WindowController_Create*` 函数）。
- public 头 `Headers/FlutterViewController.h:117` 有 `initWithEngine:nibName:bundle:`，
  注释称适用于「第一个及后续 Flutter view controller」。

**判定**：macOS 上「单引擎多 View」在引擎内部是支持的，但 `enableMultiView` 本身不在 public 头。
**应用侧不需要直接调它**：走 `--enable-windowing` 后由框架层 `_window_macos.dart` 驱动，
引擎内部 `FlutterWindowController` 会在挂 view controller **之前**调用 `enableMultiView`，
顺序正确，不会踩 §5.1 的断言。用私有 selector 手动调（脆、不可交付）**不允许**进产品。

#### Windows

- **public 头** `shell/platform/windows/public/flutter_windows.h:156-158` 导出：
  ```c
  FLUTTER_EXPORT FlutterDesktopViewControllerRef
  FlutterDesktopViewControllerCreate(int width, int height, FlutterDesktopEngineRef engine);
  ```
  注释原文（同文件 141-155 行）：*"Creates a view that hosts and displays the given engine
  instance. This takes ownership of |engine|... If |engine| is not already running, the view
  controller will start running it automatically."*
- 即 **Windows 公开 API 已支持「一个 engine 挂多个 view controller」**。

**判定**：Windows 是三平台里公开 API 最完备的一路；上一轮「Windows 公开头未导出」的结论
**不成立，已被推翻**。

#### Linux

- **public 头** `shell/platform/linux/public/flutter_linux/fl_view.h:60` 导出：
  ```c
  FlView* fl_view_new_for_engine(FlEngine* engine);
  ```
  注释在 52 行 `fl_view_new_for_engine:`。

**判定**：Linux 公开 API 支持，与 Windows 同级别。

### 2.4 Dart 侧「运行时新增窗口」的入口

`_window_macos.dart` / `_window_linux.dart` / `_window_win32.dart` 三文件合计 15.7 万字节，
说明各平台控制器实现完备。`_window_ohos.dart` 5.1 万字节（鸿蒙 fork 额外实现）。

**未核实**：`WindowingOwner`（`_window.dart:1386`）在非 `windowing` 特性下的行为——
`_WindowingOwnerUnsupported`（`_window.dart:1490`）表明特性关闭时是「不支持」实现，
调用应抛 `UnsupportedError`。**需在开发阶段实测**，验证方法见 §5。

---

## 3. `desktop_multi_window` 0.3.1（多引擎方案）

pub.dev API 实读（`https://pub.dev/api/packages/desktop_multi_window`）：

| 项 | 值 |
|---|---|
| 最新版 | 0.3.1 |
| 发布 | 2026-08-26T06:49:31Z |
| 环境 | `sdk >=3.5.0 <4.0.0`，`flutter >=3.0.0` |
| 平台 | macOS `FlutterMultiWindowPlugin` / Windows `DesktopMultiWindowPlugin` / Linux `DesktopMultiWindowPlugin` |
| 依赖 | 仅 `flutter`（无第三方） |

上游源码关键点（上一轮 architect 实读 `macos/.../FlutterMultiWindowPlugin.swift`）：

```swift
let project = FlutterDartProject()
project.dartEntrypointArguments = ["multi_window", windowId, config.arguments]
let flutterViewController = FlutterViewController(project: project)   // ← 新建 engine
window.contentViewController = flutterViewController
```

`FlutterViewController(project:)` 是 macOS 上「创建新 FlutterEngine」的构造器
（`Headers/FlutterViewController.h:98` 的 `initWithProject:nibName:bundle:`，
注释明确 *"this controller creates an engine"*）。

**判定（对本需求是硬否决）**：每窗口独立 engine ⇒ 独立 Dart isolate ⇒ 独立
`VtTerminalController`（持 FFI 原生句柄 + `FocusNode` + `Ticker`）与独立
`LocalPtySession`（持 `dart:io` `Process`/`Pty`）。二者**都无法跨 isolate 迁移**。
因此 PRD 的 **AC-F-003-7「移动后会话不重建、回看缓冲不丢、命令继续输出」无法满足**，
只能做「在目标窗口重建 PTY + 重放文本」的伪迁移，代价是进程中断 + VT 状态丢失
（滚动位置、备用屏幕、鼠标模式、Kitty 图形、DEC 2026 同步输出）。

**补充事实**：`desktop_multi_window` 不内置 `window_close` 方法（`FlutterWindow.handleWindowMethod`
只实现 `window_show` / `window_hide`），关闭窗口需自行用 `WindowMethodChannel` + `window_manager`；
且原生侧只监听 `NSWindow.willCloseNotification` 从注册表移除，**不向 Dart 发关闭事件**，
Dart 只能靠 `onWindowsChanged` 事后感知「少了一个 id」——**无法在关闭前判定「是否最后一个窗口」**，
PRD 判定表 #8/#9 无法实现。

---

## 4. `flutter_context_menu` 0.4.2

pub.dev API 实读：

| 项 | 值 |
|---|---|
| 最新版 | 0.4.2 |
| 发布 | 2026-02-26T06:36:32Z |
| 环境 | `sdk ^3.6.0`，`flutter >=3.27.0` |
| 依赖 | 仅 `flutter`（**纯 Dart 包，无 `flutter.plugin` 声明，无原生代码**） |
| 许可 | 需在实现时核对仓库 LICENSE |

与本项目兼容性：`pubspec.yaml` 要求 `sdk ^3.13.5`，满足 `^3.6.0`；Flutter 3.50.0 满足
`>=3.27.0`。**兼容**。

因为无原生代码，右键 / 长按的触发完全由 Dart 侧手势实现，**不依赖平台原生菜单**，
三桌面平台行为一致；这也意味着「macOS 原生右键菜单观感」不会自动获得，是 Flutter 自绘菜单。

**未核实**：`ContextMenuRegion` 对 `onSecondaryTap` / `onLongPress` 的具体支持形态，
以及二级菜单 `MenuItem.submenu` 的动态 item 列表 API 签名。需在开发阶段读包源码确认。

---

## 5. 现有代码的冲突点（本仓库实读）

| 位置 | 现状 | 与需求的冲突 |
|---|---|---|
| `macos/Runner/AppDelegate.swift:95-97` | `applicationShouldTerminateAfterLastWindowClosed` 返回 `true` | 关最后一个窗口即退出；多窗口下会误杀。需改 `false` 并自行判定 |
| `macos/Runner/AppDelegate.swift:39-43` | `flutterViewController` 取 `NSApp.windows` 里**第一个** FlutterViewController | 多窗口后取错窗口，菜单 channel 绑到错误 engine |
| `macos/Runner/MainFlutterWindow.swift:6` | `FlutterViewController()` 无参构造 | 单窗口假设；多 View 需 `initWithEngine:` |
| `windows/runner/main.cpp:33` | `window.SetQuitOnClose(true)` | 关窗即退出，多窗口必须改 `false` |
| `linux/runner/my_application.cc:61` | `fl_view_new(project)` 每次 activate 新建 project | 需改用 `fl_view_new_for_engine` 才能共享引擎 |
| `lib/app.dart:14` | 全局单例 `rootNavigatorKey` | 多窗口下每窗口需独立 navigator key |
| `lib/app.dart:34-40` | 单例 `TerminalTabsProvider` + `onLastTabClosed` 直接 `exit(0)` | 需改为每窗口一个 provider + 全局注册表 |
| `lib/features/terminal/providers/terminal_tabs_provider.dart:90-94` | `_counter` 生成 `terminal-N` 局部 id | 跨窗口会撞号，需全局唯一 id |
| `lib/features/terminal/screens/terminal_screen.dart:67-69` | `initState` post-frame 无条件 `createTab()` | 每个新窗口都会建标签；需改为按注册表分配 |
| `lib/app_menu.dart:11` | 注释称「不创建原生窗口，避免触发 Multiview 断言」 | 见 §6 |

### 5.1 `lib/app_menu.dart:11` 注释的准确含义

注释原文：
> 两者都用 `DialogRoute` 覆盖在当前窗口内，不创建原生窗口，避免触发 Flutter 引擎的 Multiview 断言。

对应的断言是 `FlutterEngine.mm:1089-1090`：
```objc
NSAssert(self.viewController == nil,
         @"Multiview can only be enabled before adding any view controllers.");
```

**准确解读**：该断言只在「**先挂了 view controller，再调 `enableMultiView`**」时触发。
- 走**多引擎**路线（`desktop_multi_window`）：每窗口独立 engine，**根本不调** `enableMultiView`，
  该断言不会触发 —— 但代价是会话无法迁移（§3）。
- 走**单引擎多 View** 路线（官方 windowing）：必须在挂第一个 view controller **之前**
  启用 multiView。框架层 `_window_macos.dart` 已按正确顺序调用，
  所以走 `--enable-windowing` 时不会踩这个断言。
- 该注释描述的坑**真实存在**，但只在「自己手写原生多 View 且顺序错误」时出现。

**结论**：注释不是多窗口的绝对阻碍，而是「必须按正确顺序初始化」的提醒。原注释的
「不创建原生窗口」是**当前单窗口版本的保守选择**，本次需求将推翻该选择，注释需同步更新。

---

## 6. 选型对比

### 6.0 官方参考示例 `examples/multiple_windows`（本机实读）

路径：`<FLUTTER_ROOT>/examples/multiple_windows`，四平台 runner 齐全
（`macos/`、`linux/`、`windows/`、`ohos/`），README 明确：

> A reference application demonstrating multi-window support for Flutter using a
> rich semantics windowing API.
>
> To run the example application, you must:
> 1. Be on Flutter's main release channel
> 2. Provide the `--enable-windowing` flag to flutter

`pubspec.yaml` 关键约束：`environment: sdk: ^3.13.0-0`（与本项目 `^3.13.5` 同档）。

**入口形态**（`lib/main.dart` 实读）：

```dart
// ignore_for_file: invalid_use_of_internal_member
// ignore_for_file: implementation_imports
import 'package:flutter/src/widgets/_window.dart';   // ← 注意：直接 import src

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runWidget(const MultiWindowApp());     // ← 用 runWidget 而非 runApp
}

class _MultiWindowAppState extends State<MultiWindowApp> {
  final WindowController controller = WindowController(
    size: const Size(800, 600),
    title: 'Multi-Window Reference Application',
    delegate: MainControllerWindowDelegate(),
  );

  @override
  Widget build(BuildContext context) {
    return WindowSettingsAccessor(
      windowSettings: settings,
      child: WindowManager(
        initialWindows: [
          WindowEntry(
            controller: controller,
            builder: (context) => MaterialApp(home: MainWindow(controller: controller)),
          ),
        ],
      ),
    );
  }
}
```

**关闭回调形态**（`lib/main.dart:18-28` 实读）：

```dart
class MainControllerWindowDelegate with WindowControllerDelegate {
  @override
  void onWindowDestroyed() {
    super.onWindowDestroyed();
    // OHOS 的主窗关闭由原生 view-0 路径结束 Ability，避免重复退出请求。
    if (defaultTargetPlatform == TargetPlatform.ohos) {
      return;
    }
    ServicesBinding.instance.exitApplication(AppExitType.required);
  }
}
```

**运行时新建窗口**（`lib/app/main_window.dart` 实读）：

```dart
final WindowRegistry windowRegistry = WindowRegistry.of(context);

late final WindowEntry entry;
final WindowController controller;
controller = WindowController(
  delegate: CallbackWindowControllerDelegate(
    onDestroyed: () => windowRegistry.unregister(entry),
  ),
  title: 'Regular',
  size: windowSettings.regularSize,
);
entry = WindowEntry(
  controller: controller,
  builder: (context) => WindowContent(windowController: controller),
);
windowRegistry.register(entry);
```

**关键 API 事实汇总**：

| API | 形态 | 用途 |
|---|---|---|
| `runWidget(Widget)` | 替代 `runApp` | 多窗口必须用 `runWidget` |
| `WindowManager(initialWindows: [WindowEntry...])` | 根 Widget | 承载全部窗口 |
| `WindowEntry(controller:, builder:)` | 注册表条目 | 一个窗口一条 |
| `WindowRegistry.of(context)` + `.register/.unregister` | 运行时注册表 | 动态增删窗口 |
| `WindowController(size:, title:, delegate:)` | 主窗口 | 构造即创建平台窗口 |
| `WindowController.destroy()` | 销毁 | 程序化关窗 |
| `BaseWindowController.rootView.viewId` | 稳定 id | 窗口标识 |
| `WindowScope.of(context)` | 取当前窗口 controller | 窗口内上下文 |
| `WindowControllerDelegate.onWindowCloseRequested` | **关闭前拦截** | 可延迟/阻止关闭 ⇒ 判定表 #8/#9 |
| `WindowControllerDelegate.onWindowDestroyed` | 关闭后回调 | 注册表清理、退出判定 |

**`onWindowCloseRequested` 的精确语义**（`_window.dart:117-135` 实读）：

```dart
/// Invoked when the user attempts to close the window.
///
/// The default implementation destroys the window. Subclasses
/// can override the behavior to delay or prevent the window from closing.
@internal
void onWindowCloseRequested(WindowController controller) {
  if (!isWindowingEnabled) {
    throw UnsupportedError(_kWindowingDisabledErrorMessage);
  }
  controller.destroy();
}
```

**这是判定表 #8/#9 的实现依据**：覆写此方法即可在「用户点关闭」到「窗口真正销毁」之间插入
「是否最后一个窗口」的判定，从而决定 `destroy()` 还是 `exitApplication()`。
上一轮认为「多引擎方案无法关闭前拦截」的结论，在官方 windowing 路线下**不成立**。

**注意 `@internal` 的代价**：`_window.dart` 里所有公开类型都带 `@internal`，
示例文件顶部必须写 `// ignore_for_file: invalid_use_of_internal_member` 与
`// ignore_for_file: implementation_imports`，且 import 路径是
`package:flutter/src/widgets/_window.dart`（`src` 私有路径）。
`analysis_options.yaml` 需要为本项目的 windowing 适配层配置同样的 ignore。

### 6.1 三方案对比

| 维度 | A. 官方 windowing（单引擎多 View） | B. `desktop_multi_window`（多引擎） | C. `multi_window_manager` |
|---|---|---|---|
| 会话跨窗口迁移（AC-F-003-7） | **可满足**（同一 isolate，会话对象直接换宿主 Widget） | **不可满足**（跨 isolate 无法迁移） | 同 B（也是多引擎，未核实） |
| 关闭前拦截（判定表 #8/#9） | **可满足**（`onWindowCloseRequested` 明确支持延迟/阻止关闭，已实读） | **不可满足**（只有事后 `onWindowsChanged`） | 未核实 |
| 上游稳定性 | **差**：`@internal` + 「Do not use this API」，上游承诺 patch 版本可 breaking | 中：0.3.1，社区包，2026-08 发布 | 未核实 |
| 需要构建参数 | **是**：`--enable-windowing`（本机已开启；新机/CI 需显式开启） | 否 | 否 |
| 需改原生 runner | macOS 改 `AppDelegate` / `MainFlutterWindow`；Windows / Linux 参考官方示例 | 三平台都需改（注册窗口创建回调，否则子窗口插件不可用） | 未核实 |
| 与 `app_menu.dart` 断言的关系 | 框架层保证顺序，不触发断言 | 不涉及 | 不涉及 |
| 平台范围匹配 Q-001（macOS/Win/Linux） | **完全匹配** | 完全匹配 | 未核实 |
| 官方参考实现 | **有**：`examples/multiple_windows`（四平台 runner 齐全） | 无 | 无 |

### 选型建议（供架构阶段决策）

**选定 A（官方 windowing）**，理由：
1. 它是唯一能同时满足 AC-F-003-7（会话不重建）与判定表 #8/#9（关闭前拦截）的路线；
2. 本机已开启 windowing，且有官方四平台参考示例 `examples/multiple_windows` 可直接对标；
3. 平台范围（macOS / Windows / Linux）与 Q-001 结论完全匹配。

**必须写进架构的风险与缓解**：API 标注 `@internal`、上游承诺 patch 版本可 breaking、
新机与 CI 默认未开启。缓解措施：
1. 把 windowing API 收敛到**单一适配层**（`lib/features/windowing/`），业务代码只依赖自定义接口，
   上游 API 变化时只改适配层；`@internal` / `implementation_imports` 的 ignore 只允许出现在适配层。
2. 在 `pubspec.yaml` / README / CI / AGENTS.md 固定 Flutter 版本与 `flutter config --enable-windowing`，
   禁止随意升级 SDK。
3. 适配层做**能力探测**：`isWindowingEnabled` 为 `false` 时降级为单窗口（复用 Q-001 的降级路径）。

**已否决 B（`desktop_multi_window`）**：多引擎 ⇒ 会话无法跨 isolate 迁移，AC-F-003-7 不可满足；
且只有事后 `onWindowsChanged`，判定表 #8/#9 不可满足。两条都是 PRD 的 P0 硬约束。

**已否决 C（`multi_window_manager`）**：同为多引擎方案，继承 B 的全部缺陷。

**因此本次不需要向用户提出「放宽 AC-F-003-7」的范围变更请求**——A 路线已能满足全部 P0 AC。

---

## 7. 待开发阶段实测的验证项
| 编号 | 验证内容 | 方法 |
|---|---|---|
| V-1 | `flutter run -d macos --enable-windowing` 下 `WindowManager` / `Window` 是否可用 | 建最小 demo，`WindowController.create` 开第二个窗口 |
| V-2 | 第二个窗口是否**共享同一 isolate** | 在两个窗口读写同一全局计数器，观察是否同步 |
| V-3 | `WindowControllerDelegate` 是否有关闭前回调 | 读 `_window.dart:117-196` 全部方法签名 |
| V-4 | `TerminalPanel`（含 `VtTerminalView`）能否在窗口间换宿主 Widget 而不重建会话 | 移动标签后检查 `session` 引用不变、缓冲保留 |
| V-5 | Windows `FlutterDesktopViewControllerCreate` 能否对同一 engine 调用两次 | 改 `windows/runner/` 实测 |
| V-6 | Linux `fl_view_new_for_engine` 同上 | 改 `linux/runner/` 实测 |
| V-7 | `flutter_context_menu` 的 `ContextMenuRegion` 右键/长按触发与 `submenu` 动态 item | 读包源码 + 最小 demo |
| V-8 | macOS 12.0 部署目标下 windowing API 是否可用 | 在 12.0 最低版本配置下构建运行 |

**注意**：V-1 到 V-6 全部属于「不改 `third/ghostty_dart` 子模块」的前提。若某平台实测失败，
按 Q-001 的平台表该平台降级为单窗口，不影响其余平台交付。

---

## 8. 架构取证补充（2026-11-30 第二次取证）

本节记录 ARCH 阶段取证发现的、预研前文未覆盖的事实。全部来自源码实读。

### 8.1 macOS runner 改造量比预想更大（MEDIUM，已实证）

| 项 | t 当前 | 官方 `examples/multiple_windows` |
|---|---|---|
| `MainMenu.xib` 中 `<window` 数量 | **2** | **0** |
| 初始窗口创建方式 | XIB 里 `customClass="MainFlutterWindow"` 的 window + `MainFlutterWindow.awakeFromNib()` 里 `FlutterViewController()` | `AppDelegate` 里 `FlutterEngine(name:"project", project:nil)` + `engine?.run(withEntrypoint:nil)` |
| `MainFlutterWindow.swift` | 存在，负责建 `FlutterViewController` 与注册插件 | **不存在** |
| 插件注册 | `RegisterGeneratedPlugins(registry: flutterViewController)` | 由引擎自动完成 |

**结论**：macOS runner 不能只改 `AppDelegate.swift` 的两行（`applicationShouldTerminateAfterLastWindowClosed` 与 `flutterViewController` 取值），还必须：
1. 从 `MainMenu.xib` 移除初始 `<window>`（2 处）；
2. 删除或改造 `MainFlutterWindow.swift`；
3. 在 `AppDelegate` 改为手动创建 `FlutterEngine` 并 `run`；
4. 重新确认插件注册路径（`RegisterGeneratedPlugins` 的注册时机）。

这是**本次改造中风险最高的单点**：改错会导致应用启动即白屏或插件全失效。

### 8.2 Linux 官方示例不可照抄（MEDIUM，已实证）

官方示例 `linux/runner/my_application.cc` 仍用 `fl_view_new(project)`，**未**改成
`fl_view_new_for_engine`。真正可用的引擎共享实现要看框架层
`_window_linux.dart`（`_FlEngine.current()` 取 `platformDispatcher.engineId`，
再 `fl_view_new_for_engine`）。Linux runner 需自行实现，不能照搬示例。

### 8.3 第 6 个 `TerminalTabsProvider` 调用点（HIGH，已实证）

全仓 grep 结果：

```
lib/app.dart:28,34,72                                    ← 定义与注入
lib/features/terminal/screens/terminal_screen.dart:37,51,168,200
lib/features/terminal/widgets/terminal_sidebar.dart:22
lib/features/settings/widgets/settings_dialog.dart:215   ← 任务卡遗漏
```

`settings_dialog.dart:215` 的 `_runImageRenderTest` 里 `context.read<TerminalTabsProvider>()`。
多窗口改造若只覆盖前 5 处，设置对话框的「图片渲染测试」会在多窗口下取到错误窗口的
provider，或直接抛 `ProviderNotFoundException`。

### 8.4 `isWindowingEnabled` 可避开 src 导入（LOW，已实证）

`foundation/_features.dart` **不在** `foundation.dart` 的 export 列表里，
直接读 `isWindowingEnabled` 必须 `implementation_imports`。

但其定义是：
```dart
bool isWindowingEnabled = debugEnabledFeatureFlags.contains('windowing');
final Set<String> debugEnabledFeatureFlags = <String>{
  ...const String.fromEnvironment('FLUTTER_ENABLED_FEATURE_FLAGS').split(','),
};
```

`String.fromEnvironment` 是**公开 API**，且 `flutter_command.dart:1197-1220` 会把已启用特性的
`runtimeId` 拼进 `FLUTTER_ENABLED_FEATURE_FLAGS` 注入 dart-defines（并禁止用户覆盖该键）。

**结论**：能力判定点可写成
```dart
const _flags = String.fromEnvironment('FLUTTER_ENABLED_FEATURE_FLAGS');
bool get _windowingEnabled => _flags.split(',').contains('windowing');
```
完全不依赖 `package:flutter/src/...`，把 `@internal` 暴露面收敛到只剩 `_window.dart` 本身。

### 8.5 `onWindowCloseRequested` 的原生链路已确证（支撑判定表 #8/#9）

引擎侧 `FlutterWindowController.mm`：

```objc
- (BOOL)windowShouldClose:(NSWindow*)window {
  if (on_should_close) { return on_should_close(); }   // ← Dart 侧返回值决定
  return YES;
}
```

Dart 侧 `_window_macos.dart` 构造时传入 `onShouldClose: _onShouldClose.nativeFunction`，
回调到 `_handleOnShouldClose()` → `_delegate.onWindowCloseRequested(this)`。

**即**：用户点关闭 → 原生 `windowShouldClose` → Dart `onWindowCloseRequested` →
此时窗口**尚未销毁**，可以判定「是否最后一个窗口」→ 决定 `controller.destroy()`
还是 `exitApplication()`。判定表 #8/#9 的「关闭前判定」在原生链路层成立。

### 8.6 `ServicesBinding.exitApplication` 优于 `exit(0)`（MEDIUM）

`services/binding.dart:530` 的 `exitApplication` 走平台退出语义；
现有 `app.dart:38` 的 `exit(0)` 直接杀进程，**不执行 `dispose()`**，
因此 `TerminalTabsProvider.dispose()` 里逐个 `session.dispose()` 的逻辑不会运行，
多窗口下会留下孤儿 Shell 进程。这正是 PRD 判定表 #10「不留下孤儿进程」的隐患。
