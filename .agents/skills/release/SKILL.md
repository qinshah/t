---
name: release
description: t 项目（Flutter 多标签终端）的发版流程：修改 pubspec 版本号、打 tag、推送触发 GitHub Actions 构建 Android/Windows/macOS 产物并生成 Release。当用户要求"发版/发布新版本/打 tag/跑 release workflow"时使用。
---

# t 发版流程

发布由 [.github/workflows/release.yml](../../../.github/workflows/release.yml) 驱动：
推送 `v*` tag 即触发构建，产物汇总后创建 **draft** GitHub Release。
工作流不含 Rust 构建步骤（本项目没有 Rust 依赖）。

## 关键约定：版本号必须与 tag 一致

应用内「检查更新」用 `package_info_plus` 读到的版本（来自 `pubspec.yaml`）
与 Release tag 比较。所以：

- `pubspec.yaml` 的 `version: 0.1.0+1` → tag 必须是 `v0.1.0`（`+1` 为构建号，不参与比较）。
- workflow 的 `prepare` job 会校验两者，不一致直接失败。

## 关键约定：action 的 Flutter 版本取本地同 minor 的最新 patch

先读本地版本，再查同一 `major.minor` 下的最新 patch 填进 action：

```bash
mise current                              # 例如 flutter oh-3.47.7
flutter --version                         # 确认 Flutter / Dart 版本
sed -n '/^environment:/,/^[^ ]/p' pubspec.yaml   # sdk 约束，当前 ^3.13.5

# 查 3.47.x 的最新官方 stable
curl -s https://storage.googleapis.com/flutter_infra_release/releases/releases_macos.json \
  | python3 -c 'import json,sys; v={r["version"] for r in json.load(sys.stdin)["releases"]}; print(max((x for x in v if x.startswith("3.47.")), key=lambda x: tuple(map(int, x.split(".")))))'
```

- 本地 `oh-3.47.7` → 取 `3.47.x` 最新版（当前 **3.47.9**），而不是固定在
  3.47.7。本地 `oh-3.47.1` 同理取 `3.47.x` 最新。
- 不要主动跳到 3.50 等新大版本，除非本地已经升级并验证过。
- 确认该版本自带 Dart 满足 `environment.sdk` 与 `ghostty_dart_flutter` 的
  `flutter >= 3.47.0`，取较高者：
  - 3.47.3 / 3.47.4 → Dart 3.13.3（**不满足** `^3.13.5`）
  - 3.47.6 / 3.47.7 → Dart 3.13.5；3.47.9 → Dart 3.13.7（满足，当前固定
    **3.47.9**）
- 只升 Flutter、不要为了过 CI 调低 pubspec 的 SDK 约束。
- Android 的 AGP 跟随本地已验证配置（当前 `9.1.0`）；只有 CI 明确报最低版本
  不足时才升级，并在本地重新验证。
- 升级 Flutter 版本后先本地 `flutter pub get`、`flutter analyze`、
  `flutter test`，再发版。
- Android 只打 64 位包：构建命令必须是
  `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64`。
  **不要在 Gradle 里配 `ndk.abiFilters`**：它与 `--split-per-abi` 的 ABI
  splits 互斥，会报 `Conflicting configuration ... cannot be present when
  splits abi filters are set`。

## 发版步骤

### 1. 确定新版本号

```bash
git tag -l | tail -5          # 上一个版本
git log v上一个tag..HEAD --oneline   # 区间内提交
```

按变更规模决定 patch / minor / major，更新 `pubspec.yaml`：

```yaml
version: 0.2.0+2   # 版本号 + 递增的构建号
```

Flutter 会据此自动生成 Android `versionName`/`versionCode` 与 macOS
`CFBundleShortVersionString`，不需要改原生工程文件。

### 2. 提交版本变更

```bash
git add pubspec.yaml
git commit -m "chore(release): 发布 v0.2.0"
git push origin main
```

### 3. 生成 tag 信息

从上一个 tag 到 HEAD 的提交按模块归类，写成用户视角的更新日志
（bug 修复写"修复了 XX"，不要照抄 commit）：

```bash
git log v0.1.0..HEAD --oneline
git tag -a v0.2.0 -m "v0.2.0 更新内容

终端
- ...
设置
- ..."
```

### 4. 推送 tag 触发 CI

```bash
git push origin v0.2.0
```

也可在 GitHub Actions 页面手动 `workflow_dispatch`，tag 留空则取仓库最新 tag。
手动填写不存在的 tag 时，CI 会在当前提交上创建它。

### 5. 验证 CI

```bash
gh run list --repo qinshah/t --limit 3
gh run watch <id> --repo qinshah/t --exit-status
gh run view <id> --repo qinshah/t --log-failed   # 失败时
```

构建 job：`android`（按 ABI 拆分的 APK）、`windows`（安装包 exe + 便携
zip）、`macos`（dmg），三者都成功后 `release` job 创建草稿。产物命名（应用内
按此匹配平台与 ABI，不要随意改名）：

```
t-v0.2.0-android-arm64-v8a.apk
t-v0.2.0-android-x86_64.apk
t-v0.2.0-windows.exe
t-v0.2.0-windows.zip
t-v0.2.0-macos.dmg
```

- Windows 安装包由 `windows/packaging/inno/t.iss` 通过 Inno Setup 生成
  （未签名），同时保留 `build/windows/x64/runner/Release/` 的便携 zip。
  `windows` job 需要 runner 上有 `ISCC.exe`，没有则 `choco install innosetup`。
- macOS dmg 用 `ditto` 拷贝 `t.app`（保留 ad-hoc 签名）并附
  `/Applications` 软链接，再用 `hdiutil` 生成压缩 dmg，未签名未公证。
- 应用内检查更新优先匹配 `.exe` / `.dmg`，旧 Release 只有 `.zip` 时回退。

Android 构建命令固定为：

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64
```

只产出 `arm64-v8a` 与 `x86_64`，不要改回单 APK；应用检查更新时会按设备
ABI 选择对应安装包。

### 6. 发布 Release（草稿 → 正式）

`/releases/latest` 不返回草稿，未发布的版本应用检查不到。确认产物后：

```bash
gh release edit v0.2.0 --repo qinshah/t --draft=false --latest
gh release list --repo qinshah/t --limit 3
```

## 版本不匹配排查

- **`Because t requires SDK version ^X, version solving failed`**：CI 的
  Flutter 自带 Dart 低于 pubspec 要求。CI 固定克隆 `FLUTTER_REF`
  （`oh-3.50.0-preview`），改 ref 时用与本地一致的 SDK
  （`flutter --version` 带 `+ohos`），不要换回官方 stable —— stable 没有
  `_window.dart`，多窗口代码直接编译失败。
- **`Android Gradle Plugin version X is lower than Flutter's minimum supported
  version Y`**：按错误提示升级 `android/settings.gradle.kts` 的
  `com.android.application`，并在本地重新构建验证；Flutter 版本回退到本地
  已验证版本时，AGP 也一并回退。
- **`Conflicting configuration : '...' in ndk abiFilters cannot be present
  when splits abi filters are set`**：Gradle 的 `ndk.abiFilters` 与
  `--split-per-abi` 互斥。删掉 `ndk.abiFilters`，只用
  `--target-platform android-arm64,android-x64` 限制 ABI。
- 改完重新提交、重新打 tag 触发构建；本地可先跑
  `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64`
  验证。

## 注意事项

- 发版前 `git status` 确认工作区干净；`third/ghostty_dart` 子模块不要有未提交改动。
- CI 用 `submodules: recursive` 拉取 `third/ghostty_dart`，子模块改动需先推到
  `qinshah/ghostty_dart`。
- `PUB_HOSTED_URL` 固定为 `https://pub.flutter-io.cn`，与 `pubspec.lock` 生成环境一致。
- Flutter 由 workflow 直接从 `FLUTTER_REPO` 克隆 `FLUTTER_REF`
  （当前 `oh-3.50.0-preview`），构建前执行 `flutter config --enable-windowing`；
  该 fork 同时满足 `pubspec.yaml` 的 `sdk ^3.13.5` 与
  `ghostty_dart_flutter` 的 `flutter >= 3.47.0`。换 ref 前先本地
  `flutter build macos --release` 验证。
- 只有正式（非 draft、非 prerelease）Release 会被应用内检查更新看到。
