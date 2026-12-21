import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../calendar/calendar_data.dart';
import '../connection/connection.dart';
import '../format.dart';
import '../platform/app_icon.dart';
import '../preferences.dart';
import '../web_cjk_fonts.dart';
import 'settings_widgets.dart';
import 'shared_computer.dart';
import 'traditional_chinese_label.dart';

/// General: language, appearance, the app icon (Android and macOS), text size, time zone and the tab the app
/// opens on.
class GeneralPage extends ConsumerStatefulWidget {
  const GeneralPage({super.key});

  @override
  ConsumerState<GeneralPage> createState() => _GeneralPageState();
}

class _GeneralPageState extends ConsumerState<GeneralPage> {
  int _languageRequest = 0;
  bool _loadingChinese = false;

  @override
  void dispose() {
    _languageRequest++;
    super.dispose();
  }

  void _selectLanguage(LanguageNotifier languages, String? language) {
    _languageRequest++;
    if (_loadingChinese) setState(() => _loadingChinese = false);
    languages.select(language);
  }

  Future<void> _selectChinese(LanguageNotifier languages) async {
    if (!ref.read(webFontFallbackEnabledProvider)) {
      languages.select('zh-TW');
      return;
    }
    final request = ++_languageRequest;
    if (!_loadingChinese) setState(() => _loadingChinese = true);
    final fonts = ref.read(webCjkFontsProvider.notifier);
    await fonts.ensureUi();
    if (!mounted || request != _languageRequest) return;
    setState(() => _loadingChinese = false);
    languages.select('zh-TW');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final language = ref.watch(languageProvider);
    final mode = ref.watch(themeModeProvider);
    final scale = ref.watch(textScaleProvider);
    final start = ref.watch(startTabProvider);
    final motion = ref.watch(motionPreferenceProvider);
    final avatarMovement = ref.watch(avatarMovementProvider);
    final characterReveal = ref.watch(characterRevealProvider);
    final idleMotion = ref.watch(idleMotionProvider);
    final haptics = ref.watch(hapticsProvider);
    final proactiveExpressions = ref.watch(proactiveExpressionsProvider);
    final languages = ref.read(languageProvider.notifier);
    final modes = ref.read(themeModeProvider.notifier);
    final appIcons = ref.watch(appIconPlatformProvider) != null;
    final appIconFollow = ref.watch(appIconFollowProvider);
    final appIconChoice = ref.watch(appIconChoiceProvider);
    return SettingsPage(
      title: l10n.settingsGeneral,
      children: [
        SettingsGroup(
          title: l10n.language,
          children: [
            ChoiceRow(
              label: l10n.languageSystem,
              selected: language == null,
              onTap: () => _selectLanguage(languages, null),
            ),
            ChoiceRow(
              label: l10n.languageEnglish,
              selected: language == 'en',
              onTap: () => _selectLanguage(languages, 'en'),
            ),
            ChoiceRow(
              label: l10n.languageTraditionalChinese,
              labelWidget: TraditionalChineseLabel(
                l10n.languageTraditionalChinese,
              ),
              trailing: _loadingChinese
                  ? PircProgress(
                      size: PircProgressSize.inline,
                      semanticLabel: l10n.languageLoading,
                    )
                  : null,
              selected: language == 'zh-TW',
              onTap: () {
                unawaited(_selectChinese(languages));
              },
            ),
          ],
        ),
        SettingsGroup(
          title: l10n.appearance,
          children: [
            for (final (value, label) in [
              (ThemeMode.system, l10n.appearanceSystem),
              (ThemeMode.light, l10n.appearanceLight),
              (ThemeMode.dark, l10n.appearanceDark),
            ])
              ChoiceRow(
                label: label,
                selected: mode == value,
                onTap: () => modes.select(value),
              ),
          ],
        ),
        if (appIcons)
          SettingsGroup(
            title: l10n.appIcon,
            children: [
              _SwitchRow(
                rowKey: const Key('app-icon-follow'),
                label: l10n.appIconFollow,
                detail: l10n.appIconFollowDetail,
                value: appIconFollow,
                onChanged: (follow) {
                  // Turning it off keeps the icon on screen: the manual choice
                  // starts as the icon that is showing now.
                  if (!follow) {
                    ref
                        .read(appIconChoiceProvider.notifier)
                        .select(
                          effectiveAppIcon(
                            follow: true,
                            choice: appIconChoice,
                            brightness: Theme.of(context).brightness,
                          ),
                        );
                  }
                  ref.read(appIconFollowProvider.notifier).select(follow);
                },
              ),
              if (!appIconFollow)
                for (final (value, label) in [
                  (AppIconVariant.dark, l10n.appIconDark),
                  (AppIconVariant.light, l10n.appIconLight),
                ])
                  ChoiceRow(
                    key: ValueKey('app-icon-${value.name}'),
                    leading: _AppIconPreview(value),
                    label: label,
                    selected: appIconChoice == value,
                    onTap: () =>
                        ref.read(appIconChoiceProvider.notifier).select(value),
                  ),
            ],
          ),
        SettingsGroup(
          title: l10n.textSize,
          children: [
            for (final (value, label) in [
              (0.9, l10n.textSmall),
              (1.0, l10n.textDefault),
              (1.15, l10n.textLarge),
              (1.3, l10n.textLarger),
            ])
              ChoiceRow(
                label: label,
                selected: scale == value,
                onTap: () => ref.read(textScaleProvider.notifier).select(value),
              ),
          ],
        ),
        SettingsGroup(
          title: l10n.timeZone,
          children: [
            ListTile(
              key: const Key('time-zone'),
              title: Text(_zoneLabel(l10n, ref, ref.watch(timeZoneProvider))),
              subtitle: Text(l10n.timeZoneNote),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickTimeZone(context, ref),
            ),
          ],
        ),
        SettingsGroup(
          title: l10n.startTab,
          children: [
            for (final (path, label) in [
              ('/chat', l10n.tabChat),
              ('/work', l10n.tabWork),
              ('/activity', l10n.tabActivity),
              ('/calendar', l10n.tabCalendar),
            ])
              ChoiceRow(
                label: label,
                selected: start == path,
                onTap: () => ref.read(startTabProvider.notifier).select(path),
              ),
          ],
        ),
        SettingsGroup(
          title: l10n.motionEffects,
          children: [
            for (final (value, label) in [
              (PircMotionPreference.system, l10n.motionEffectsSystem),
              (PircMotionPreference.full, l10n.motionEffectsFull),
              (PircMotionPreference.reduced, l10n.motionEffectsReduced),
              (PircMotionPreference.off, l10n.motionEffectsOff),
            ])
              ChoiceRow(
                key: ValueKey('motion-${value.name}'),
                label: label,
                selected: motion == value,
                onTap: () =>
                    ref.read(motionPreferenceProvider.notifier).select(value),
              ),
          ],
        ),
        SettingsGroup(
          title: l10n.interaction,
          children: [
            _SwitchRow(
              rowKey: const Key('avatar-movement'),
              label: l10n.avatarMovement,
              detail: l10n.avatarMovementDetail,
              value: avatarMovement,
              onChanged: ref.read(avatarMovementProvider.notifier).select,
            ),
            _SwitchRow(
              rowKey: const Key('idle-motion'),
              label: l10n.idleMotion,
              detail: l10n.idleMotionDetail,
              value: idleMotion,
              onChanged: ref.read(idleMotionProvider.notifier).select,
            ),
            _SwitchRow(
              rowKey: const Key('character-reveal'),
              label: l10n.characterReveal,
              detail: l10n.characterRevealDetail,
              value: characterReveal,
              onChanged: ref.read(characterRevealProvider.notifier).select,
            ),
            _SwitchRow(
              rowKey: const Key('haptics'),
              label: l10n.hapticFeedback,
              detail: l10n.hapticFeedbackDetail,
              value: haptics,
              onChanged: ref.read(hapticsProvider.notifier).select,
            ),
          ],
        ),
        SettingsGroup(
          title: l10n.potExpressions,
          children: [
            _SwitchRow(
              rowKey: const Key('proactive-expressions'),
              label: l10n.proactiveExpressions,
              detail: l10n.proactiveExpressionsDetail,
              value: proactiveExpressions,
              onChanged: ref.read(proactiveExpressionsProvider.notifier).select,
            ),
          ],
        ),
      ],
    );
  }
}

/// A 32 px picture of an app icon for a choice row, in a 1 px `line.strong`
/// outline so each icon keeps its rounded edge on a row of its own colour.
class _AppIconPreview extends StatelessWidget {
  const _AppIconPreview(this.variant);

  final AppIconVariant variant;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final shape = BorderRadius.circular(PircRadius.sm);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        border: Border.all(color: colors['line.strong']),
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: Image.asset(
          'assets/app_icon/${variant.name}.png',
          width: 32,
          height: 32,
          filterQuality: FilterQuality.medium,
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}

/// A grouped preference row whose whole surface toggles the shared switch.
///
/// The row is one focusable tap target and one labelled toggle semantics
/// node; the switch is visual only inside it.
class _SwitchRow extends StatefulWidget {
  const _SwitchRow({
    required this.rowKey,
    required this.label,
    required this.detail,
    required this.value,
    required this.onChanged,
  });

  final Key rowKey;
  final String label;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<_SwitchRow> createState() => _SwitchRowState();
}

class _SwitchRowState extends State<_SwitchRow> {
  bool _focused = false;

  void _toggle() {
    PircHaptics.light(context);
    widget.onChanged(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Semantics(
      key: widget.rowKey,
      container: true,
      toggled: widget.value,
      enabled: true,
      focusable: true,
      focused: _focused,
      label: widget.label,
      hint: widget.detail.isEmpty ? null : widget.detail,
      onTap: _toggle,
      excludeSemantics: true,
      child: InkWell(
        onFocusChange: (focused) => setState(() => _focused = focused),
        onTap: _toggle,
        excludeFromSemantics: true,
        hoverColor: colors['fill.hover'],
        highlightColor: colors['fill.hoverStrong'],
        focusColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.all(
              color: _focused ? colors['accent.default'] : Colors.transparent,
              width: 1.5,
            ),
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          child: GroupedRow(
            titleWidget: Text(
              widget.label,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            subtitle: widget.detail,
            wrapSubtitle: true,
            trailing: IgnorePointer(
              child: ExcludeSemantics(
                child: PircSwitch(
                  value: widget.value,
                  onChanged: widget.onChanged,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _zoneLabel(AppLocalizations l10n, WidgetRef ref, String? offset) =>
    offset == null
    ? l10n.timeZoneDevice(zoneOffset(ref.read(clockProvider)()))
    : l10n.timeZoneUtc(offset);

Future<void> _pickTimeZone(BuildContext context, WidgetRef ref) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        final current = ref.read(timeZoneProvider);
        void pick(String? offset) {
          ref.read(timeZoneProvider.notifier).select(offset);
          Navigator.pop(context);
        }

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (context, scroll) => ListView(
            controller: scroll,
            children: [
              ChoiceRow(
                label: _zoneLabel(l10n, ref, null),
                selected: current == null,
                onTap: () => pick(null),
              ),
              for (final offset in timeZoneChoices)
                ChoiceRow(
                  label: l10n.timeZoneUtc(offset),
                  selected: current == offset,
                  onTap: () => pick(offset),
                ),
            ],
          ),
        );
      },
    );

/// Account and this device: the account name, the Gateway, and "Unpair this
/// device…" (native builds), which removes the token and local data.
class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final connection = ref.watch(connectionProvider).connection;
    final web = ref.watch(isWebProvider);
    return SettingsPage(
      title: l10n.settingsAccount,
      children: [
        SettingsGroup(
          children: [
            ListTile(
              title: Text(l10n.accountName),
              trailing: Text(connection?.account ?? '—'),
            ),
            ListTile(
              title: Text(l10n.accountGateway),
              subtitle: Text(connection?.gateway.toString() ?? '—'),
            ),
          ],
        ),
        if (web) const SettingsGroup(children: [SharedComputerTile()]),
        if (!web)
          SettingsGroup(
            children: [
              ListTile(
                title: Text(
                  l10n.unpair,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () async {
                  final sure = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(l10n.unpairTitle),
                      content: Text(l10n.unpairBody),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: Text(l10n.cancel),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: Text(l10n.unpairConfirm),
                        ),
                      ],
                    ),
                  );
                  if (sure == true) {
                    await ref.read(connectionProvider.notifier).unpair();
                  }
                },
              ),
            ],
          ),
      ],
    );
  }
}

/// A row that opens a settings sub-page.
class SettingsLink extends StatelessWidget {
  const SettingsLink({
    super.key,
    required this.icon,
    required this.label,
    required this.path,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String path;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, size: 20),
    title: Text(label),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => context.push(path),
  );
}
