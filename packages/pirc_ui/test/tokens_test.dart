import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../tool/generate_tokens.dart';

Map<String, dynamic> _tokens() =>
    jsonDecode(File(tokensPath).readAsStringSync()) as Map<String, dynamic>;

List<double> _points(Cubic curve) => [curve.a, curve.b, curve.c, curve.d];

void main() {
  test('tokens.g.dart is generated from the current tokens.json', () {
    // Whitespace and the formatter's trailing commas do not count.
    String compact(String source) => source
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAllMapped(RegExp(r',([)\]}])'), (m) => m[1]!);
    expect(
      compact(File('lib/src/tokens.g.dart').readAsStringSync()),
      compact(generateTokens(File(tokensPath).readAsStringSync())),
      reason: 'Run `dart run tool/generate_tokens.dart` in packages/pirc_ui.',
    );
    expect(
      generateTokens(File(tokensPath).readAsStringSync()),
      generateTokens(File(tokensPath).readAsStringSync()),
    );
  });

  test('light and dark define the same color names', () {
    expect(pircDarkColors.keys.toSet(), pircLightColors.keys.toSet());
    expect(pircLightColors['accent.default'], const Color(0xFF4B6BA6));
  });

  test('F pot and page-push colors are merged into both themes', () {
    expect(pircLightColors['pot.badgeLead'], const Color(0xFFE0A526));
    expect(pircDarkColors['pot.badgeLead'], const Color(0xFFE0A526));
    expect(pircLightColors['pot.badgeOnColor'], const Color(0xFFFFFFFF));
    expect(pircDarkColors['pot.badgeOnColor'], const Color(0xFFFFFFFF));
    expect(pircLightColors['pot.badgeWorkingIcon'], const Color(0xFFFFFFFF));
    expect(pircDarkColors['pot.badgeWorkingIcon'], const Color(0xFF0F2A1C));
    expect(pircLightColors['scrim.push'], const Color(0x0F000000));
    expect(pircDarkColors['scrim.push'], const Color(0x4D000000));
    expect(pircLightColors['scrim'], const Color(0x520F1115));
    expect(pircDarkColors['scrim'], const Color(0x80000000));
  });

  test('breakpoints are ordered', () {
    expect(PircBreakpoints.portrait, lessThan(PircBreakpoints.landscape));
    expect(PircBreakpoints.landscape, lessThan(PircBreakpoints.desktop));
  });

  test('motion durations, curves, loops and press match F and plans', () {
    expect(PircMotion.fast, const Duration(milliseconds: 150));
    expect(PircMotion.standard, const Duration(milliseconds: 250));
    expect(PircMotion.enter, const Duration(milliseconds: 300));
    expect(PircMotion.exit, const Duration(milliseconds: 200));
    expect(PircMotion.react, const Duration(milliseconds: 450));
    expect(PircMotion.eyeMorph, const Duration(milliseconds: 320));
    expect(PircMotion.bubbleIn, const Duration(milliseconds: 250));
    expect(PircMotion.flight, const Duration(milliseconds: 340));
    expect(PircMotion.flightBack, const Duration(milliseconds: 260));
    expect(PircMotion.ringDone, const Duration(milliseconds: 650));
    expect(PircMotion.reducedFade, const Duration(milliseconds: 150));
    expect(PircMotion.tabIcon, const Duration(milliseconds: 420));
    expect(PircMotion.badgePop, const Duration(milliseconds: 400));
    expect(PircMotion.badgeRoll, const Duration(milliseconds: 320));
    expect(PircMotion.invalidShake, const Duration(milliseconds: 300));
    expect(PircMotion.attentionFlash, const Duration(milliseconds: 250));
    expect(PircMotion.attentionFade, const Duration(milliseconds: 600));
    expect(PircMotion.streamTail, const Duration(milliseconds: 150));
    expect(PircMotion.cropGuides, const Duration(milliseconds: 250));
    // E compatibility aliases stay usable.
    expect(PircMotion.sheet, const Duration(milliseconds: 250));
    expect(PircMotion.sheet, PircMotion.standard);

    expect(_points(PircMotion.ease), [0.4, 0, 0.2, 1]);
    expect(_points(PircMotion.standardCurve), [0.4, 0, 0.2, 1]);
    expect(_points(PircMotion.enterCurve), [0.05, 0.7, 0.1, 1]);
    expect(_points(PircMotion.exitCurve), [0.3, 0, 0.8, 0.15]);
    expect(_points(PircMotion.springCurve), [0.2, 0.9, 0.3, 1.25]);
    expect(_points(PircMotion.eyeMorphCurve), [0.3, 0.8, 0.25, 1]);
    expect(_points(PircMotion.linearCurve), [0, 0, 1, 1]);

    expect(PircMotion.blink, const Duration(milliseconds: 5600));
    expect(PircMotion.blinkWorking, const Duration(milliseconds: 6400));
    expect(PircMotion.breathe, const Duration(milliseconds: 2400));
    expect(PircMotion.think, const Duration(milliseconds: 4000));
    expect(PircMotion.talk, const Duration(milliseconds: 900));
    expect(PircMotion.nudge, const Duration(milliseconds: 3200));
    expect(PircMotion.typingDots, const Duration(milliseconds: 1200));
    expect(PircMotion.typingDotStagger, const Duration(milliseconds: 150));
    expect(PircMotion.ringLap, const Duration(milliseconds: 1000));
    expect(PircMotion.avatarPulse, const Duration(milliseconds: 1200));

    expect(PircMotion.idleBlinkMin, const Duration(milliseconds: 4000));
    expect(PircMotion.idleBlinkMax, const Duration(milliseconds: 9000));
    expect(PircMotion.doubleBlinkChance, 0.05);
    expect(PircMotion.breatheVariation, 0.05);
    expect(PircMotion.gazeVariation, 0.08);
    expect(PircMotion.specialVariation, 0.1);
    expect(PircMotion.pressScale, 0.94);
    expect(PircMotion.pressDuration, const Duration(milliseconds: 150));
  });

  test('E sizes stay usable and F sizes are generated', () {
    expect(PircSize.touchTargetMin, 44);
    expect(PircSize.topBar, 56);
    expect(PircSize.avatarSm, 28);
    expect(PircSize.avatarMd, 36);
    expect(PircSize.avatarDefault, 48);
    expect(PircSize.avatarLg, 88);
    expect(PircSize.avatarXs, 20);
    expect(PircSize.avatarStack, 32);
    expect(PircSize.avatarCrop, 280);
    expect(PircSize.tabIndicatorWidth, 60);
    expect(PircSize.tabIndicatorHeight, 32);
    expect(PircSize.typingBubbleHeight, 40);
    expect(PircSize.typingBubbleMinWidth, 62);
    expect(PircSize.typingDotDiameter, 6);
    expect(PircSize.typingDotGap, 4);
    expect(PircSize.typingDotRise, 4);
    expect(PircSize.messageRise, 18);
    expect(PircSize.messageRiseSmall, 8);
    expect(PircSize.tabContentShift, 16);
    expect(PircSize.streamCursorWidth, 2);
    expect(PircSize.streamCursorHeight, 15);
    expect(PircSize.progressCompact, 12);
    expect(PircSize.progressInline, 16);
    expect(PircSize.progressBlock, 20);
    expect(PircSize.progressStrokeWidth, 2);
    expect(PircSize.progressLinearMinHeight, 4);
    expect(PircSize.listTileMinHeight, 56);
    expect(PircSize.sheetHandleWidth, 36);
    expect(PircSize.sheetHandleHeight, 5);
    expect(PircSize.snackbarWidth, 420);
    expect(PircSize.segmentHeight, 36);
    expect(PircSize.badgeHeight, 16);
    expect(PircSize.strokeFocus, 1.5);
    expect(PircSize.strokeControl, 1.5);
    expect(PircSize.strokeBorder, 1);
    expect(PircSize.sliderTrackHeight, 4);
    expect(PircSize.sliderThumbRadius, 12);
    expect(PircSize.sliderOverlayRadius, 22);
    expect(PircSize.sliderTickRadius, 2);
    expect(PircSize.scrollbarThickness, 6);
    expect(PircSize.scrollbarThicknessHover, 8);
    expect(PircSize.scrollbarMargin, 4);
    expect(PircSize.scrollbarMinThumbLength, 32);
    expect(PircRadius.sm, 8);
    expect(PircRadius.bubble, 18);
    expect(PircRadius.bubbleTail, 6);
    expect(PircRadius.tabIndicator, 16);
  });

  test('push drawer widths are tokens and the legacy width stays usable', () {
    expect(PircSize.drawerWidthPhone, 310);
    expect(PircSize.drawerWidthTablet, 396);
    expect(PircSize.drawerWidthDesktop, 412);
    expect(PircSize.drawerMinPageVisible, 56);
    expect(PircSize.drawerWidth, 318);
  });

  test('shared control typography, spacing and depth tokens exist', () {
    expect(PircType.tabLabel.size, 14);
    expect(PircType.tabLabel.lineHeight, 20);
    expect(PircType.tabLabel.weight, 500);
    expect(PircType.tabUnselected.size, 14);
    expect(PircType.tabUnselected.lineHeight, 20);
    expect(PircType.tabUnselected.weight, 400);
    expect(PircType.segment.size, 13.5);
    expect(PircType.segment.lineHeight, 18);
    expect(PircType.segment.weight, 500);
    expect(PircType.navigationLabel.size, 11.5);
    expect(PircType.navigationLabel.lineHeight, 14);
    expect(PircType.navigationLabel.weight, 500);
    expect(PircType.snackbar.size, 14);
    expect(PircType.snackbar.lineHeight, 20);
    expect(PircType.snackbar.weight, 400);
    expect(PircType.badge.size, 10);
    expect(PircType.badge.lineHeight, 10);
    expect(PircType.badge.weight, 700);
    expect(PircType.badge.letterSpacing, 0);
    expect(PircType.button.letterSpacing, 0);
    expect(PircSpacing.buttonPaddingInline, 18);
    expect(PircSpacing.fieldPaddingInline, 14);
    expect(PircSpacing.fieldPaddingBlock, 15);
    expect(PircSpacing.tooltipPaddingInline, 10);
    expect(PircSpacing.tooltipPaddingBlock, 6);
    expect(PircElevation.overlayLight, 6);
    expect(PircElevation.overlayDark, 0);
  });

  test('migrated typography roles keep exact sizes without rounding', () {
    expect(PircType.meta.size, 13.5);
    expect(PircType.meta.lineHeight, 20);
    expect(PircType.meta.weight, 400);
    expect(PircType.bodySmall.size, 14);
    expect(PircType.bodySmall.lineHeight, 20);
    expect(PircType.bodySmall.weight, 400);
    expect(PircType.captionSmall.size, 12);
    expect(PircType.captionSmall.lineHeight, 16);
    expect(PircType.captionSmall.weight, 400);
    expect(PircType.titleList.size, 16);
    expect(PircType.titleList.lineHeight, 22);
    expect(PircType.titleList.weight, 500);
    expect(PircType.titleTile.size, 14.5);
    expect(PircType.titleTile.lineHeight, 20);
    expect(PircType.titleTile.weight, 600);
    expect(PircType.titleHero.size, 22);
    expect(PircType.titleHero.lineHeight, 30);
    expect(PircType.titleHero.weight, 600);
    expect(PircType.statValue.size, 20);
    expect(PircType.statValue.lineHeight, 26);
    expect(PircType.statValue.weight, 600);
    expect(PircType.input.size, 15.5);
    expect(PircType.input.lineHeight, 22);
    expect(PircType.input.weight, 400);
    expect(PircType.composer.size, 16);
    expect(PircType.composer.lineHeight, 24);
    expect(PircType.composer.weight, 400);
    expect(PircType.buttonSmall.size, 14);
    expect(PircType.buttonSmall.lineHeight, 20);
    expect(PircType.buttonSmall.weight, 500);
    expect(PircType.buttonSmall.letterSpacing, 0);
    expect(PircType.buttonCompact.size, 13.5);
    expect(PircType.buttonCompact.lineHeight, 18);
    expect(PircType.buttonCompact.weight, 500);
    expect(PircType.buttonCompact.letterSpacing, 0);
    expect(PircType.labelSmall.size, 11.5);
    expect(PircType.labelSmall.lineHeight, 16);
    expect(PircType.labelSmall.weight, 400);
    expect(PircType.labelTag.size, 11.5);
    expect(PircType.labelTag.lineHeight, 14);
    expect(PircType.labelTag.weight, 500);
    expect(PircType.labelMicro.size, 11);
    expect(PircType.labelMicro.lineHeight, 16);
    expect(PircType.labelMicro.weight, 600);
    expect(PircType.labelHost.size, 10.5);
    expect(PircType.labelHost.lineHeight, 10.5);
    expect(PircType.labelHost.weight, 600);
    expect(PircType.badgeUnread.size, 11.5);
    expect(PircType.badgeUnread.lineHeight, 11.5);
    expect(PircType.badgeUnread.weight, 700);
    expect(PircType.badgeUnread.letterSpacing, 0);

    final meta = PircType.meta.style(color: const Color(0xFF0F1115));
    expect(meta.fontSize, 13.5);
    expect(meta.height, closeTo(20 / 13.5, 1e-9));
    expect(meta.fontWeight, FontWeight.w400);
    final host = PircType.labelHost.style();
    expect(host.fontSize, 10.5);
    expect(host.height, 1);
    expect(host.fontWeight, FontWeight.w600);
  });

  test('production text sizes come from typography tokens', () {
    final files = <File>[
      for (final directory in [
        Directory('lib/src'),
        Directory('../../apps/app/lib/src'),
      ])
        ...directory
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart')),
    ];
    expect(files, isNotEmpty);
    final fontSize = RegExp(r'fontSize:\s*[0-9]');
    final formSize = RegExp(r'formFieldStyle\([^;{}]*size:\s*[0-9]');
    final leaks = <String>[];
    for (final file in files) {
      final source = file.readAsStringSync();
      final lines = source.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if ((fontSize.hasMatch(line) || formSize.hasMatch(line)) &&
            !line.contains('Avatar initial geometry')) {
          leaks.add('${file.path}:${i + 1}: ${line.trim()}');
        }
      }
    }
    expect(leaks, isEmpty, reason: leaks.join('\n'));
  });

  test('pot tokens carry badge, contrast and random-shape values', () {
    expect(PircPot.paletteDefault.length, 8);
    expect(PircPot.paletteDefault.first, const Color(0xFFA9BCDD));
    expect(PircPot.paletteMono.length, 5);
    expect(PircPot.eyeDark, const Color(0xFF1B1D22));
    expect(PircPot.eyeLight, const Color(0xFFF4F5F7));
    expect(PircPot.badgeSizeRatio, 0.34);
    expect(PircPot.badgeMinSize, 14);
    expect(PircPot.badgePillRatio, 1.55);
    expect(PircPot.badgeRing, 2);
    expect(PircPot.badgeIconRatio, 0.62);
    expect(PircPot.badgeCrownRatio, 0.68);
    expect(PircPot.badgeDotRatio, 0.2);
    expect(PircPot.badgeDotGapRatio, 0.1);
    expect(PircPot.outlineWidth, 2.4);
    expect(PircPot.outlineMaxUnits, 16);
    expect(PircPot.smallEyeMaxSize, 32);
    expect(PircPot.smallEyeFactor, 1.3);
    expect(PircPot.eyeLuminanceThreshold, 0.5);
    expect(PircPot.letterSizeRatio, 0.4);
    expect(PircPot.letterLuminanceThreshold, 0.55);
    expect(PircPot.offOpacity, 0.5);
    expect(PircPot.motionStyleCalm, 1.45);
    expect(PircPot.motionStyleNatural, 1);
    expect(PircPot.motionStyleLively, 0.7);
    expect(PircPot.motionStyleStatic, 0);
    expect(PircPot.randomSeedMultiplier, 9973);
    expect(PircPot.randomSeedOffset, 7);
    expect(PircPot.randomStepIncrement, 1831565813);
    expect(PircPot.randomAmplitudeBase, 0.025);
    expect(PircPot.randomAmplitudeSpan, 0.085);
    expect(PircPot.randomLowHarmonicGain, 1.1);
    expect(PircPot.randomHighHarmonicGain, 0.6);
    expect(PircPot.randomPhaseRange, 6.2832);
    expect(PircPot.randomSampleCount, 72);
    expect(PircPot.randomRadius, 44);
    expect(PircPot.randomCenterX, 50);
    expect(PircPot.randomCenterY, 51);
    expect(PircPot.randomEyeScaleMin, 0.82);
    expect(PircPot.randomEyeScaleMax, 1);
    expect(PircPot.randomEyeScaleFactor, 1.15);
    expect(PircPot.randomBadgeSample, 27);
    expect(PircPot.randomBadgeRadiusFactor, 0.9);
    expect(PircPot.randomBadgeDiagonal, 0.707);
  });

  test('thresholds and unitless geometry keep their types', () {
    expect(PircThresholds.replyShow, const Duration(milliseconds: 250));
    expect(PircThresholds.loadingDelay, const Duration(milliseconds: 300));
    expect(PircThresholds.gestureEdge, 20);
    expect(PircThresholds.gestureCommit, 0.4);
    expect(PircThresholds.gestureFling, 700);
    expect(PircThresholds.collapseHeight, 0.5);
    expect(PircThresholds.collapseMaxLines, 12);
    expect(PircThresholds.collapseMinLines, 3);
    expect(PircGeometry.pageRetreatRatio, 0.26);
    expect(PircGeometry.messageInScale, 0.98);
    expect(PircGeometry.bubbleInScale, 0.9);
    expect(PircGeometry.sendArrowOutScale, 0.6);
    expect(PircGeometry.sendStopInScale, 0.5);
    expect(PircGeometry.typingDotRestOpacity, 0.45);
    expect(PircGeometry.typingDotPeakOpacity, 1.0);
    expect(PircGeometry.disabledOpacity, 0.5);
  });

  test('tokens and geometry carry the same shared pot values', () {
    final tokensSource = File(tokensPath).readAsStringSync();
    final geometrySource = File(geometryPath).readAsStringSync();
    expect(
      () => validateTokenGeometryConsistency(tokensSource, geometrySource),
      returnsNormally,
    );
    expect(
      () => validateTokenGeometryConsistency(
        tokensSource.replaceFirst('#A9BCDD', '#A9BCDC'),
        geometrySource,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('malformed token data fails validation', () {
    final source = File(tokensPath).readAsStringSync();
    expect(
      () => generateTokens('{"color": {'),
      throwsA(isA<FormatException>()),
    );

    final missingMode = _tokens();
    (missingMode['color']['dark'] as Map).remove('surface.page');
    expect(
      () => generateTokens(jsonEncode(missingMode)),
      throwsA(isA<FormatException>()),
    );

    final invalidColor = _tokens();
    invalidColor['color']['light']['accent.default'] = 'blue';
    expect(
      () => generateTokens(jsonEncode(invalidColor)),
      throwsA(isA<FormatException>()),
    );

    final invalidCurve = _tokens();
    invalidCurve['motion']['curve']['standard'] = [0.4, 0, 1];
    expect(
      () => generateTokens(jsonEncode(invalidCurve)),
      throwsA(isA<FormatException>()),
    );

    final invalidDepth = _tokens();
    invalidDepth['depth']['overlay']['light'] = -1;
    expect(
      () => generateTokens(jsonEncode(invalidDepth)),
      throwsA(isA<FormatException>()),
    );

    final duplicateKey = source.replaceFirst(
      '"duration": {',
      '"duration": { "fast": 150,',
    );
    expect(duplicateKey, isNot(source));
    expect(() => generateTokens(duplicateKey), throwsA(isA<FormatException>()));
  });

  for (final brightness in Brightness.values) {
    test('the $brightness theme carries the token extensions', () {
      final theme = PircTheme.of(brightness);
      expect(theme.brightness, brightness);
      final colors = theme.extension<PircColorTokens>()!;
      expect(theme.colorScheme.primary, colors['action.primary']);
      expect(theme.colorScheme.onPrimary, colors['action.onPrimary']);
      expect(theme.colorScheme.surfaceTint, Colors.transparent);
      expect(theme.scaffoldBackgroundColor, colors['surface.page']);
      expect(colors.values.keys, contains('terminal.bg'));
      expect(theme.extension<PircElevationTokens>(), isNotNull);
      expect(identical(PircTheme.of(brightness), theme), isTrue);
    });
  }
}
