import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../calendar/calendar_data.dart';
import '../connection/connection.dart';
import '../format.dart';
import '../platform/app_icon.dart';
import '../platform/refresh_rate.dart';
import '../preferences.dart';
import '../web_cjk_fonts.dart';
import 'question_language_group.dart';
import 'settings_widgets.dart';
import 'shared_computer.dart';
import 'traditional_chinese_label.dart';
import 'work_place_section.dart';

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
    final shield = ref.watch(approvalShieldProvider);
    final sendWhileWorking = ref.watch(sendWhileWorkingProvider);
    final languages = ref.read(languageProvider.notifier);
    final modes = ref.read(themeModeProvider.notifier);
    final appIcons = ref.watch(appIconPlatformProvider) != null;
    final appIconFollow = ref.watch(appIconFollowProvider);
    final appIconChoice = ref.watch(appIconChoiceProvider);
    return SettingsPage(
      title: l10n.settingsGeneral,
      children: [
        GroupLabel(l10n.language),
        GroupedList(
          children: [
            GroupedRow(
              title: l10n.languageSystem,
              selected: language == null,
              onTap: () => _selectLanguage(languages, null),
            ),
            GroupedRow(
              title: l10n.languageEnglish,
              selected: language == 'en',
              onTap: () => _selectLanguage(languages, 'en'),
            ),
            GroupedRow(
              titleWidget: TraditionalChineseLabel(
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
        const QuestionLanguageGroup(),
        GroupLabel(l10n.appearance),
        GroupedList(
          children: [
            for (final (value, label) in [
              (ThemeMode.system, l10n.appearanceSystem),
              (ThemeMode.light, l10n.appearanceLight),
              (ThemeMode.dark, l10n.appearanceDark),
            ])
              GroupedRow(
                title: label,
                selected: mode == value,
                onTap: () => modes.select(value),
              ),
          ],
        ),
        if (appIcons) ...[
          GroupLabel(l10n.appIcon),
          GroupedList(
            children: [
              GroupedSwitchRow(
                key: const Key('app-icon-follow'),
                title: l10n.appIconFollow,
                // Only Android has home screens that keep the icon.
                subtitle: defaultTargetPlatform == TargetPlatform.android
                    ? l10n.appIconFollowDetailAndroid
                    : l10n.appIconFollowDetail,
                wrapSubtitle: true,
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
                  GroupedRow(
                    key: ValueKey('app-icon-${value.name}'),
                    leading: _AppIconPreview(value),
                    title: label,
                    selected: appIconChoice == value,
                    onTap: () =>
                        ref.read(appIconChoiceProvider.notifier).select(value),
                  ),
            ],
          ),
        ],
        GroupLabel(l10n.textSize),
        GroupedList(
          children: [
            for (final (value, label) in [
              (0.9, l10n.textSmall),
              (1.0, l10n.textDefault),
              (1.15, l10n.textLarge),
              (1.3, l10n.textLarger),
            ])
              GroupedRow(
                title: label,
                selected: scale == value,
                onTap: () => ref.read(textScaleProvider.notifier).select(value),
              ),
          ],
        ),
        GroupLabel(l10n.timeZone),
        GroupedList(
          children: [
            GroupedRow(
              key: const Key('time-zone'),
              title: _zoneLabel(l10n, ref, ref.watch(timeZoneProvider)),
              subtitle: l10n.timeZoneNote,
              wrapSubtitle: true,
              trailing: const SettingsChevron(),
              onTap: () => _pickTimeZone(context, ref),
            ),
          ],
        ),
        GroupLabel(l10n.startTab),
        GroupedList(
          children: [
            for (final (path, label) in [
              ('/chat', l10n.tabChat),
              ('/work', l10n.tabWork),
              ('/activity', l10n.tabActivity),
              ('/calendar', l10n.tabCalendar),
            ])
              GroupedRow(
                title: label,
                selected: start == path,
                onTap: () => ref.read(startTabProvider.notifier).select(path),
              ),
          ],
        ),
        GroupLabel(l10n.tabsSetting),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const Key('keep-tabs'),
              title: l10n.keepTabs,
              subtitle: l10n.keepTabsDetail,
              wrapSubtitle: true,
              value: ref.watch(keepTabsProvider),
              onChanged: ref.read(keepTabsProvider.notifier).select,
            ),
            GroupedSwitchRow(
              key: const Key('swipe-tabs'),
              title: l10n.swipeTabs,
              subtitle: l10n.swipeTabsDetail,
              wrapSubtitle: true,
              value: ref.watch(swipeTabsProvider),
              onChanged: ref.read(swipeTabsProvider.notifier).select,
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
              GroupedRow(
                key: ValueKey('motion-${value.name}'),
                title: label,
                selected: motion == value,
                onTap: () =>
                    ref.read(motionPreferenceProvider.notifier).select(value),
              ),
          ],
        ),
        if (ref.watch(refreshRatePlatformProvider) != null) ...[
          GroupLabel(l10n.refreshRate),
          GroupedList(
            children: [
              for (final (value, label) in [
                (RefreshRate.system, l10n.refreshRateSystem),
                (RefreshRate.sixty, l10n.refreshRateSixty),
                (RefreshRate.highest, l10n.refreshRateHighest),
              ])
                GroupedRow(
                  key: ValueKey('refresh-rate-${value.name}'),
                  title: label,
                  selected: ref.watch(refreshRateProvider) == value,
                  onTap: () =>
                      ref.read(refreshRateProvider.notifier).select(value),
                ),
            ],
          ),
          GroupNote(l10n.refreshRateNote),
        ],
        GroupLabel(l10n.interaction),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const Key('avatar-movement'),
              title: l10n.avatarMovement,
              subtitle: l10n.avatarMovementDetail,
              wrapSubtitle: true,
              value: avatarMovement,
              onChanged: ref.read(avatarMovementProvider.notifier).select,
            ),
            GroupedSwitchRow(
              key: const Key('idle-motion'),
              title: l10n.idleMotion,
              subtitle: l10n.idleMotionDetail,
              wrapSubtitle: true,
              value: idleMotion,
              onChanged: ref.read(idleMotionProvider.notifier).select,
            ),
            GroupedSwitchRow(
              key: const Key('character-reveal'),
              title: l10n.characterReveal,
              subtitle: l10n.characterRevealDetail,
              wrapSubtitle: true,
              value: characterReveal,
              onChanged: ref.read(characterRevealProvider.notifier).select,
            ),
            GroupedSwitchRow(
              key: const Key('haptics'),
              title: l10n.hapticFeedback,
              subtitle: l10n.hapticFeedbackDetail,
              wrapSubtitle: true,
              value: haptics,
              onChanged: ref.read(hapticsProvider.notifier).select,
            ),
          ],
        ),
        GroupLabel(l10n.sendWhileWorkingSetting),
        GroupedList(
          children: [
            for (final (value, label) in [
              (SendWhen.steer, l10n.whenSteer),
              (SendWhen.followUp, l10n.whenQueue),
            ])
              GroupedRow(
                key: ValueKey('send-while-working-${value.name}'),
                title: label,
                selected: sendWhileWorking == value,
                onTap: () =>
                    ref.read(sendWhileWorkingProvider.notifier).select(value),
              ),
          ],
        ),
        GroupNote(l10n.sendWhileWorkingNote),
        GroupLabel(l10n.approvalShieldSetting),
        GroupedList(
          children: [
            for (final (value, label) in [
              (ApprovalShield.fullAccess, l10n.approvalShieldFullAccess),
              (ApprovalShield.always, l10n.approvalShieldAlways),
              (ApprovalShield.never, l10n.approvalShieldNever),
            ])
              GroupedRow(
                key: ValueKey('approval-shield-${value.name}'),
                title: label,
                selected: shield == value,
                onTap: () =>
                    ref.read(approvalShieldProvider.notifier).select(value),
              ),
          ],
        ),
        GroupNote(l10n.approvalShieldNote),
        const WorkPlaceSection(),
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

String _zoneLabel(AppLocalizations l10n, WidgetRef ref, String? offset) =>
    offset == null
    ? l10n.timeZoneDevice(zoneOffset(ref.read(clockProvider)()))
    : l10n.timeZoneUtc(offset);

Future<void> _pickTimeZone(BuildContext context, WidgetRef ref) =>
    showPircSheet<void>(
      context,
      title: AppLocalizations.of(context).timeZone,
      contentPadding: const EdgeInsets.symmetric(vertical: PircSpacing.stackSm),
      builder: (sheet) {
        final l10n = AppLocalizations.of(sheet);
        final current = ref.read(timeZoneProvider);
        void pick(String? offset) {
          ref.read(timeZoneProvider.notifier).select(offset);
          Navigator.of(sheet).pop();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GroupedRow(
              title: _zoneLabel(l10n, ref, null),
              selected: current == null,
              onTap: () => pick(null),
            ),
            for (final offset in timeZoneChoices)
              GroupedRow(
                title: l10n.timeZoneUtc(offset),
                selected: current == offset,
                onTap: () => pick(offset),
              ),
          ],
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
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            SettingsControlRow(
              title: l10n.accountName,
              control: Text(connection?.account ?? '—'),
              inlineTextValue: true,
            ),
            GroupedRow(
              title: l10n.accountGateway,
              subtitle: connection?.gateway.toString() ?? '—',
              wrapSubtitle: true,
            ),
          ],
        ),
        if (web) ...[
          const SizedBox(height: PircSpacing.stackLg),
          const GroupedList(children: [SharedComputerTile()]),
        ],
        if (!web) ...[
          const SizedBox(height: PircSpacing.stackLg),
          GroupedList(
            children: [
              GroupedRow(
                title: l10n.unpair,
                titleColor: PircColorTokens.of(context)['status.danger'],
                onTap: () async {
                  final sure = await showPircConfirmSheet(
                    context,
                    title: l10n.unpairTitle,
                    message: l10n.unpairBody,
                    cancelLabel: l10n.cancel,
                    confirmLabel: l10n.unpairConfirm,
                    danger: true,
                  );
                  if (sure) {
                    await ref.read(connectionProvider.notifier).unpair();
                  }
                },
              ),
            ],
          ),
        ],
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
  Widget build(BuildContext context) {
    return GroupedRow(
      leading: SettingsLeadingIcon(icon),
      title: label,
      subtitle: subtitle,
      wrapSubtitle: true,
      trailing: const SettingsChevron(),
      onTap: () => context.push(path),
    );
  }
}
