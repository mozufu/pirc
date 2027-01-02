import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../diagnostics/shown_error.dart';
import '../chatgpt_plan.dart';
import '../known_text.dart';
import '../connection/data.dart';
import '../work/composer/model_sheet.dart';
import '../work/work_data.dart';
import 'any_color.dart';
import 'chat_data.dart';
import 'pot_avatar_adapter.dart';
import 'pot_draft.dart';
import 'pot_image_editor.dart';
import 'pot_look.dart';
import 'pot_look_editor.dart';

/// The four sections of a pot (E7–E10), each editing a [PotDraft]: the
/// New pot steps show one at a time, the pot's settings (E24) all on one
/// page.

/// The pot's name in sentences, or "this pot" before it has one.
String potNameOrThis(AppLocalizations l10n, PotDraft draft) =>
    draft.name.trim().isEmpty ? l10n.potThisPot : draft.name.trim();

String templateText(AppLocalizations l10n, PersonalityTemplate template) =>
    switch (template) {
      PersonalityTemplate.rigorous => l10n.potTemplateRigorousText,
      PersonalityTemplate.concise => l10n.potTemplateConciseText,
      PersonalityTemplate.friendly => l10n.potTemplateFriendlyText,
      PersonalityTemplate.custom => '',
    };

/// The localized template texts, for [PotDraft.fromPot].
Map<PersonalityTemplate, String> templateTexts(AppLocalizations l10n) => {
  for (final template in PersonalityTemplate.values)
    if (template != PersonalityTemplate.custom)
      template: templateText(l10n, template),
};

String _templateLabel(AppLocalizations l10n, PersonalityTemplate template) =>
    switch (template) {
      PersonalityTemplate.rigorous => l10n.potTemplateRigorous,
      PersonalityTemplate.concise => l10n.potTemplateConcise,
      PersonalityTemplate.friendly => l10n.potTemplateFriendly,
      PersonalityTemplate.custom => l10n.potTemplateCustom,
    };

String _previewLine(AppLocalizations l10n, PersonalityTemplate template) =>
    switch (template) {
      PersonalityTemplate.rigorous => l10n.potPreviewRigorous,
      PersonalityTemplate.concise => l10n.potPreviewConcise,
      PersonalityTemplate.friendly => l10n.potPreviewFriendly,
      PersonalityTemplate.custom => l10n.potPreviewCustom,
    };

String reachLabel(AppLocalizations l10n, String reach) => switch (reach) {
  'observe' => l10n.potReachObserve,
  'work' => l10n.potReachWork,
  _ => l10n.potReachAnswer,
};

/// The names of the providers the Gateway knows: its presets and accounts,
/// and Claude Code.
const _providerNames = {
  'anthropic': 'Anthropic',
  'cerebras': 'Cerebras',
  'claude-code': 'Claude Code',
  'cloudflare-ai-gateway': 'Cloudflare AI Gateway',
  'cloudflare-workers-ai': 'Cloudflare Workers AI',
  'deepseek': 'DeepSeek',
  'fireworks': 'Fireworks',
  'github-copilot': 'GitHub Copilot',
  'groq': 'Groq',
  'huggingface': 'Hugging Face',
  'kimi-coding': 'Kimi Coding',
  'lmstudio': 'LM Studio',
  'minimax': 'MiniMax',
  'minimax-cn': 'MiniMax (China)',
  'moonshotai': 'Moonshot AI',
  'moonshotai-cn': 'Moonshot AI (China)',
  'ollama': 'Ollama',
  'openai': 'OpenAI',
  'opencode': 'OpenCode Zen',
  'opencode-go': 'OpenCode Go',
  'openrouter': 'OpenRouter',
  'vercel-ai-gateway': 'Vercel AI Gateway',
  'xai': 'xAI',
  'xiaomi': 'Xiaomi MiMo',
  'xiaomi-token-plan-ams': 'Xiaomi MiMo Token Plan (Amsterdam)',
  'xiaomi-token-plan-cn': 'Xiaomi MiMo Token Plan (China)',
  'xiaomi-token-plan-sgp': 'Xiaomi MiMo Token Plan (Singapore)',
  'zai': 'Z.ai Coding Plan',
};

/// "Anthropic": a provider ID as a name. A subscription account goes by the
/// name of its provider, and a provider the user named keeps that name.
String providerLabel(AppLocalizations l10n, String id) {
  final name = id.startsWith('oauth:') ? id.substring('oauth:'.length) : id;
  if (name == 'openai-codex') return l10n.providerChatGptPlan;
  return _providerNames[name] ?? name;
}

/// "OpenAI Responses": how a provider is spoken to, as a name.
String providerApiLabel(String api) => switch (api) {
  'anthropic-messages' => 'Anthropic Messages',
  'openai-chat' || 'openai-completions' => 'OpenAI Chat Completions',
  'openai-responses' || 'openai-codex-responses' => 'OpenAI Responses',
  _ => api,
};

/// "Anthropic · Claude Sonnet".
String modelLabel(
  AppLocalizations l10n,
  List<ModelInfo> models,
  String provider,
  String model,
) {
  final info = currentModel(models, provider, model);
  return '${providerLabel(l10n, provider)} · ${info?.name ?? model}';
}

TextStyle? formFieldStyle(BuildContext context, {double? size}) => Theme.of(
  context,
).textTheme.bodyMedium?.copyWith(fontSize: size ?? PircType.row.size);

/// The field of a grouped row, without a box of its own: the row is its shape
/// and the caret its sign of focus. Every border is named, since the theme
/// fills in the ones left null.
InputDecoration plainField(BuildContext context, String hint) {
  final colors = PircColorTokens.of(context);
  return InputDecoration.collapsed(
    hintText: hint,
    hintStyle: TextStyle(color: colors['text.faint']),
  ).copyWith(
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
  );
}

/// `e-in`: a one-line field row (52 high) with an optional 72 label.
class FormInputRow extends StatelessWidget {
  const FormInputRow({super.key, this.label, required this.field, this.suffix});

  final String? label;
  final Widget field;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final muted = TextStyle(
      fontSize: PircType.bodySmall.size,
      color: colors['text.muted'],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          spacing: 12,
          children: [
            if (label != null)
              SizedBox(width: 72, child: Text(label!, style: muted)),
            Expanded(child: field),
            if (suffix != null) Text(suffix!, style: muted),
          ],
        ),
      ),
    );
  }
}

/// `e-ta`: a multi-line field, at least 96 high.
class _TextArea extends StatelessWidget {
  const _TextArea({
    required this.fieldKey,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 96),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: TextField(
        contextMenuBuilder: pircTextMenu,
        key: fieldKey,
        controller: controller,
        onChanged: onChanged,
        minLines: 2,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        style: formFieldStyle(
          context,
        )?.copyWith(height: 23 / PircType.row.size),
        decoration: plainField(context, hint),
      ),
    ),
  );
}

/// The "＋ Add …" row of this form, for the settings pages that list entries
/// in the same way.
class FormAddRow extends StatelessWidget {
  const FormAddRow({required this.label, required this.onTap, super.key});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _AddRow(label: label, onTap: onTap);
}

/// "＋ Add …" in a group (`accent.pressed`).
class _AddRow extends StatelessWidget {
  const _AddRow({required this.label, required this.onTap, super.key});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = PircColorTokens.of(context)['accent.pressed'];
    return GroupedRow(
      onTap: onTap,
      enabled: onTap != null,
      titleWidget: Row(
        spacing: 6,
        children: [
          Icon(LucideIcons.plus, size: 18, color: color),
          Flexible(
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _chevron(BuildContext context) => Icon(
  LucideIcons.chevronRight,
  size: 16,
  color: PircColorTokens.of(context)['text.faint'],
);

/// Keeps [controller] equal to [value] when the draft changes elsewhere.
void _sync(TextEditingController controller, String value) {
  if (controller.text != value) controller.text = value;
}

String _issueText(AppLocalizations l10n, PotIssue issue) => switch (issue) {
  PotIssue.nameMissing => l10n.potNameMissing,
  PotIssue.nameTooLong => l10n.potTooLong(40),
  PotIssue.personalityTooLong => l10n.potTooLong(8000),
  PotIssue.introTooLong => l10n.potTooLong(200),
  PotIssue.descriptionTooLong => l10n.potTooLong(8000),
  PotIssue.moneyInvalid || PotIssue.tokensInvalid => l10n.potBudgetInvalid,
  PotIssue.outboundInvalid => l10n.potOutboundInvalid,
  PotIssue.noModel => l10n.potNoModels,
};

List<Widget> _errors(
  AppLocalizations l10n,
  Set<PotIssue> issues,
  List<PotIssue> these,
) => [
  for (final issue in these)
    if (issues.contains(issue))
      GroupNote(
        _issueText(l10n, issue),
        error: true,
        key: ValueKey('issue-${issue.name}'),
      ),
];

Future<T?> _sheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  EdgeInsetsGeometry? contentPadding,
}) => showPircSheet<T>(
  context,
  title: title,
  maxHeightRatio: 0.8,
  contentPadding: contentPadding,
  builder: builder,
);

/// A sheet that picks one model: a grouped card with the [leading] choices
/// and a radio row for each of [models], then what [trailing] builds. The
/// row of [current] is marked, and none when it is not among them.
Future<T?> showModelChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required String keyPrefix,
  required List<ModelInfo> models,
  required PotModelChoice? current,
  required void Function(BuildContext context, ModelInfo model) onPicked,
  List<Widget> Function(BuildContext context)? leading,
  List<Widget> Function(BuildContext context)? trailing,
}) => showPircSheet<T>(
  context,
  title: title,
  grouped: true,
  maxHeightRatio: 0.85,
  contentPadding: const EdgeInsets.only(
    top: PircSpacing.stackSm,
    bottom: PircSpacing.stackLg,
  ),
  builder: (context) {
    final l10n = AppLocalizations.of(context);
    final rows = [
      ...?leading?.call(context),
      for (final model in models)
        RadioRow(
          key: ValueKey('$keyPrefix-${model.provider}-${model.id}'),
          title: model.name,
          subtitle: providerLabel(l10n, model.provider),
          selected:
              current?.provider == model.provider && current?.model == model.id,
          onTap: () => onPicked(context, model),
        ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rows.isNotEmpty) GroupedList(children: rows),
        ...?trailing?.call(context),
      ],
    );
  },
);

// ① Look and personality (E7).

/// Step ①: the pot's appearance, the name and
/// the personality with its templates and speech preview.
class PotLookForm extends ConsumerStatefulWidget {
  const PotLookForm({
    super.key,
    required this.draft,
    required this.onChanged,
    this.issues = const {},
    this.potId,
    this.onLookConflict,
  });

  final PotDraft draft;
  final ValueChanged<PotDraft> onChanged;
  final Set<PotIssue> issues;

  /// The existing pot being edited; null for a new pot, which has no
  /// avatar endpoint yet.
  final String? potId;

  /// A remote refresh changed the look while the editor held a local copy.
  final VoidCallback? onLookConflict;

  @override
  ConsumerState<PotLookForm> createState() => _PotLookFormState();
}

class _PotLookFormState extends ConsumerState<PotLookForm> {
  late final _name = TextEditingController(text: widget.draft.name);
  late final _personality = TextEditingController(
    text: widget.draft.personality,
  );
  PotDraft get _draft => widget.draft;
  bool _editing = false;

  Future<PotLook?> _editImage(BuildContext context, PotLook look) async {
    if (!mounted || !ref.read(potAppearanceEnabledProvider)) return null;
    final api = ref.read(apiProvider);
    if (api == null) return null;
    var original = look.edit?.original;
    final saved = look.image;
    if (original == null && saved != null) {
      try {
        original = Uint8List.fromList(
          await ImagesApi(api).read(saved.original),
        );
      } on Object {
        if (!context.mounted) return null;
        final l10n = AppLocalizations.of(context);
        final replace = await showPircSheet<bool>(
          context,
          grouped: true,
          titleBuilder: (_) => l10n.pictureNotRead,
          builder: (context) => GroupedList(
            children: [
              GroupedRow(
                title: l10n.potAvatarChoose,
                onTap: () => Navigator.pop(context, true),
              ),
              GroupedRow(
                title: l10n.cancel,
                onTap: () => Navigator.pop(context, false),
              ),
            ],
          ),
        );
        if (replace != true) return null;
      }
    }
    if (!mounted || !context.mounted || ref.read(apiProvider) != api) {
      return null;
    }
    final edit = await editPotImage(
      context,
      original: original,
      initial: original == null ? null : look.edit?.composition ?? saved,
    );
    if (edit == null) return null;
    return look.copyWith(
      kind: PotAppearance.imageKind,
      image: edit.composition,
      edit: edit,
    );
  }

  Future<void> _editLook(PotLook initial, ImageProvider? savedPicture) async {
    if (_editing) return;
    _editing = true;
    final potId = widget.potId;
    final api = ref.read(apiProvider);
    try {
      final result = await editPotLook(
        context,
        initial: initial,
        name: potNameOrThis(AppLocalizations.of(context), _draft),
        editImage: _editImage,
        picture: (look) => look.edit == null
            ? savedPicture
            : MemoryImage(look.edit!.thumbnail),
        customColors: ref.read(customColorsEnabledProvider),
      );
      if (mounted &&
          result != null &&
          widget.potId == potId &&
          ref.read(apiProvider) == api &&
          ref.read(potAppearanceEnabledProvider)) {
        if (initial.appearance != _draft.look?.appearance) {
          if (initial.appearance == result.appearance &&
              initial.edit == result.edit) {
            return;
          }
          widget.onLookConflict?.call();
        }
        widget.onChanged(_draft.copyWith(look: result));
      }
    } finally {
      _editing = false;
    }
  }

  @override
  void didUpdateWidget(PotLookForm old) {
    super.didUpdateWidget(old);
    _sync(_name, widget.draft.name);
    _sync(_personality, widget.draft.personality);
  }

  @override
  void dispose() {
    _name.dispose();
    _personality.dispose();
    super.dispose();
  }

  void _template(PersonalityTemplate template) {
    final text = templateText(AppLocalizations.of(context), template);
    _personality.text = text;
    widget.onChanged(_draft.copyWith(template: template, personality: text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(potAppearanceEnabledProvider) ? _draft.look : null;
    final answers = _draft.answerLength ?? PotAnswerLength.short;
    final savedPicture = look == null
        ? null
        : watchAvatarImage(ref, look.image?.thumbnail);
    final picture = look == null
        ? avatarPicture(ref, _draft.avatarImage, _draft.avatarBytes)
        : look.edit == null
        ? savedPicture
        : MemoryImage(look.edit!.thumbnail);
    final potId = widget.potId;
    final avatar = PotAvatarView(
      potId: potId ?? '',
      name: _draft.name,
      avatarColor: _draft.avatarColor,
      appearance: look?.appearance,
      surface: PotSurface.profile,
      size: AvatarSize.lg,
      image: picture,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 8),
          child: Center(
            child: potId == null
                ? avatar
                : PircPaneAnchor(
                    potId: potId,
                    role: PircPaneAnchorRole.appearance,
                    child: avatar,
                  ),
          ),
        ),
        if (look != null)
          GroupedList(
            children: [
              GroupedRow(
                key: const ValueKey('pot-edit-look'),
                title: l10n.appearance,
                trailing: _chevron(context),
                onTap: () => _editLook(look, savedPicture),
              ),
            ],
          )
        else
          AvatarPicker(
            name: _draft.name,
            color: (given: _draft.avatarColor, own: null),
            image: _draft.avatarImage,
            bytes: _draft.avatarBytes,
            note: l10n.potAvatarNote,
            palette: potCreaturePalette,
            onColor: (color) =>
                widget.onChanged(_draft.copyWith(avatarColor: color.given)),
            onPicture: (id, bytes) => widget.onChanged(
              _draft.copyWith(avatarImage: id, avatarBytes: bytes),
            ),
          ),
        GroupLabel(l10n.potGroupBasic),
        GroupedList(
          children: [
            FormInputRow(
              label: l10n.potName,
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('pot-name'),
                controller: _name,
                onChanged: (value) =>
                    widget.onChanged(_draft.copyWith(name: value)),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, l10n.potNameHint),
                textInputAction: TextInputAction.next,
              ),
            ),
          ],
        ),
        ..._errors(l10n, widget.issues, const [
          PotIssue.nameMissing,
          PotIssue.nameTooLong,
        ]),
        GroupLabel(l10n.potGroupPersonality),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final template in PersonalityTemplate.values)
                PillChip(
                  key: ValueKey('template-${template.name}'),
                  label: _templateLabel(l10n, template),
                  selected: _draft.template == template,
                  onTap: () => _template(template),
                ),
            ],
          ),
        ),
        GroupedList(
          children: [
            _TextArea(
              fieldKey: const ValueKey('pot-personality'),
              controller: _personality,
              hint: l10n.potPersonalityHint,
              onChanged: (value) =>
                  widget.onChanged(_draft.copyWith(personality: value)),
            ),
          ],
        ),
        ..._errors(l10n, widget.issues, const [PotIssue.personalityTooLong]),
        GroupNote(l10n.potPersonalityNote),
        if (ref.watch(potAnswerLengthEnabledProvider)) ...[
          GroupLabel(l10n.potGroupAnswers),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (length, label) in [
                  (PotAnswerLength.short, l10n.potAnswersShort),
                  (PotAnswerLength.normal, l10n.potAnswersNormal),
                  (PotAnswerLength.detailed, l10n.potAnswersDetailed),
                ])
                  PillChip(
                    key: ValueKey('answers-${length.name}'),
                    label: label,
                    selected: answers == length,
                    onTap: () =>
                        widget.onChanged(_draft.copyWith(answerLength: length)),
                  ),
              ],
            ),
          ),
          GroupNote(switch (answers) {
            PotAnswerLength.short => l10n.potAnswersShortNote,
            PotAnswerLength.normal => l10n.potAnswersNormalNote,
            PotAnswerLength.detailed => l10n.potAnswersDetailedNote,
          }),
        ],
        GroupLabel(l10n.potGroupPreview),
        _Preview(
          avatar: PotAvatarView(
            potId: potId ?? '',
            name: _draft.name,
            avatarColor: _draft.avatarColor,
            appearance: look?.appearance,
            surface: PotSurface.profile,
            size: AvatarSize.sm,
            image: picture,
            excludeSemantics: true,
          ),
          text: _previewLine(l10n, _draft.template),
          note: l10n.potPreviewNote,
        ),
      ],
    );
  }
}

/// The picture to show for an avatar being edited: the picked [bytes]
/// (not shown by the Gateway yet), else the uploaded [image].
ImageProvider? avatarPicture(WidgetRef ref, String? image, Uint8List? bytes) =>
    bytes != null ? MemoryImage(bytes) : watchAvatarImage(ref, image);

/// `e-swatches` and its note: [leading] swatches (a group's "members'
/// faces"), the five colours, a multicoloured one for any other (a Gateway
/// with `features.customColors`) and the upload swatch, which picks a
/// picture, opens the picture editor on it and uploads the 512 × 512 result
/// (`POST /api/images`), or offers to remove the one there is. The note line
/// shows [note], the upload's progress or its error. New group, a group's
/// info, the user's profile and the pots of an older Gateway use it.
class AvatarPicker extends ConsumerStatefulWidget {
  const AvatarPicker({
    super.key,
    required this.name,
    required this.color,
    required this.image,
    required this.bytes,
    required this.note,
    required this.onColor,
    required this.onPicture,
    this.leading = const [],
    this.palette,
  });

  /// Whose letter the preview of a free colour shows.
  final String name;

  /// The chosen colour, or null for none.
  final AvatarColor? color;

  /// The uploaded picture's ID.
  final String? image;

  /// The picked picture's bytes (shown at once).
  final Uint8List? bytes;
  final String note;
  final ValueChanged<AvatarColor> onColor;

  /// The uploaded picture's ID and bytes, or nulls when it is removed.
  final void Function(String? id, Uint8List? bytes) onPicture;
  final List<Widget> leading;

  /// Optional five-colour override for the pot form's creature swatches
  /// (indexed by `color - 1`); null keeps the ordinary avatar colours.
  final List<Color>? palette;

  @override
  ConsumerState<AvatarPicker> createState() => _AvatarPickerState();
}

class _AvatarPickerState extends ConsumerState<AvatarPicker> {
  bool _uploading = false;
  ShownError? _uploadError;

  Future<void> _pickColor(List<Color> given) async {
    final color = widget.color;
    final picked = await pickAnyColor(
      context,
      initial: parsePircColor(color?.own) ?? given[(color?.given ?? 1) - 1],
      given: given,
      preview: (context, color) => Avatar(
        name: widget.name,
        customColor: color,
        size: AvatarSize.lg,
        ring: PircColorTokens.of(context)['surface.layer'],
      ),
    );
    if (picked != null && mounted) widget.onColor(picked);
  }

  Future<void> _pickPicture() async {
    final l10n = AppLocalizations.of(context);
    if (widget.image != null) {
      final remove = await showPircSheet<bool>(
        context,
        showCloseButton: false,
        contentPadding: const EdgeInsets.all(PircSpacing.stackSm),
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PircOptionRow(
              icon: LucideIcons.image,
              label: l10n.potAvatarChoose,
              onTap: () => Navigator.pop(context, false),
            ),
            PircOptionRow(
              icon: LucideIcons.trash2,
              label: l10n.potAvatarRemove,
              onTap: () => Navigator.pop(context, true),
            ),
          ],
        ),
      );
      if (remove == null || !mounted) return;
      if (remove) {
        widget.onPicture(null, null);
        return;
      }
    }
    final bytes = await ref.read(avatarPicturePickerProvider)(context);
    final api = ref.read(apiProvider);
    if (bytes == null || api == null || !mounted) return;
    setState(() {
      _uploading = true;
      _uploadError = null;
    });
    try {
      final id = await ImagesApi(api).upload(bytes, contentType: 'image/png');
      if (!mounted) return;
      widget.onPicture(id, bytes);
      setState(() => _uploading = false);
    } on PircException catch (error) {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadError = ShownError.of(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final picture = avatarPicture(ref, widget.image, widget.bytes);
    final own = parsePircColor(widget.color?.own);
    Color swatchColor(int color) {
      final palette = widget.palette;
      final index = color - 1;
      if (palette != null && index >= 0 && index < palette.length) {
        return palette[index];
      }
      return colors[avatarColorToken(color)];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: l10n.potAvatarColors,
          container: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                ...widget.leading,
                for (var color = 1; color <= 5; color++)
                  AvatarSwatch(
                    key: ValueKey('swatch-$color'),
                    color: swatchColor(color),
                    selected: own == null && widget.color?.given == color,
                    label: l10n.potAvatarColor(color),
                    onTap: () => widget.onColor((given: color, own: null)),
                    showCheck: widget.palette != null,
                  ),
                if (ref.watch(customColorsEnabledProvider) || own != null)
                  AvatarSwatch(
                    key: const ValueKey('swatch-any'),
                    color: Colors.transparent,
                    selected: own != null,
                    label: l10n.customColor,
                    onTap: () => _pickColor([
                      for (var color = 1; color <= 5; color++)
                        swatchColor(color),
                    ]),
                    child: AnyColorFace(color: own),
                  ),
                _UploadSwatch(
                  picture: picture,
                  uploading: _uploading,
                  label: _uploading
                      ? l10n.potAvatarUploading
                      : l10n.potAvatarUpload,
                  onTap: _uploading ? null : _pickPicture,
                ),
              ],
            ),
          ),
        ),
        GroupNote(
          _uploading
              ? l10n.potAvatarUploading
              : _uploadError?.text ?? widget.note,
          reference: _uploading
              ? null
              : requestReference(context, _uploadError?.requestId),
          error: _uploadError != null && !_uploading,
          textAlign: TextAlign.center,
          padding: const EdgeInsets.fromLTRB(32, 4, 32, 0),
        ),
      ],
    );
  }
}

/// `e-sw`: a 32 colour circle; the chosen one has a 2 gap and a 2 ink
/// ring, and a check mark with contrast against the swatch colour.
class AvatarSwatch extends StatelessWidget {
  const AvatarSwatch({
    super.key,
    required this.color,
    required this.selected,
    required this.label,
    required this.onTap,
    this.image,
    this.child,
    this.showCheck = false,
  });

  final Color color;
  final bool selected;
  final String label;
  final VoidCallback? onTap;
  final ImageProvider? image;
  final Widget? child;

  /// Show the selected check mark on a plain colour swatch; the pot form
  /// enables it with its creature palette.
  final bool showCheck;

  static Color _checkColor(Color background) {
    final luminance =
        0.299 * background.r + 0.587 * background.g + 0.114 * background.b;
    return luminance < PircPot.eyeLuminanceThreshold
        ? PircPot.eyeLight
        : PircPot.eyeDark;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final check = showCheck && selected && image == null && child == null
        ? Icon(LucideIcons.check, size: 16, color: _checkColor(color))
        : child;
    return PircPressable(
      onTap: onTap,
      shape: PircPressableShape.circle,
      selected: selected,
      semanticLabel: label,
      inMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      child: Center(
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            image: image == null
                ? null
                : DecorationImage(image: image!, fit: BoxFit.cover),
            boxShadow: selected
                ? [
                    BoxShadow(color: colors['text.primary'], spreadRadius: 4),
                    BoxShadow(
                      color: colors['surface.grouped'],
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: check,
        ),
      ),
    );
  }
}

class _UploadSwatch extends StatelessWidget {
  const _UploadSwatch({
    required this.picture,
    required this.uploading,
    required this.label,
    required this.onTap,
  });

  final ImageProvider? picture;
  final bool uploading;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return AvatarSwatch(
      key: const ValueKey('swatch-upload'),
      color: colors['surface.layer'],
      selected: picture != null,
      label: label,
      image: picture,
      onTap: onTap,
      child: uploading
          ? const PircProgress(size: PircProgressSize.inline)
          : picture == null
          ? Icon(LucideIcons.image, size: 16, color: colors['text.secondary'])
          : null,
    );
  }
}

/// `e-preview`: the pot's avatar and one sample bubble.
class _Preview extends StatelessWidget {
  const _Preview({
    required this.avatar,
    required this.text,
    required this.note,
  });

  final Widget avatar;
  final String text;
  final String note;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 8,
        children: [
          avatar,
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
              decoration: BoxDecoration(
                color: colors['surface.subtle'],
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                  bottomLeft: Radius.circular(6),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: style),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      note,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ② Work (E8).

/// Step ②: the intro, the work description and the responsibilities
/// (add, edit, reorder, remove).
class PotWorkForm extends StatefulWidget {
  const PotWorkForm({
    super.key,
    required this.draft,
    required this.onChanged,
    this.issues = const {},
  });

  final PotDraft draft;
  final ValueChanged<PotDraft> onChanged;
  final Set<PotIssue> issues;

  @override
  State<PotWorkForm> createState() => _PotWorkFormState();
}

class _PotWorkFormState extends State<PotWorkForm> {
  late final _intro = TextEditingController(text: widget.draft.intro);
  late final _description = TextEditingController(
    text: widget.draft.description,
  );

  @override
  void didUpdateWidget(PotWorkForm old) {
    super.didUpdateWidget(old);
    _sync(_intro, widget.draft.intro);
    _sync(_description, widget.draft.description);
  }

  @override
  void dispose() {
    _intro.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _edit(int? index) async {
    final l10n = AppLocalizations.of(context);
    final list = widget.draft.responsibilities;
    final result = await _sheet<_ResponsibilityAction>(
      context,
      title: index == null
          ? l10n.potResponsibilityNew
          : l10n.potResponsibilityEdit,
      builder: (context) => _ResponsibilitySheet(
        initial: index == null ? null : list[index],
        canMoveUp: index != null && index > 0,
        canMoveDown: index != null && index < list.length - 1,
      ),
    );
    if (result == null || !mounted) return;
    final next = [...widget.draft.responsibilities];
    switch (result) {
      case _Save(:final responsibility):
        if (index == null) {
          next.add(responsibility);
        } else {
          next[index] = responsibility;
        }
      case _Remove():
        next.removeAt(index!);
      case _Move(:final by):
        final item = next.removeAt(index!);
        next.insert(index + by, item);
    }
    widget.onChanged(widget.draft.copyWith(responsibilities: next));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = widget.draft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.potGroupIntro),
        GroupedList(
          children: [
            FormInputRow(
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('pot-intro'),
                controller: _intro,
                onChanged: (value) =>
                    widget.onChanged(widget.draft.copyWith(intro: value)),
                minLines: 1,
                maxLines: 3,
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, l10n.potIntroHint),
              ),
            ),
          ],
        ),
        ..._errors(l10n, widget.issues, const [PotIssue.introTooLong]),
        GroupNote(l10n.potIntroNote),
        GroupLabel(l10n.potGroupDescription),
        GroupedList(
          children: [
            _TextArea(
              fieldKey: const ValueKey('pot-description'),
              controller: _description,
              hint: l10n.potDescriptionHint,
              onChanged: (value) =>
                  widget.onChanged(widget.draft.copyWith(description: value)),
            ),
          ],
        ),
        ..._errors(l10n, widget.issues, const [PotIssue.descriptionTooLong]),
        GroupNote(l10n.potDescriptionNote),
        GroupLabel(l10n.potGroupResponsibilities),
        GroupedList(
          children: [
            for (final (i, item) in draft.responsibilities.indexed)
              GroupedRow(
                key: ValueKey('responsibility-$i'),
                title: item.title,
                subtitle: item.detail,
                onTap: () => _edit(i),
              ),
            _AddRow(
              key: const ValueKey('add-responsibility'),
              label: l10n.potAddResponsibility,
              onTap: () => _edit(null),
            ),
          ],
        ),
      ],
    );
  }
}

sealed class _ResponsibilityAction {
  const _ResponsibilityAction();
}

class _Save extends _ResponsibilityAction {
  const _Save(this.responsibility);
  final PotResponsibility responsibility;
}

class _Remove extends _ResponsibilityAction {
  const _Remove();
}

class _Move extends _ResponsibilityAction {
  const _Move(this.by);
  final int by;
}

class _ResponsibilitySheet extends StatefulWidget {
  const _ResponsibilitySheet({
    required this.initial,
    required this.canMoveUp,
    required this.canMoveDown,
  });

  final PotResponsibility? initial;
  final bool canMoveUp;
  final bool canMoveDown;

  @override
  State<_ResponsibilitySheet> createState() => _ResponsibilitySheetState();
}

class _ResponsibilitySheetState extends State<_ResponsibilitySheet> {
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _detail = TextEditingController(text: widget.initial?.detail);

  @override
  void dispose() {
    _title.dispose();
    _detail.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String hint) {
    final colors = PircColorTokens.of(context);
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: colors['fill.hover'],
      counterText: '',
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PircRadius.md),
        borderSide: BorderSide.none,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = potTextLength(_title.text);
    final valid =
        title >= 1 && title <= 200 && potTextLength(_detail.text) <= 2000;
    final editing = widget.initial != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              contextMenuBuilder: pircTextMenu,
              key: const ValueKey('responsibility-title'),
              controller: _title,
              autofocus: !editing,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
              decoration: _decoration(l10n.potResponsibilityTitle),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              contextMenuBuilder: pircTextMenu,
              key: const ValueKey('responsibility-detail'),
              controller: _detail,
              maxLength: 2000,
              minLines: 1,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: _decoration(l10n.potResponsibilityDetail),
            ),
          ),
          if (editing)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    style: ghostButtonStyle(context),
                    onPressed: widget.canMoveUp
                        ? () => Navigator.pop(context, const _Move(-1))
                        : null,
                    child: Text(l10n.potMoveUp),
                  ),
                  OutlinedButton(
                    style: ghostButtonStyle(context),
                    onPressed: widget.canMoveDown
                        ? () => Navigator.pop(context, const _Move(1))
                        : null,
                    child: Text(l10n.potMoveDown),
                  ),
                  OutlinedButton(
                    style: ghostButtonStyle(context),
                    onPressed: () => Navigator.pop(context, const _Remove()),
                    child: Text(l10n.potRemove),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: FilledButton(
              key: const ValueKey('responsibility-save'),
              style: inkButtonStyle(context),
              onPressed: valid
                  ? () => Navigator.pop(
                      context,
                      _Save(
                        PotResponsibility(
                          title: _title.text.trim(),
                          detail: _detail.text.trim(),
                        ),
                      ),
                    )
                  : null,
              child: Text(l10n.save),
            ),
          ),
        ],
      ),
    );
  }
}

// ③ What it can do (E9).

/// Step ③: reach; what it observes (not while it only answers); pot DMs;
/// when it may start work, where, how many at once and its budget; how
/// often it reviews itself; and its trust preset (with the outbound
/// allowlist in the pot's settings).
class PotReachForm extends ConsumerStatefulWidget {
  const PotReachForm({
    super.key,
    required this.draft,
    required this.onChanged,
    this.issues = const {},
    this.potId,
    this.allowlist = false,
  });

  final PotDraft draft;
  final ValueChanged<PotDraft> onChanged;
  final Set<PotIssue> issues;

  /// The pot being edited (left out of the DM pickers); null when new.
  final String? potId;

  /// Shows the outbound allowlist editor and Keep browser logins (the pot's
  /// settings, not the new pot flow).
  final bool allowlist;

  @override
  ConsumerState<PotReachForm> createState() => _PotReachFormState();
}

String _dollars(int micros) {
  if (micros <= 0) return '';
  if (micros % 1000000 == 0) return '${micros ~/ 1000000}';
  var text = (micros / 1000000).toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}

int _micros(String text) {
  final value = double.tryParse(text.trim());
  if (value == null || !value.isFinite || value <= 0) return 0;
  return (value * 1000000).round();
}

int _tokens(String text) {
  final value = int.tryParse(text.trim().replaceAll(',', ''));
  return value == null || value <= 0 ? 0 : value;
}

class _PotReachFormState extends ConsumerState<PotReachForm> {
  late final _money = TextEditingController(
    text: _dollars(widget.draft.moneyMicros),
  );
  late final _tokenField = TextEditingController(
    text: widget.draft.tokens > 0 ? '${widget.draft.tokens}' : '',
  );
  final _outbound = TextEditingController();
  String? _outboundError;

  PotDraft get _draft => widget.draft;
  void _set(PotDraft draft) => widget.onChanged(draft);

  /// Turns a budget limit on or off. Turning off the second one is asked
  /// first; Cancel leaves it on.
  Future<void> _setLimit({bool? money, bool? tokens}) async {
    PotDraft apply() => _draft.copyWith(moneyOn: money, tokensOn: tokens);
    if (!apply().noLimits) {
      _set(apply().copyWith(noLimitsConfirmed: false));
      return;
    }
    final confirmed = await showNoLimitsSheet(context, _draft.name.trim());
    if (confirmed && mounted) {
      _set(apply().copyWith(noLimitsConfirmed: true));
    }
  }

  @override
  void didUpdateWidget(PotReachForm old) {
    super.didUpdateWidget(old);
    if (_micros(_money.text) != widget.draft.moneyMicros) {
      _money.text = _dollars(widget.draft.moneyMicros);
    }
    if (_tokens(_tokenField.text) != widget.draft.tokens) {
      _tokenField.text = widget.draft.tokens > 0
          ? '${widget.draft.tokens}'
          : '';
    }
  }

  @override
  void dispose() {
    _money.dispose();
    _tokenField.dispose();
    _outbound.dispose();
    super.dispose();
  }

  /// Adds the typed address, normalized as the Gateway saves it.
  void _addOutbound() {
    final l10n = AppLocalizations.of(context);
    final entry = normalizeOutboundEntry(_outbound.text);
    final list = _draft.outboundAllowlist;
    if (entry == null) {
      setState(() => _outboundError = l10n.potOutboundInvalid);
      return;
    }
    if (!list.contains(entry) && list.length >= maxOutboundEntries) {
      setState(
        () => _outboundError = l10n.potOutboundTooMany(maxOutboundEntries),
      );
      return;
    }
    setState(() => _outboundError = null);
    _outbound.clear();
    if (!list.contains(entry)) {
      _set(
        _draft.copyWith(outboundAllowlist: [...list, entry]..sort(compareUtf8)),
      );
    }
  }

  bool _observes(String kind) => _draft.observe.any((s) => s.kind == kind);

  void _toggleGlobal(String kind, bool on) => _set(
    _draft.copyWith(
      observe: on
          ? [..._draft.observe, ObserveScope(kind: kind)]
          : [
              for (final scope in _draft.observe)
                if (scope.kind != kind) scope,
            ],
    ),
  );

  void _removeScope(ObserveScope removed) => _set(
    _draft.copyWith(
      observe: [
        for (final scope in _draft.observe)
          if (!(scope.kind == removed.kind && scope.ref == removed.ref)) scope,
      ],
    ),
  );

  Future<void> _addScope() async {
    final l10n = AppLocalizations.of(context);
    final workspaces =
        ref.read(workspacesProvider).value ?? const <WorkspaceInfo>[];
    final sessions = ref.read(sessionsProvider).value ?? const <Session>[];
    bool chosen(String kind, String id) =>
        _draft.observe.any((s) => s.kind == kind && s.ref == id);
    final options = <(String, List<(ObserveScope, String, String)>)>[
      (
        l10n.potObserveWorkspaces,
        [
          for (final w in workspaces)
            if (w.kind != 'chat' && !w.standalone && !chosen('workspace', w.id))
              (
                ObserveScope(kind: 'workspace', ref: w.id),
                w.displayName,
                w.hostId,
              ),
        ],
      ),
      (
        l10n.potObserveProjects,
        [
          for (final w in workspaces)
            if (w.kind == 'chat' && !chosen('project', w.id))
              (
                ObserveScope(kind: 'project', ref: w.id),
                w.displayName,
                w.hostId,
              ),
        ],
      ),
      (
        l10n.potObserveSessions,
        [
          for (final s in sessions)
            if (!chosen('session', s.id))
              (
                ObserveScope(kind: 'session', ref: s.id),
                s.name,
                _workspaceName(workspaces, s.workspaceId),
              ),
        ],
      ),
    ];
    final picked = await _sheet<ObserveScope>(
      context,
      title: l10n.potObserveAdd,
      contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (options.every((o) => o.$2.isEmpty))
            GroupNote(l10n.potObserveNothing),
          for (final (title, items) in options)
            if (items.isNotEmpty) ...[
              GroupLabel(title),
              GroupedList(
                children: [
                  for (final (scope, name, sub) in items)
                    GroupedRow(
                      key: ValueKey('observe-${scope.kind}-${scope.ref}'),
                      title: name,
                      subtitle: sub.isEmpty ? null : sub,
                      onTap: () => Navigator.pop(context, scope),
                    ),
                ],
              ),
            ],
        ],
      ),
    );
    if (picked != null && mounted) {
      _set(_draft.copyWith(observe: [..._draft.observe, picked]));
    }
  }

  Future<void> _addLocation() async {
    final l10n = AppLocalizations.of(context);
    final workspaces = [
      for (final w
          in ref.read(workspacesProvider).value ?? const <WorkspaceInfo>[])
        if (!w.standalone &&
            !_draft.workLocations.any((l) => l.workspaceId == w.id))
          w,
    ];
    final picked = await _sheet<WorkspaceInfo>(
      context,
      title: l10n.potWorkLocationAdd,
      contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (workspaces.isEmpty)
            GroupNote(l10n.potWorkLocationsNone)
          else
            GroupedList(
              children: [
                for (final w in workspaces)
                  GroupedRow(
                    key: ValueKey('location-${w.id}'),
                    title: w.displayName,
                    subtitle: w.hostId.isEmpty ? null : w.hostId,
                    onTap: () => Navigator.pop(context, w),
                  ),
              ],
            ),
        ],
      ),
    );
    if (picked != null && mounted) {
      _set(
        _draft.copyWith(
          workLocations: [
            ..._draft.workLocations,
            WorkLocation(workspaceId: picked.id),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final name = potNameOrThis(l10n, _draft);
    final dm = _draft.dm;
    final dmItems = [
      SegmentedItem('all', l10n.potDmAll),
      SegmentedItem('selected', l10n.potDmSelected),
      SegmentedItem('off', l10n.potDmOff),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.potGroupReach),
        Semantics(
          label: l10n.potGroupReach,
          container: true,
          child: GroupedList(
            children: [
              for (final (reach, title, detail) in [
                ('answer', l10n.potReachAnswer, l10n.potReachAnswerDetail),
                ('observe', l10n.potReachObserve, l10n.potReachObserveDetail),
                ('work', l10n.potReachWork, l10n.potReachWorkDetail(name)),
              ])
                RadioRow(
                  key: ValueKey('reach-$reach'),
                  title: title,
                  subtitle: detail,
                  selected: _draft.reach == reach,
                  onTap: () => _set(_draft.withReach(reach)),
                ),
            ],
          ),
        ),
        GroupLabel(l10n.potGroupObserve),
        if (_draft.reach == 'answer')
          GroupNote(l10n.potObserveOff, key: const ValueKey('observe-off'))
        else
          _observeGroup(l10n),
        GroupLabel(l10n.potGroupDmSend),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Segmented<String>(
            key: const ValueKey('dm-send'),
            semanticLabel: l10n.potGroupDmSend,
            strong: true,
            items: dmItems,
            selected: dm.send,
            onSelected: (value) => _set(
              _draft.copyWith(
                dm: DmRules(
                  send: value,
                  receive: dm.receive,
                  sendTo: dm.sendTo,
                  receiveFrom: dm.receiveFrom,
                ),
              ),
            ),
          ),
        ),
        if (dm.send == 'selected')
          _PotPicker(
            keyPrefix: 'dm-send',
            potId: widget.potId,
            selected: dm.sendTo,
            onChanged: (ids) => _set(
              _draft.copyWith(
                dm: DmRules(
                  send: dm.send,
                  receive: dm.receive,
                  sendTo: ids,
                  receiveFrom: dm.receiveFrom,
                ),
              ),
            ),
          ),
        GroupLabel(l10n.potGroupDmReceive),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Segmented<String>(
            key: const ValueKey('dm-receive'),
            semanticLabel: l10n.potGroupDmReceive,
            strong: true,
            items: dmItems,
            selected: dm.receive,
            onSelected: (value) => _set(
              _draft.copyWith(
                dm: DmRules(
                  send: dm.send,
                  receive: value,
                  sendTo: dm.sendTo,
                  receiveFrom: dm.receiveFrom,
                ),
              ),
            ),
          ),
        ),
        if (dm.receive == 'selected')
          _PotPicker(
            keyPrefix: 'dm-receive',
            potId: widget.potId,
            selected: dm.receiveFrom,
            onChanged: (ids) => _set(
              _draft.copyWith(
                dm: DmRules(
                  send: dm.send,
                  receive: dm.receive,
                  sendTo: dm.sendTo,
                  receiveFrom: ids,
                ),
              ),
            ),
          ),
        GroupNote(
          dm.send == 'off' && dm.receive == 'off'
              ? l10n.potDmOffNote(name)
              : l10n.potDmNote(name),
        ),
        if (_draft.mayWork) ..._workSection(l10n, name),
        // Any pot may review itself, whatever its reach (pots.md, Autonomy);
        // an answer-only pot starts with it off (P61).
        ..._reviewSection(l10n),
        ..._trustSection(l10n, name),
        if (widget.allowlist) ..._outboundSection(l10n, name),
        if (widget.allowlist) ..._browserSection(l10n, name),
        GroupNote(
          l10n.potReachNote(name),
          padding: const EdgeInsets.fromLTRB(32, 14, 32, 0),
        ),
      ],
    );
  }

  Widget _observeGroup(AppLocalizations l10n) {
    final workspaces =
        ref.watch(workspacesProvider).value ?? const <WorkspaceInfo>[];
    final sessions = ref.watch(sessionsProvider).value ?? const <Session>[];
    String? host(String id) {
      for (final w in workspaces) {
        if (w.id == id) return w.hostId;
      }
      return null;
    }

    // Once the lists are read, one they do not hold was deleted.
    final noSession = ref.watch(sessionsProvider).hasValue
        ? l10n.potSourceDeleted
        : null;
    final noWorkspace = ref.watch(workspacesProvider).hasValue
        ? l10n.potSourceDeleted
        : null;
    String sessionName(String id) {
      for (final s in sessions) {
        if (s.id == id) return sessionTitle(l10n, s.name);
      }
      return noSession ?? id;
    }

    return GroupedList(
      children: [
        for (final scope in _draft.observe)
          if (scope.kind == 'workspace' ||
              scope.kind == 'project' ||
              scope.kind == 'session')
            GroupedSwitchRow(
              key: ValueKey('scope-${scope.kind}-${scope.ref}'),
              title: scope.kind == 'session'
                  ? sessionName(scope.ref)
                  : _workspaceName(workspaces, scope.ref, noWorkspace),
              subtitle: [
                switch (scope.kind) {
                  'project' => l10n.potObserveProject,
                  'session' => l10n.potObserveSession,
                  _ => l10n.potObserveWorkspace,
                },
                if (scope.kind != 'session') ?host(scope.ref),
              ].where((part) => part.isNotEmpty).join(' · '),
              value: true,
              onChanged: (_) => _removeScope(scope),
            ),
        for (final (kind, title, detail) in [
          ('calendar', l10n.potObserveCalendar, l10n.potObserveCalendarDetail),
          (
            'schedules',
            l10n.potObserveSchedules,
            l10n.potObserveSchedulesDetail,
          ),
        ])
          GroupedSwitchRow(
            key: ValueKey('observe-$kind'),
            title: title,
            subtitle: detail,
            value: _observes(kind),
            onChanged: (on) => _toggleGlobal(kind, on),
          ),
        _AddRow(
          key: const ValueKey('observe-add'),
          label: l10n.potObserveAdd,
          onTap: _addScope,
        ),
      ],
    );
  }

  List<Widget> _reviewSection(AppLocalizations l10n) => [
    GroupLabel(l10n.potGroupReview),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Segmented<int?>(
        key: const ValueKey('review'),
        semanticLabel: l10n.potGroupReview,
        strong: true,
        items: [
          SegmentedItem(reviewIntervals[0], l10n.potReviewOff),
          SegmentedItem(reviewIntervals[1], l10n.potReviewDay),
          SegmentedItem(reviewIntervals[2], l10n.potReviewTwoDays),
          SegmentedItem(reviewIntervals[3], l10n.potReviewWeek),
        ],
        selected: _draft.reviewIntervalS,
        onSelected: (value) => _set(_draft.withReview(value)),
      ),
    ),
    // A pot may have set itself an interval none of the choices says.
    if (_draft.reviewIntervalS case final interval?
        when !reviewIntervals.contains(interval))
      GroupNote(
        reviewIntervalText(l10n, interval),
        key: const ValueKey('review-current'),
      ),
    // An answer-only pot with reviews off starts nothing by itself: the
    // note describes what a review does, so it waits until one is on.
    if (_draft.reach != 'answer' || _draft.reviewIntervalS != null)
      GroupNote(l10n.potReviewNote, key: const ValueKey('review-note')),
  ];

  /// The trust preset: what it does at external trust (security.md,
  /// Step 3, the preset table).
  List<Widget> _trustSection(AppLocalizations l10n, String name) => [
    GroupLabel(l10n.potGroupTrust),
    Semantics(
      label: l10n.potGroupTrust,
      container: true,
      child: GroupedList(
        key: const ValueKey('trust-presets'),
        children: [
          for (final (preset, title, detail) in [
            ('strict', l10n.potTrustStrict, l10n.potTrustStrictDetail),
            ('standard', l10n.potTrustStandard, l10n.potTrustStandardDetail),
            ('trusted', l10n.potTrustTrusted, l10n.potTrustTrustedDetail),
          ])
            RadioRow(
              key: ValueKey('trust-$preset'),
              title: title,
              subtitle: detail,
              selected: _draft.trustPreset == preset,
              onTap: () => _set(_draft.copyWith(trustPreset: preset)),
            ),
        ],
      ),
    ),
    GroupNote(l10n.potTrustNote(name)),
  ];

  /// Keep browser logins (P49): off by default, the pot's browser starts
  /// signed out each time. It counts as sensitive access in the capability
  /// combination, so a save may ask for the confirmation.
  List<Widget> _browserSection(AppLocalizations l10n, String name) => [
    GroupLabel(l10n.potGroupBrowser),
    GroupedList(
      children: [
        GroupedSwitchRow(
          key: const ValueKey('browser-keep'),
          switchKey: const ValueKey('browser-keep-switch'),
          title: l10n.potBrowserKeep,
          subtitle: l10n.potBrowserKeepDetail,
          value: _draft.keepBrowserLogins,
          onChanged: (on) => _set(_draft.copyWith(keepBrowserLogins: on)),
        ),
      ],
    ),
    GroupNote(l10n.potBrowserNote(name)),
  ];

  /// The outbound allowlist (P41): `https://` prefixes, empty by default.
  List<Widget> _outboundSection(AppLocalizations l10n, String name) {
    final list = _draft.outboundAllowlist;
    return [
      GroupLabel(l10n.potGroupOutbound),
      GroupedList(
        key: const ValueKey('outbound-list'),
        children: [
          if (list.isEmpty)
            GroupedRow(
              key: const ValueKey('outbound-empty'),
              subtitle: l10n.potOutboundEmpty,
            ),
          for (final entry in list)
            GroupedRow(
              key: ValueKey('outbound-$entry'),
              title: entry,
              trailing: IconButton(
                tooltip: l10n.potOutboundRemove(entry),
                icon: const Icon(LucideIcons.x, size: 18),
                onPressed: () => _set(
                  _draft.copyWith(
                    outboundAllowlist: [
                      for (final e in list)
                        if (e != entry) e,
                    ],
                  ),
                ),
              ),
            ),
          FormInputRow(
            field: TextField(
              contextMenuBuilder: pircTextMenu,
              key: const ValueKey('outbound-field'),
              controller: _outbound,
              keyboardType: TextInputType.url,
              autocorrect: false,
              onSubmitted: (_) => _addOutbound(),
              onChanged: (_) {
                if (_outboundError != null) {
                  setState(() => _outboundError = null);
                }
              },
              style: formFieldStyle(context, size: PircType.input.size),
              decoration: plainField(context, l10n.potOutboundHint),
            ),
          ),
          _AddRow(
            key: const ValueKey('outbound-add'),
            label: l10n.potOutboundAdd,
            onTap: _addOutbound,
          ),
        ],
      ),
      if (_outboundError != null)
        GroupNote(
          _outboundError!,
          error: true,
          key: const ValueKey('outbound-error'),
        ),
      ..._errors(l10n, widget.issues, const [PotIssue.outboundInvalid]),
      GroupNote(l10n.potOutboundNote(name)),
    ];
  }

  List<Widget> _workSection(AppLocalizations l10n, String name) {
    final colors = PircColorTokens.of(context);
    final workspaces =
        ref.watch(workspacesProvider).value ?? const <WorkspaceInfo>[];
    String? host(String id) {
      for (final w in workspaces) {
        if (w.id == id) return w.hostId;
      }
      return null;
    }

    final gone = ref.watch(workspacesProvider).hasValue
        ? l10n.potSourceDeleted
        : null;
    final count = _draft.maxConcurrentWorks;
    // A Gateway that cannot save a pot without limits keeps one of them on.
    final mayBeNone = ref.watch(potNoLimitsEnabledProvider);
    final moneyLocked = !mayBeNone && _draft.moneyOn && !_draft.tokensOn;
    final tokensLocked = !mayBeNone && _draft.tokensOn && !_draft.moneyOn;
    final muted = TextStyle(
      fontSize: PircType.row.size,
      color: colors['text.muted'],
    );
    return [
      GroupLabel(l10n.potGroupWork),
      GroupedList(
        children: [
          for (final (i, location) in _draft.workLocations.indexed)
            GroupedRow(
              key: ValueKey('location-row-${location.workspaceId}'),
              title: _workspaceName(workspaces, location.workspaceId, gone),
              subtitle: host(location.workspaceId),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ModelAccess(
                    key: ValueKey('access-${location.workspaceId}'),
                    label: location.access == 'write'
                        ? l10n.potAccessWrite
                        : l10n.potAccessRead,
                    semanticLabel: l10n.potAccessLabel(
                      location.access == 'write'
                          ? l10n.potAccessWrite
                          : l10n.potAccessRead,
                    ),
                    onTap: () => _set(
                      _draft.copyWith(
                        workLocations: [
                          for (final (j, l) in _draft.workLocations.indexed)
                            j == i
                                ? WorkLocation(
                                    workspaceId: l.workspaceId,
                                    access: l.access == 'write'
                                        ? 'read'
                                        : 'write',
                                  )
                                : l,
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.potRemoveNamed(
                      _workspaceName(workspaces, location.workspaceId, gone),
                    ),
                    icon: Icon(
                      LucideIcons.x,
                      size: 18,
                      color: colors['text.muted'],
                    ),
                    onPressed: () => _set(
                      _draft.copyWith(
                        workLocations: [
                          for (final (j, l) in _draft.workLocations.indexed)
                            if (j != i) l,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          _AddRow(
            key: const ValueKey('location-add'),
            label: l10n.potWorkLocationAdd,
            onTap: _addLocation,
          ),
          GroupedRow(
            key: const ValueKey('max-works'),
            title: l10n.potMaxWorks,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.potMaxWorksValue(count), style: muted),
                IconButton(
                  key: const ValueKey('max-works-fewer'),
                  tooltip: l10n.potFewer,
                  icon: const Icon(LucideIcons.minus, size: 18),
                  onPressed: count > 0
                      ? () =>
                            _set(_draft.copyWith(maxConcurrentWorks: count - 1))
                      : null,
                ),
                IconButton(
                  key: const ValueKey('max-works-more'),
                  tooltip: l10n.potMore,
                  icon: const Icon(LucideIcons.plus, size: 18),
                  onPressed: count < 16
                      ? () =>
                            _set(_draft.copyWith(maxConcurrentWorks: count + 1))
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
      GroupNote(l10n.potWorkNote(name)),
      GroupLabel(l10n.potGroupBudget),
      GroupedList(
        children: [
          GroupedSwitchRow(
            switchKey: const ValueKey('budget-money-switch'),
            title: l10n.potBudgetMoney,
            value: _draft.moneyOn,
            onChanged: moneyLocked ? null : (on) => _setLimit(money: on),
          ),
          if (_draft.moneyOn)
            FormInputRow(
              label: l10n.potBudgetDollars,
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('budget-money'),
                controller: _money,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                onChanged: (text) =>
                    _set(_draft.copyWith(moneyMicros: _micros(text))),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, '20'),
              ),
            ),
          GroupedSwitchRow(
            switchKey: const ValueKey('budget-tokens-switch'),
            title: l10n.potBudgetTokens,
            value: _draft.tokensOn,
            onChanged: tokensLocked ? null : (on) => _setLimit(tokens: on),
          ),
          if (_draft.tokensOn)
            FormInputRow(
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('budget-tokens'),
                controller: _tokenField,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (text) =>
                    _set(_draft.copyWith(tokens: _tokens(text))),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, '$defaultPotTokensDay'),
              ),
              suffix: l10n.potBudgetTokenUnit,
            ),
        ],
      ),
      ..._errors(l10n, widget.issues, const [
        PotIssue.moneyInvalid,
        PotIssue.tokensInvalid,
      ]).take(1),
      GroupNote(
        _draft.noLimits ? l10n.potBudgetNoneNote : l10n.potBudgetNote,
        key: const ValueKey('budget-note'),
      ),
    ];
  }
}

/// Asks before both of [name]'s limits are off: nothing of its own stops
/// its spending then.
Future<bool> showNoLimitsSheet(BuildContext context, String name) {
  final l10n = AppLocalizations.of(context);
  return showPircConfirmSheet(
    context,
    key: const ValueKey('no-limits-sheet'),
    title: l10n.potNoLimitsTitle,
    message: l10n.potNoLimitsBody(name),
    cancelLabel: l10n.cancel,
    confirmLabel: l10n.potNoLimitsConfirm,
    cancelKey: const ValueKey('cancel-no-limits'),
    confirmKey: const ValueKey('confirm-no-limits'),
    danger: true,
  );
}

String _workspaceName(
  List<WorkspaceInfo> workspaces,
  String id, [
  String? gone,
]) {
  for (final w in workspaces) {
    if (w.id == id) return w.displayName;
  }
  return gone ?? id;
}

/// The other pots as chips, for DMs to or from "selected".
class _PotPicker extends ConsumerWidget {
  const _PotPicker({
    required this.keyPrefix,
    required this.potId,
    required this.selected,
    required this.onChanged,
  });

  final String keyPrefix;
  final String? potId;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final pots = [
      for (final pot in ref.watch(potsProvider).value ?? const <PotSummary>[])
        if (pot.id != potId && pot.state != 'archived') pot,
    ];
    if (pots.isEmpty) {
      return GroupNote(l10n.potDmNoPots);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final pot in pots)
            PillChip(
              key: ValueKey('$keyPrefix-${pot.id}'),
              label: pot.name,
              selected: selected.contains(pot.id),
              onTap: () => onChanged(
                selected.contains(pot.id)
                    ? [
                        for (final id in selected)
                          if (id != pot.id) id,
                      ]
                    : [...selected, pot.id],
              ),
            ),
        ],
      ),
    );
  }
}

// ④ Models (E10).

/// Step ④: the main model and fallbacks, thinking (the main model's
/// levels) and "adjust by itself"; when it may start work, the models it
/// may open work with, each "direct" or "ask you".
class PotModelsForm extends ConsumerWidget {
  const PotModelsForm({
    super.key,
    required this.draft,
    required this.onChanged,
    this.issues = const {},
    this.reachSection,
  });

  final PotDraft draft;
  final ValueChanged<PotDraft> onChanged;
  final Set<PotIssue> issues;

  /// Where the reach is chosen when this is not a step of a new pot: the
  /// settings section's title.
  final String? reachSection;

  Future<void> _pick(
    BuildContext context,
    List<ModelInfo> models, {
    required PotModelChoice? current,
    required ValueChanged<ModelInfo> onPicked,
    VoidCallback? onRemove,
  }) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showModelChoiceSheet<Object>(
      context,
      title: l10n.potPickModel,
      keyPrefix: 'pick',
      models: models,
      current: current,
      onPicked: (context, model) => Navigator.pop(context, model),
      trailing: (context) => [
        if (models.isEmpty) GroupNote(l10n.potNoModels),
        if (onRemove != null) ...[
          const SizedBox(height: PircSpacing.stackMd),
          GroupedList(
            children: [
              GroupedRow(
                key: const ValueKey('remove-fallback'),
                leading: const Icon(LucideIcons.trash2, size: PircSize.iconRow),
                title: l10n.potRemoveFallback,
                onTap: () => Navigator.pop(context, false),
              ),
            ],
          ),
        ],
      ],
    );
    if (picked is ModelInfo) onPicked(picked);
    if (picked == false) onRemove?.call();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final name = potNameOrThis(l10n, draft);
    final catalog = ref.watch(modelCatalogProvider);
    final models = catalog.value?.models ?? const <ModelInfo>[];
    final main = draft.main;
    final mainInfo = main == null
        ? null
        : currentModel(models, main.provider, main.model);
    final levels = thinkingLevelsOf(mainInfo);
    final level = thinkingLabel(l10n, draft.thinking);
    final served = readModels(catalog)?.models;
    ModelGone? goneOf(String? provider, String? model) =>
        modelGone(provider, model, served);
    String labelOf(PotModelChoice choice) {
      final gone = goneOf(choice.provider, choice.model);
      return gone == null
          ? modelLabel(l10n, models, choice.provider, choice.model)
          : goneModelLabel(l10n, gone, choice.model);
    }

    // A new pot has no main model yet; a default that cannot be used is named.
    final preferred = catalog.value?.defaultModel;
    final goneDefault = main == null
        ? goneOf(preferred?.provider, preferred?.id)
        : null;
    final goneWorkModels = [
      for (final w in draft.workModels)
        if (goneOf(w.provider, w.model) != null) w,
    ];
    final goneNotes = goneModelNotes(l10n, [
      if (preferred != null && goneDefault != null)
        (why: goneDefault, provider: preferred.provider, model: preferred.id),
      for (final choice in [?main, ...draft.fallbacks])
        if (goneOf(choice.provider, choice.model) case final why?)
          (why: why, provider: choice.provider, model: choice.model),
      for (final w in goneWorkModels)
        (
          why: goneOf(w.provider, w.model)!,
          provider: w.provider,
          model: w.model,
        ),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.potGroupOwnModels(name)),
        if (catalog.isLoading && models.isEmpty)
          GroupedList(children: [GroupedRow(title: l10n.potModelsLoading)])
        else
          GroupedList(
            children: [
              GroupedRow(
                key: const ValueKey('main-model'),
                title: l10n.potMainModel,
                subtitle: main != null
                    ? labelOf(main)
                    : preferred != null && goneDefault != null
                    ? goneModelLabel(l10n, goneDefault, preferred.id)
                    : null,
                trailing: _chevron(context),
                onTap: models.isEmpty
                    ? null
                    : () => _pick(
                        context,
                        models,
                        current: main,
                        onPicked: (model) => onChanged(draft.withMain(model)),
                      ),
              ),
              for (final (i, fallback) in draft.fallbacks.indexed)
                GroupedRow(
                  key: ValueKey('fallback-$i'),
                  title: l10n.potFallback(i + 1),
                  subtitle: labelOf(fallback),
                  trailing: _chevron(context),
                  onTap: () => _pick(
                    context,
                    models,
                    current: fallback,
                    onPicked: (model) => onChanged(
                      draft.copyWith(
                        fallbacks: [
                          for (final (j, f) in draft.fallbacks.indexed)
                            j == i
                                ? PotModelChoice(
                                    provider: model.provider,
                                    model: model.id,
                                  )
                                : f,
                        ],
                      ),
                    ),
                    onRemove: () => onChanged(
                      draft.copyWith(
                        fallbacks: [
                          for (final (j, f) in draft.fallbacks.indexed)
                            if (j != i) f,
                        ],
                      ),
                    ),
                  ),
                ),
              _AddRow(
                key: const ValueKey('add-fallback'),
                label: l10n.potAddFallback,
                onTap: models.isEmpty
                    ? null
                    : () => _pick(
                        context,
                        models,
                        current: null,
                        onPicked: (model) => onChanged(
                          draft.copyWith(
                            fallbacks: [
                              ...draft.fallbacks,
                              PotModelChoice(
                                provider: model.provider,
                                model: model.id,
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ],
          ),
        if (!catalog.isLoading && models.isEmpty)
          GroupNote(l10n.potNoModels, error: true)
        else
          ..._errors(l10n, issues, const [PotIssue.noModel]),
        for (final note in goneNotes) GroupNote(note, error: true),
        GroupNote(l10n.potModelsNote),
        if ([?main, ...draft.fallbacks].any(
          (choice) =>
              choice.provider == chatGptPlanProvider &&
              goneOf(choice.provider, choice.model) == null,
        ))
          const ChatGptPlanNote(
            padding: EdgeInsets.fromLTRB(
              PircSpacing.gutterGroupedText,
              0,
              PircSpacing.gutterPhone,
              0,
            ),
          ),
        GroupLabel(l10n.potGroupThinking),
        if (levels.isEmpty)
          GroupedList(
            children: [
              GroupedRow(
                key: const ValueKey('thinking-none'),
                title: l10n.potThinkingNone,
                enabled: false,
              ),
            ],
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Segmented<String>(
              key: const ValueKey('thinking'),
              semanticLabel: l10n.potGroupThinking,
              strong: true,
              items: [
                for (final level in levels)
                  SegmentedItem(level, thinkingLabel(l10n, level)),
              ],
              selected: draft.thinking,
              onSelected: (value) => onChanged(draft.copyWith(thinking: value)),
            ),
          ),
        const SizedBox(height: 10),
        GroupedList(
          children: [
            GroupedSwitchRow(
              switchKey: const ValueKey('thinking-auto'),
              title: l10n.potThinkingAuto,
              subtitle: l10n.potThinkingAutoDetail,
              wrapSubtitle: true,
              value: draft.thinkingAuto,
              onChanged: levels.isEmpty
                  ? null
                  : (on) => onChanged(draft.copyWith(thinkingAuto: on)),
            ),
          ],
        ),
        if (levels.isNotEmpty)
          GroupNote(
            draft.thinkingAuto
                ? l10n.potThinkingAutoOn(level)
                : l10n.potThinkingAutoOff(level),
          ),
        GroupLabel(l10n.potGroupWorkModels),
        if (draft.mayWork) ...[
          GroupedList(
            children: [
              // Chosen earlier and gone since: listed so it can be unchecked.
              for (final gone in goneWorkModels)
                _WorkModelRow(
                  key: ValueKey('work-model-${gone.provider}-${gone.model}'),
                  title: goneModelLabel(
                    l10n,
                    goneOf(gone.provider, gone.model)!,
                    gone.model,
                  ),
                  chosen: gone,
                  access: false,
                  onChanged: (_) => onChanged(
                    draft.copyWith(
                      workModels: [
                        for (final w in draft.workModels)
                          if (w != gone) w,
                      ],
                    ),
                  ),
                ),
              for (final model in models)
                _WorkModelRow(
                  key: ValueKey('work-model-${model.provider}-${model.id}'),
                  title:
                      '${providerLabel(l10n, model.provider)} · ${model.name}',
                  chosen: _workModel(model),
                  onChanged: (mode) => onChanged(
                    draft.copyWith(
                      workModels: mode == null
                          ? [
                              for (final w in draft.workModels)
                                if (!(w.provider == model.provider &&
                                    w.model == model.id))
                                  w,
                            ]
                          : _workModel(model) == null
                          ? [
                              ...draft.workModels,
                              PotWorkModel(
                                provider: model.provider,
                                model: model.id,
                                mode: mode,
                              ),
                            ]
                          : [
                              for (final w in draft.workModels)
                                w.provider == model.provider &&
                                        w.model == model.id
                                    ? PotWorkModel(
                                        provider: w.provider,
                                        model: w.model,
                                        mode: mode,
                                      )
                                    : w,
                            ],
                    ),
                  ),
                ),
            ],
          ),
          GroupNote(l10n.potWorkModelsNote(name)),
        ] else
          Container(
            key: const ValueKey('work-models-off'),
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors['surface.layer'],
              borderRadius: BorderRadius.circular(PircRadius.md),
            ),
            child: Text(
              switch (reachSection) {
                null => l10n.potWorkModelsOff(
                  reachLabel(l10n, draft.reach),
                  name,
                ),
                final section => l10n.potWorkModelsOffSettings(
                  reachLabel(l10n, draft.reach),
                  section,
                  name,
                ),
              },
              style: TextStyle(
                fontSize: PircType.meta.size,
                height: 20 / PircType.meta.size,
                color: colors['text.secondary'],
              ),
            ),
          ),
      ],
    );
  }

  PotWorkModel? _workModel(ModelInfo model) {
    for (final w in draft.workModels) {
      if (w.provider == model.provider && w.model == model.id) return w;
    }
    return null;
  }
}

/// A model a pot may open work with: the check, "Provider · Name" and,
/// when chosen, its `ModelAccess` (direct / ask you).
class _WorkModelRow extends StatelessWidget {
  const _WorkModelRow({
    super.key,
    required this.title,
    required this.chosen,
    required this.onChanged,
    this.access = true,
  });

  final String title;
  final PotWorkModel? chosen;

  /// Whether a chosen model offers its direct / ask you switch.
  final bool access;

  /// `direct`, `ask`, or null to leave it out.
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final chosen = this.chosen;
    final mode = chosen?.mode == 'ask' ? l10n.potModeAsk : l10n.potModeDirect;
    return GroupedRow(
      title: title,
      onTap: () => onChanged(chosen == null ? 'direct' : null),
      checked: chosen != null,
      trailingActs: true,
      leading: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: chosen != null ? colors['action.primary'] : null,
          border: chosen != null
              ? null
              : Border.all(color: colors['line.strong'], width: 1.5),
        ),
        child: chosen != null
            ? Icon(
                LucideIcons.check,
                size: 13,
                color: colors['action.onPrimary'],
              )
            : null,
      ),
      trailing: chosen == null || !access
          ? null
          : ModelAccess(
              label: mode,
              semanticLabel: l10n.potModeLabel(mode),
              onTap: () => onChanged(chosen.mode == 'ask' ? 'direct' : 'ask'),
            ),
    );
  }
}
