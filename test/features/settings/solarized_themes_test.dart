import 'dart:ui' show Brightness;

import 'package:flutter_test/flutter_test.dart';
import 'package:t/features/settings/models/solarized_themes.dart';

void main() {
  group('SolarizedThemes.veltrixTheme', () {
    test('界面主题的底色、文字与语义色取自对应终端色板', () {
      for (final brightness in Brightness.values) {
        final palette = SolarizedThemes.of(brightness);
        final theme = SolarizedThemes.veltrixTheme(brightness);

        expect(theme.brightness, brightness);
        expect(theme.background, palette.background);
        expect(theme.foreground, palette.foreground);
        expect(theme.primary.fill, palette.blue);
        expect(theme.info.fill, palette.blue);
        expect(theme.success.fill, palette.green);
        expect(theme.warning.fill, palette.yellow);
        expect(theme.destructive.fill, palette.red);
      }
    });
  });
}
