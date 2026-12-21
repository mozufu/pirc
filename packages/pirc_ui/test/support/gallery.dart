import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Sample data for the component tests and goldens (English, so the golden
/// fonts cover every glyph).
abstract final class Samples {
  static Widget avatar(
    String name,
    int color, {
    AvatarSize size = AvatarSize.standard,
    AvatarStatus status = AvatarStatus.none,
    bool me = false,
  }) => Avatar(name: name, color: color, size: size, status: status, me: me);

  /// One section per component, on the grouped page colour where the E
  /// screens use it.
  static List<(String, Widget)> sections(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final grouped = colors['surface.grouped'];
    return [
      (
        'Avatar',
        Wrap(
          spacing: 16,
          runSpacing: 16,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            for (var c = 1; c <= 5; c++) avatar('Pot $c', c),
            avatar('Me', 1, me: true),
            avatar('Butler', 1, size: AvatarSize.sm),
            avatar('Butler', 2, size: AvatarSize.md),
            avatar('Butler', 3, size: AvatarSize.lg),
          ],
        ),
      ),
      (
        'AvatarStatus',
        Wrap(
          spacing: 24,
          children: [
            avatar('Tester', 2, status: AvatarStatus.working),
            avatar(
              'Tester',
              2,
              size: AvatarSize.md,
              status: AvatarStatus.working,
            ),
            avatar(
              'Tester',
              2,
              size: AvatarSize.sm,
              status: AvatarStatus.working,
            ),
            avatar('Travel', 4, status: AvatarStatus.unavailable),
            avatar('Butler', 1),
          ],
        ),
      ),
      (
        'GroupAvatar',
        const Wrap(
          spacing: 24,
          children: [
            GroupAvatar(
              first: AvatarFace('Butler', color: 1),
              second: AvatarFace('Researcher', color: 3),
            ),
            GroupAvatar(
              small: true,
              first: AvatarFace('Travel', color: 4),
              second: AvatarFace('Butler', color: 1),
            ),
          ],
        ),
      ),
      (
        'ChatRow',
        Column(
          children: [
            ChatRow(
              divider: false,
              avatar: avatar('Butler', 1),
              title: 'Butler',
              role: 'Lead',
              time: '09:00',
              preview: 'Start "Tidy the API docs"?',
              previewWarning: true,
              badge: const ChatBadge.attention('2'),
              onTap: () {},
            ),
            ChatRow(
              avatar: const GroupAvatar(
                first: AvatarFace('Butler', color: 1),
                second: AvatarFace('Researcher', color: 3),
              ),
              title: 'Mobile team',
              role: '4 members',
              time: '10:34',
              preview: 'Tester: OK, I opened a work session.',
              badge: const ChatBadge.unread('3'),
              selected: true,
              onTap: () {},
            ),
            ChatRow(
              avatar: avatar('Tester', 2, status: AvatarStatus.working),
              title: 'Tester with a very long name that does not fit',
              role: 'Testing',
              time: '10:42',
              preview: 'I passed the nightly problem to you',
              previousSelected: true,
              onTap: () {},
            ),
            ChatRow(
              title: 'Check the nightly test',
              role: 'From Tester',
              time: '10:42',
              preview: 'CI-runner · Waiting for your answer',
              onTap: () {},
            ),
          ],
        ),
      ),
      (
        'Bubble',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Bubble(
              avatar: avatar('Butler', 1, size: AvatarSize.sm),
              text: 'Morning. Three nightly tests failed; Tester is on it.',
            ),
            Bubble(
              avatar: avatar('Butler', 1, size: AvatarSize.sm),
              name: 'Butler',
              hostLabel: 'Host',
              text: TextSpan(
                children: [
                  Bubble.mention(context, '@Tester'),
                  const TextSpan(text: ' can you rerun only the failures?'),
                ],
              ),
              meta: 'Woke Tester',
            ),
            const Bubble.mine(text: 'Yes, rerun only the failed cases.'),
            Bubble(
              avatar: avatar('Tester', 2, size: AvatarSize.sm),
              name: 'Me (Tester)',
              rightSide: true,
              tint: 2,
              text: 'All three were time-outs.',
            ),
            const HandoffLine(
              parts: [
                HandoffPart.name('Butler'),
                HandoffPart('asked'),
                HandoffPart.name('Tester'),
                HandoffPart('to handle "Check the nightly test"'),
              ],
            ),
          ],
        ),
      ),
      (
        'WorkCard',
        Padding(
          padding: const EdgeInsets.only(left: 36),
          child: WorkCard(
            title: 'Check the nightly test',
            meta: 'Coordinated by Tester · CI-runner',
            status: ResultStatus.needsInput,
            statusLabel: 'Waiting for your answer',
            onTap: () {},
          ),
        ),
      ),
      (
        'MentionPopover',
        MentionPopover<String>(
          header: 'Who? Each uses only its own permissions and budget',
          onSelected: (_) {},
          options: [
            MentionOption(
              value: 'butler',
              avatar: avatar('Butler', 1, size: AvatarSize.md),
              name: 'Butler',
              hostLabel: 'Host',
              detail: r'Can start work · $4.20 / $20 this month',
            ),
            MentionOption(
              value: 'researcher',
              avatar: avatar('Researcher', 3, size: AvatarSize.md),
              name: 'Researcher',
              detail: 'Reads pirc mobile · cannot start work',
            ),
          ],
        ),
      ),
      (
        'ProfileHeader',
        ColoredBox(
          color: grouped,
          child: ProfileHeader(
            avatar: avatar('Butler', 1, size: AvatarSize.lg),
            name: 'Butler',
            intro: 'Keeps track of what needs your decision.',
            chips: const [
              ProfileChip('Observing', dot: 'accent.default'),
              ProfileChip('Hosts 1 group'),
            ],
            actions: [
              ProfileAction(
                icon: LucideIcons.messageCircle,
                label: 'Message',
                onTap: () {},
              ),
              ProfileAction(
                icon: LucideIcons.pause,
                label: 'Pause',
                onTap: () {},
              ),
              ProfileAction(
                icon: LucideIcons.arrowLeftRight,
                label: 'Hand over',
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
      (
        'HandoverItem',
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors['surface.layer'],
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              HandoverItem(
                first: true,
                kind: 'Duty',
                title: 'Sum up what needs your decision each morning',
                subtitle: 'Daily 09:00 · summary',
                toLabel: 'To',
                target: HandoverTarget(
                  label: 'Tester',
                  avatar: Avatar.custom(
                    name: 'Tester',
                    color: 2,
                    diameter: 26,
                    fontSize: 11,
                  ),
                  onTap: () {},
                ),
                fit: HandoverFit.ok,
                fitText: 'Enough permissions',
                onExpand: () {},
              ),
              HandoverItem(
                kind: 'Watch',
                title: 'Watch pirc mobile for stuck work',
                subtitle: 'Suggest after 30 minutes stuck',
                checked: true,
                onChecked: (_) {},
                fit: HandoverFit.narrowed,
                fitText: 'Tester cannot read Laptop; it watches CI-runner only',
                onExpand: () {},
                expanded: true,
                details: const ['Started 11/02', 'Last noticed 10:12'],
              ),
              HandoverItem(
                kind: 'Hosts',
                title: 'Mobile team',
                subtitle: '4 members · pirc mobile',
                toLabel: 'To',
                target: HandoverTarget(
                  label: 'No one',
                  none: true,
                  onTap: () {},
                ),
                fit: HandoverFit.stop,
                fitText: 'The group loses its host',
              ),
              const HandoverItem(
                kind: 'Reminder',
                title: 'Remind about the dentist',
                checked: false,
                fit: HandoverFit.muted,
                fitText: 'Not handed over',
              ),
            ],
          ),
        ),
      ),
      (
        'ModelAccess',
        Wrap(
          spacing: 8,
          children: [
            ModelAccess(label: 'Direct', onTap: () {}),
            ModelAccess(label: 'Ask you', onTap: () {}),
          ],
        ),
      ),
      (
        'LogRow',
        Column(
          children: [
            LogRow(
              avatar: avatar('Butler', 1, size: AvatarSize.sm),
              who: 'Butler',
              target: 'wants work · Claude Opus · High',
              time: '10:45',
              tag: const LogTag('Needs approval', tone: LogTagTone.attention),
              quote:
                  'Compare three API specs: Sonnet compared twice and disagreed',
              onTap: () {},
            ),
            LogRow(
              avatar: avatar('Tester', 2, size: AvatarSize.sm),
              who: 'Tester',
              target: '→ Butler',
              time: '10:42',
              tag: const LogTag('Message', tone: LogTagTone.direct),
              quote: 'All three failures are time-outs.',
              onTap: () {},
            ),
            LogRow(
              avatar: avatar('Butler', 1, size: AvatarSize.sm),
              who: 'Butler',
              target: '→ Tester',
              time: '10:40',
              tag: const LogTag('Handed over'),
              quote: 'Check the nightly test: find the cause first.',
            ),
          ],
        ),
      ),
      (
        'PovBar',
        Column(
          children: [
            PovBar(
              avatar: avatar('Tester', 2, size: AvatarSize.sm),
              title: "See Tester's point of view",
              subtitle: 'Its chat list and records · read only',
              onTap: () {},
            ),
            PovReadOnlyBar(
              text: "Read only: Tester's records",
              actionLabel: 'Open the work',
              onAction: () {},
            ),
          ],
        ),
      ),
      (
        'Stats',
        ColoredBox(
          color: grouped,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              const SizedBox(height: 4),
              const StatGrid(
                values: [
                  StatValue('1.24B', 'Tokens in all'),
                  StatValue(r'$182', 'Cost (estimate)'),
                  StatValue('41', 'Days in a row'),
                  StatValue('6', 'Pots'),
                ],
              ),
              StatCard(
                title: 'Tokens per day',
                tabs: const ['Day', 'Week', 'Total'],
                onTab: (_) {},
                child: Heatmap(
                  levels: [
                    for (var i = 0; i < 18 * 7; i++) (i * 7 + i ~/ 5) % 5,
                  ],
                  monthLabels: const ['Aug', 'Sep', 'Oct', 'Nov'],
                  lessLabel: 'Less',
                  moreLabel: 'More',
                  semanticLabel: 'Tokens per day, last 18 weeks',
                ),
              ),
              const StatCard(
                child: WeeklyBars(
                  values: [3, 5, 4, 8, 6, 9, 7, 12, 10, 8, 11, 6],
                  labels: ['12 weeks ago', 'This week 190M'],
                  semanticLabel: 'Tokens per week, last 12 weeks',
                ),
              ),
              const StatCard(
                child: CumulativeArea(
                  totals: [0, 10, 18, 40, 52, 80, 96, 124],
                  labels: ['Mar', 'Now 1.24B'],
                  semanticLabel: 'Running total of tokens',
                ),
              ),
              StatCard(
                child: BarList(
                  items: [
                    BarListItem(
                      leading: avatar('Butler', 1, size: AvatarSize.sm),
                      name: 'Butler',
                      value: r'$4.20',
                      fraction: 0.8,
                    ),
                    const BarListItem(
                      leading: BarListMark('CO'),
                      name: 'Claude Opus',
                      value: '82M',
                      fraction: 0.35,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
      (
        'Buttons',
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(onPressed: () {}, child: const Text('Primary')),
            FilledButton.icon(
              onPressed: () {},
              icon: const Icon(LucideIcons.check, size: 18),
              label: const Text('Confirm'),
            ),
            FilledButton.tonal(
              onPressed: () {},
              child: const Text('Secondary'),
            ),
            FilledButton(
              style: dangerButtonStyle(context),
              onPressed: () {},
              child: const Text('Delete'),
            ),
            OutlinedButton(onPressed: () {}, child: const Text('Ghost')),
            OutlinedButton.icon(
              onPressed: () {},
              icon: const Icon(LucideIcons.share, size: 18),
              label: const Text('Share'),
            ),
            TextButton(onPressed: () {}, child: const Text('Text action')),
            const FilledButton(onPressed: null, child: Text('Disabled')),
          ],
        ),
      ),
      (
        'Progress',
        PircMotionScope(
          preference: PircMotionPreference.reduced,
          child: Row(
            spacing: 16,
            children: [
              for (final size in PircProgressSize.values)
                PircProgress(size: size, semanticLabel: 'Loading ${size.name}'),
            ],
          ),
        ),
      ),
      (
        'FormControls',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const TextField(
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'Type here',
                errorText: 'Required',
              ),
            ),
            Material(
              color: Colors.transparent,
              child: ListTile(
                title: const Text('List row'),
                subtitle: const Text('Supporting text'),
                leading: const Icon(LucideIcons.user),
                onTap: () {},
              ),
            ),
            Row(
              spacing: 12,
              children: [
                Checkbox(value: true, onChanged: (_) {}),
                const Checkbox(value: true, onChanged: null),
                RadioGroup<String>(
                  groupValue: 'a',
                  onChanged: (_) {},
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Radio<String>(value: 'a'),
                      Radio<String>(value: 'b'),
                    ],
                  ),
                ),
                const Expanded(child: Slider(value: 0.4, onChanged: null)),
              ],
            ),
            PircExpansionTile(
              key: const ValueKey('gallery-expansion'),
              title: const Text('Details'),
              children: const [Text('Expanded detail')],
            ),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Off')),
                ButtonSegment(value: true, label: Text('On')),
              ],
              selected: const {true},
              onSelectionChanged: (_) {},
            ),
            DefaultTabController(
              length: 2,
              child: TabBar(
                tabs: const [
                  Tab(text: 'Tab one'),
                  Tab(text: 'Tab two'),
                ],
              ),
            ),
          ],
        ),
      ),
      (
        'PircSelectField',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            PircSelectField<String>(
              label: 'Repeat',
              value: 'weekly',
              options: const [
                PircSelectOption(value: 'none', label: 'Does not repeat'),
                PircSelectOption(value: 'weekly', label: 'Every week'),
              ],
              onChanged: (_) {},
            ),
            PircSelectField<String>(
              hint: 'Pick a host',
              value: null,
              options: const [
                PircSelectOption(value: 'node-a', label: 'node-a'),
                PircSelectOption(
                  value: 'node-b',
                  label: 'node-b',
                  enabled: false,
                ),
              ],
              onChanged: (_) {},
            ),
            PircSelectFormField<String>(
              label: 'Host',
              hint: 'Pick a host',
              isRequired: true,
              requiredHint: 'Required field',
              requiredMessage: 'Choose a host',
              options: const [
                PircSelectOption(value: 'node-a', label: 'node-a'),
                PircSelectOption(value: 'node-b', label: 'node-b'),
              ],
              onChanged: (_) {},
            ),
            Row(
              spacing: 12,
              children: [
                PircSelectField<String>(
                  variant: PircSelectFieldVariant.settings,
                  hint: 'Choose',
                  value: 'Weekly digest',
                  options: const [
                    PircSelectOption(
                      value: 'Weekly digest',
                      label: 'Weekly digest',
                    ),
                    PircSelectOption(value: 'Instant', label: 'Instant'),
                  ],
                  onChanged: (_) {},
                ),
                PircSelectField<String>(
                  variant: PircSelectFieldVariant.pill,
                  hint: 'Rate',
                  value: '1x',
                  options: const [
                    PircSelectOption(value: '1x', label: '1x'),
                    PircSelectOption(value: '2x', label: '2x'),
                  ],
                  onChanged: (_) {},
                ),
              ],
            ),
          ],
        ),
      ),
      (
        'PircOptionRow',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 2,
          children: [
            PircOptionRow(
              label: 'Selected option',
              subtitle: 'Current value',
              icon: LucideIcons.palette,
              selected: true,
              selectionGroup: true,
              onTap: () {},
            ),
            PircOptionRow(
              label: 'Another option',
              icon: LucideIcons.calendar,
              selectionGroup: true,
              onTap: () {},
            ),
            const PircMenuDivider(),
            PircOptionRow(
              label: 'Remove',
              icon: LucideIcons.trash2,
              danger: true,
              onTap: () {},
            ),
            const PircOptionRow(label: 'Disabled', enabled: false),
            PircOptionRow(
              label:
                  'A long option label that wraps on narrow widths without pushing the check mark out',
              subtitle:
                  'Supporting text wraps as well and stays readable at large text sizes',
              selected: true,
              selectionGroup: true,
              onTap: () {},
            ),
          ],
        ),
      ),
      (
        'PircActionMenu',
        Row(
          spacing: 12,
          children: [
            PircActionMenu<String>(
              tooltip: 'More actions',
              icon: LucideIcons.ellipsis,
              items: const [
                PircSelectOption(
                  value: 'copy',
                  label: 'Copy',
                  icon: LucideIcons.copy,
                ),
                PircSelectOption(
                  value: 'remove',
                  label: 'Remove',
                  icon: LucideIcons.trash2,
                  danger: true,
                  dividerBefore: true,
                ),
              ],
              onSelected: (_) {},
            ),
            PircActionMenu<String>(
              tooltip: 'Add',
              icon: LucideIcons.plus,
              items: const [
                PircSelectOption(value: 'event', label: 'New event'),
                PircSelectOption(value: 'task', label: 'New task'),
              ],
              onSelected: (_) {},
            ),
            PircActionMenu<String>(
              tooltip: 'Playback speed',
              items: const [
                PircSelectOption(value: '1x', label: '1x'),
                PircSelectOption(value: '2x', label: '2x'),
              ],
              onSelected: (_) {},
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text('1x'),
              ),
            ),
          ],
        ),
      ),
      (
        'PircSelectSheet',
        SizedBox(
          height: 310,
          child: PircSelectSheet<String>(
            title: 'Pick a model',
            options: const [
              PircSelectOption(
                value: 'sonnet',
                label: 'Claude Sonnet',
                subtitle: 'Anthropic',
              ),
              PircSelectOption(
                value: 'gpt',
                label: 'GPT-5',
                subtitle: 'OpenAI',
              ),
              PircSelectOption(
                value: 'qwen',
                label: 'qwen3 (Home-NAS)',
                subtitle: 'Ollama',
                enabled: false,
              ),
            ],
            value: 'sonnet',
            onSelected: (_) {},
            onCancel: () {},
            closeLabel: 'Close',
          ),
        ),
      ),
      (
        'PircInlineNotice',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            PircInlineNotice(
              text: 'The file could not be shared. Choose Share again.',
              actionLabel: 'Try again',
              onAction: () {},
            ),
            PircInlineNotice(
              text:
                  'Not sure this reached the Gateway. Check the current state; '
                  'nothing was sent again.',
              tone: PircInlineNoticeTone.warning,
              actionLabel: 'Check status',
              onAction: () {},
            ),
            PircInlineNotice(
              text: 'The latest values are shown.',
              tone: PircInlineNoticeTone.info,
            ),
          ],
        ),
      ),
    ];
  }
}
