import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../preferences.dart';

const double _welcomeMaxWidth = 360;
const double _brandSize = 96;

/// The lightweight first-launch welcome: a static brand visual, short copy,
/// one primary action and an optional language/appearance sheet. It is shown
/// by the native first-run gate, never on Web.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.onStart});

  final VoidCallback onStart;

  Future<void> _openPreferences(BuildContext context) => showPircSheet<void>(
    context,
    useRootNavigator: true,
    grouped: true,
    titleBuilder: (context) => AppLocalizations.of(context).welcomePreferences,
    contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
    builder: (_) => const _PreferencesSheet(),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      key: const Key('welcome-screen'),
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= PircBreakpoints.portrait;
            final horizontal = wide
                ? PircSpacing.stackXl
                : PircSpacing.gutterPhone;
            const vertical = PircSpacing.stackXl;
            final minHeight = constraints.maxHeight > vertical * 2
                ? constraints.maxHeight - vertical * 2
                : 0.0;
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: horizontal,
                vertical: vertical,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: _welcomeMaxWidth,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Center(child: _WelcomeBrandMark()),
                          const SizedBox(height: PircSpacing.stackXl),
                          Semantics(
                            header: true,
                            child: Text(
                              l10n.welcomeTitle,
                              textAlign: TextAlign.center,
                              style: text.headlineSmall,
                            ),
                          ),
                          const SizedBox(height: PircSpacing.stackSm),
                          Text(
                            l10n.welcomeSubtitle,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: colors['text.secondary'],
                            ),
                          ),
                          const SizedBox(
                            height: PircSpacing.stackXl + PircSpacing.stackSm,
                          ),
                          FilledButton(
                            key: const Key('welcome-start'),
                            onPressed: onStart,
                            child: Text(l10n.welcomeStart),
                          ),
                          const SizedBox(height: PircSpacing.stackXs),
                          TextButton(
                            key: const Key('welcome-preferences'),
                            onPressed: () => _openPreferences(context),
                            child: Text(l10n.welcomePreferences),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The latest pirc app mark, outlined so its rounded edge reads on the
/// grouped background in both themes. Static until stage 3b connects the F
/// avatar painter.
class _WelcomeBrandMark extends StatelessWidget {
  const _WelcomeBrandMark();

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final radius = BorderRadius.circular(
      _brandSize *
          PircBrandMarkPainter.cornerRadius /
          PircBrandMarkPainter.viewBox,
    );
    return DecoratedBox(
      key: const Key('welcome-brand-mark'),
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: colors['line.strong'],
          width: PircSize.strokeBorder,
        ),
      ),
      child: PircBrandMark(
        size: _brandSize,
        brightness: Theme.of(context).brightness,
      ),
    );
  }
}

class _PreferencesSheet extends ConsumerWidget {
  const _PreferencesSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final language = ref.watch(languageProvider);
    final mode = ref.watch(themeModeProvider);
    final scale = ref.watch(textScaleProvider);
    final motion = ref.watch(motionPreferenceProvider);
    return Column(
      key: const Key('welcome-preferences-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.language),
        GroupedList(
          children: [
            PircOptionRow(
              key: const Key('welcome-language-system'),
              label: l10n.languageSystem,
              selected: language == null,
              selectionGroup: true,
              onTap: () => ref.read(languageProvider.notifier).select(null),
            ),
            PircOptionRow(
              key: const Key('welcome-language-english'),
              label: l10n.languageEnglish,
              selected: language == 'en',
              selectionGroup: true,
              onTap: () => ref.read(languageProvider.notifier).select('en'),
            ),
            PircOptionRow(
              key: const Key('welcome-language-zh'),
              label: l10n.languageTraditionalChinese,
              selected: language == 'zh-TW',
              selectionGroup: true,
              onTap: () => ref.read(languageProvider.notifier).select('zh-TW'),
            ),
          ],
        ),
        GroupLabel(l10n.appearance),
        GroupedList(
          children: [
            for (final (value, label) in [
              (ThemeMode.system, l10n.appearanceSystem),
              (ThemeMode.light, l10n.appearanceLight),
              (ThemeMode.dark, l10n.appearanceDark),
            ])
              PircOptionRow(
                key: Key('welcome-appearance-${value.name}'),
                label: label,
                selected: mode == value,
                selectionGroup: true,
                onTap: () => ref.read(themeModeProvider.notifier).select(value),
              ),
          ],
        ),
        GroupLabel(l10n.textSize),
        GroupedList(
          children: [
            for (final (value, name, label) in [
              (0.9, 'small', l10n.textSmall),
              (1.0, 'default', l10n.textDefault),
              (1.15, 'large', l10n.textLarge),
              (1.3, 'larger', l10n.textLarger),
            ])
              PircOptionRow(
                key: Key('welcome-text-$name'),
                label: label,
                selected: scale == value,
                selectionGroup: true,
                onTap: () => ref.read(textScaleProvider.notifier).select(value),
              ),
          ],
        ),
        GroupLabel(l10n.motionEffects),
        GroupedList(
          children: [
            for (final (value, label) in [
              (PircMotionPreference.system, l10n.motionEffectsSystem),
              (PircMotionPreference.full, l10n.motionEffectsFull),
              (PircMotionPreference.reduced, l10n.motionEffectsReduced),
              (PircMotionPreference.off, l10n.motionEffectsOff),
            ])
              PircOptionRow(
                key: Key('welcome-motion-${value.name}'),
                label: label,
                selected: motion == value,
                selectionGroup: true,
                onTap: () =>
                    ref.read(motionPreferenceProvider.notifier).select(value),
              ),
          ],
        ),
      ],
    );
  }
}
