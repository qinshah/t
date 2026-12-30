// ignore: deprecated_member_use
import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:veltrix_ui/veltrix_ui.dart';

/// 打开与应用菜单“关于”完全一致的对话框。
///
/// macOS 原生侧从 Info.plist 组装名称、版本与版权；其他平台没有该通道时
/// 退回应用内对话框。
Future<void> openAppAbout(BuildContext context) async {
  try {
    await _appMenuChannel.invokeMethod<void>('showAppAbout');
  } on MissingPluginException {
    if (!context.mounted) return;
    await showAppAboutDialog(context, name: 't', version: '');
  }
}

const MethodChannel _appMenuChannel = MethodChannel('com.ivi.t/app_menu');

/// 打开“关于”对话框。
///
/// macOS 系统自带的 About 面板会新建原生窗口，触发 Flutter 引擎
/// `enableMultiView` 的断言崩溃（与 `showDialog` 同源）。这里和设置对话框
/// 一样用 [DialogRoute] 覆盖在当前窗口内，不创建新的原生窗口。
Future<void> showAppAboutDialog(
  BuildContext context, {
  required String name,
  required String version,
  String? copyright,
}) {
  return showAppAboutDialogOn(
    Navigator.of(context, rootNavigator: true),
    name: name,
    version: version,
    copyright: copyright,
  );
}

/// 通过根 [NavigatorState] 打开“关于”对话框。
///
/// 供没有 [BuildContext] 的入口（如 macOS 应用菜单）使用。
Future<void> showAppAboutDialogOn(
  NavigatorState navigator, {
  required String name,
  required String version,
  String? copyright,
}) {
  final theme = VeltrixTheme.of(navigator.overlay!.context);
  return navigator.push<void>(
    DialogRoute<void>(
      builder: (context) =>
          _AboutDialog(name: name, version: version, copyright: copyright),
      barrierColor: theme.barrierColor,
      barrierBlur: theme.barrierBlur,
      barrierDismissible: true,
    ),
  );
}

class _AboutDialog extends StatelessWidget {
  const _AboutDialog({
    required this.name,
    required this.version,
    required this.copyright,
  });

  /// 应用名，来自 `CFBundleName`。
  final String name;

  /// 版本号，来自 `CFBundleShortVersionString`。
  final String version;

  /// 版权信息，来自 `NSHumanReadableCopyright`。
  final String? copyright;

  @override
  Widget build(BuildContext context) {
    final theme = VeltrixTheme.of(context);
    final infoStyle = theme.typography.small.copyWith(
      color: theme.mutedForeground,
    );

    return Dialog(
      maxWidth: 340,
      showCloseButton: false,
      actions: [
        DialogClose(variant: ButtonVariant.ghost, child: const Text('关闭')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: VeltrixSurface(
              color: theme.secondary,
              borderRadius: 16,
              padding: const EdgeInsets.all(16),
              child: VeltrixIcon(
                VeltrixIcons.terminal,
                size: 40,
                color: theme.secondary.on,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(name, textAlign: TextAlign.center, style: theme.typography.h3),
          if (version.isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(
              '版本 $version',
              textAlign: TextAlign.center,
              style: infoStyle,
            ),
          ],
          const SizedBox(height: 12),
          SelectableText(
            '基于 ghostty 的多标签终端',
            textAlign: TextAlign.center,
            style: infoStyle,
          ),
          if (copyright != null && copyright!.isNotEmpty) ...[
            const SizedBox(height: 20),
            SelectableText(
              copyright!,
              textAlign: TextAlign.center,
              style: theme.typography.small,
            ),
          ],
        ],
      ),
    );
  }
}
