import { FlutterAbility, FlutterEngine, FlutterShellArgs } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
  }

  // 部分 PC 镜像把平台线程栈限制在 128 KB，且默认把 UI 线程合并到平台线程，
  // 首帧 Dart 建树时容易栈溢出（表现为红屏 FormatException: Stack overflow）。
  // 关闭合并后 UI 线程使用独立栈，避免一启动就崩溃。
  getFlutterShellArgs(): FlutterShellArgs {
    const args: FlutterShellArgs = super.getFlutterShellArgs();
    args.add('--no-enable-merged-platform-ui-thread');
    return args;
  }
}
