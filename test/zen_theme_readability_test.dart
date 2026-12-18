import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';

void main() {
  test(
    'body and supporting text retain readable contrast on quiet surfaces',
    () {
      for (final foreground in [
        ZenTheme.textBody,
        ZenTheme.textHeading,
        ZenTheme.textMuted,
        ZenTheme.textSecondary,
        ZenTheme.textCompleted,
      ]) {
        for (final background in [
          ZenTheme.backgroundCanvas,
          ZenTheme.backgroundCard,
          ZenTheme.backgroundMuted,
          ZenTheme.backgroundWarm,
        ]) {
          expect(
            (background.computeLuminance() + 0.05) /
                (foreground.computeLuminance() + 0.05),
            greaterThanOrEqualTo(4.5),
            reason: '$foreground on $background',
          );
        }
      }
    },
  );
  test('primary action text remains legible on the selected color', () {
    expect(
      (Colors.white.computeLuminance() + 0.05) /
          (ZenTheme.accentGreen.computeLuminance() + 0.05),
      greaterThanOrEqualTo(4.5),
    );
  });
}
