import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import 'pot_look.dart';

/// Opens the full-screen pot appearance editor (F-04, `plans/app-ui-f.md`
/// §4.3) and returns the chosen look, or null when the user cancels or goes
/// back.
///
/// The editor is shared by creating and settings, owns no Gateway or network
/// access, and should only be opened when the Gateway announces
/// `features.pots.version` 2 or later. [name] supplies the preview's letter
/// for solid colors and its screen-reader name.
///
/// The parent owns the image picker and crop screen: [editImage] receives
/// the current look and returns the updated one (or null when nothing
/// changed), and [picture] returns the image provider to show for an image
/// look.
Future<PotLook?> editPotLook(
  BuildContext context, {
  required PotLook initial,
  required String name,
  required Future<PotLook?> Function(BuildContext, PotLook) editImage,
  required ImageProvider? Function(PotLook) picture,
}) {
  final policy = PircMotionPolicy.of(context);
  final route = PageRouteBuilder<PotLook?>(
    settings: const RouteSettings(name: 'pot-look-editor'),
    fullscreenDialog: true,
    transitionDuration: policy.isOff
        ? Duration.zero
        : policy.moves
        ? PircMotion.enter
        : PircMotion.fast,
    reverseTransitionDuration: policy.isOff
        ? Duration.zero
        : policy.moves
        ? PircMotion.exit
        : PircMotion.fast,
    pageBuilder: (context, animation, secondaryAnimation) => PotLookEditor(
      initial: initial,
      name: name,
      editImage: editImage,
      picture: picture,
    ),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (policy.isOff) return child;
      final forward = policy.moves ? PircMotion.enterCurve : Curves.linear;
      final reverse = policy.moves ? PircMotion.exitCurve : Curves.linear;
      final curved = CurvedAnimation(
        parent: animation,
        curve: forward,
        reverseCurve: reverse,
      );
      if (!policy.moves) return FadeTransition(opacity: curved, child: child);
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(curved),
        child: FadeTransition(opacity: curved, child: child),
      );
    },
  );
  return Navigator.of(context, rootNavigator: true).push<PotLook?>(route);
}

/// The shared full-screen pot appearance editor.
///
/// The preview stays pinned at the top and shrinks while the page scrolls.
/// Below it are the source, colors and shapes; all twenty shapes and the
/// random shape can be reached directly and in the grid sheet. No network
/// request is made here; the parent handles picking, cropping and saving.
class PotLookEditor extends StatefulWidget {
  const PotLookEditor({
    super.key,
    required this.initial,
    required this.name,
    required this.editImage,
    required this.picture,
  });

  final PotLook initial;
  final String name;
  final Future<PotLook?> Function(BuildContext, PotLook) editImage;
  final ImageProvider? Function(PotLook) picture;

  @override
  State<PotLookEditor> createState() => _PotLookEditorState();
}

const _quickShapeIds = <String>[
  'blob',
  'circle',
  'round',
  'pill',
  'cloud',
  'flower',
  'scallop',
  'star4',
  'hexagon',
  'triangle',
  'drop',
  'tilt',
  PotAppearance.randomShape,
];

const _randomShapeSeedLimit = 0xFFFFFFFF;
const _previewMaxDiameter = 88.0;
const _previewMinDiameter = 40.0;

class _PotLookEditorState extends State<PotLookEditor> {
  late PotLook _look;
  ImageProvider? _picture;
  PotLook? _undo;
  bool _imageBusy = false;
  String? _imageError;
  bool _closing = false;
  final _random = math.Random();
  late final int _sampleSeed = _look.creature.seed ?? _newSeed();
  final _strip = ScrollController();
  final _tiles = <String, GlobalKey>{};
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _look = widget.initial;
    _picture = _pictureFor(_look);
    _revealShape();
  }

  void _revealShape() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_strip.hasClients) return;
      final tile = _tiles[_creatureShape]?.currentContext?.findRenderObject();
      if (tile == null) return;
      _strip.position.ensureVisible(tile, alignment: 0.5);
    });
  }

  ImageProvider? _pictureFor(PotLook look) =>
      look.kind == PotAppearance.imageKind &&
          (look.image != null || look.edit != null)
      ? widget.picture(look)
      : null;

  @override
  void dispose() {
    _strip.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _apply(PotLook next) {
    if (!mounted) return;
    if (next.kind == PotAppearance.creatureKind &&
        (next.kind != _look.kind ||
            next.creature.shape != _look.creature.shape)) {
      _revealShape();
    }
    final nextPicture = _pictureFor(next);
    setState(() {
      _look = next;
      _picture = nextPicture;
      _imageError = null;
      _undo = null;
    });
  }

  int get _creatureSwatch {
    final swatch = _look.creature.swatch ?? 1;
    return swatch.clamp(1, PircPot.paletteDefault.length);
  }

  String get _creatureShape {
    final shape = _look.creature.shape;
    if (shape == null || shape.isEmpty) return 'blob';
    return shape;
  }

  int _newSeed() => 1 + _random.nextInt(_randomShapeSeedLimit);

  PotAppearance _creatureWith({
    int? swatch,
    String? shape,
    int? seed,
    bool regenerateSeed = false,
  }) {
    final nextSwatch = swatch ?? _creatureSwatch;
    final nextShape = shape ?? _creatureShape;
    if (nextShape == PotAppearance.randomShape) {
      final nextSeed = regenerateSeed
          ? _newSeed()
          : seed ?? _look.creature.seed ?? _newSeed();
      return PotAppearance(
        kind: PotAppearance.creatureKind,
        swatch: nextSwatch,
        shape: PotAppearance.randomShape,
        seed: nextSeed,
      );
    }
    return PotAppearance.creature(swatch: nextSwatch, shape: nextShape);
  }

  void _setMode(String kind) {
    if (_look.kind == kind) return;
    _apply(_look.copyWith(kind: kind));
  }

  void _setCreatureSwatch(int swatch) {
    _apply(_look.copyWith(creature: _creatureWith(swatch: swatch)));
  }

  void _setSolidColor(int color) {
    _apply(_look.copyWith(color: color.clamp(1, PircPot.paletteMono.length)));
  }

  void _setCreatureShape(String shape) {
    if (shape == PotAppearance.randomShape &&
        _creatureShape == PotAppearance.randomShape) {
      return;
    }
    _apply(
      _look.copyWith(
        creature: _creatureWith(shape: shape, seed: _sampleSeed),
      ),
    );
  }

  void _shuffle() {
    _apply(
      _look.copyWith(
        creature: _creatureWith(
          shape: PotAppearance.randomShape,
          regenerateSeed: true,
        ),
      ),
    );
  }

  void _randomize() {
    final before = _look;
    if (before.kind == PotAppearance.colorKind) {
      var next = 1 + _random.nextInt(PircPot.paletteMono.length);
      if (next == before.color) {
        next = next % PircPot.paletteMono.length + 1;
      }
      setState(() {
        _undo = before;
        _look = before.copyWith(color: next);
      });
      return;
    }
    if (before.kind != PotAppearance.creatureKind) return;

    final shapes = <String>[
      for (final shape in PircPotGeometry.shapes) shape.id,
      PotAppearance.randomShape,
    ];
    final currentSwatch = _creatureSwatch;
    var nextSwatch = 1 + _random.nextInt(PircPot.paletteDefault.length);
    if (nextSwatch == currentSwatch) {
      nextSwatch = nextSwatch % PircPot.paletteDefault.length + 1;
    }
    var nextShape = shapes[_random.nextInt(shapes.length)];
    if (nextShape == _creatureShape && nextShape != PotAppearance.randomShape) {
      nextShape = shapes[(shapes.indexOf(nextShape) + 1) % shapes.length];
    }
    final PotAppearance creature;
    if (nextShape == PotAppearance.randomShape) {
      var nextSeed = _newSeed();
      if (_creatureShape == PotAppearance.randomShape &&
          before.creature.seed == nextSeed) {
        nextSeed = _newSeed();
      }
      creature = PotAppearance.randomCreature(
        swatch: nextSwatch,
        seed: nextSeed,
      );
    } else {
      creature = PotAppearance.creature(swatch: nextSwatch, shape: nextShape);
    }
    setState(() {
      _undo = before;
      _look = before.copyWith(creature: creature);
      _imageError = null;
    });
    _revealShape();
  }

  void _undoLast() {
    final undo = _undo;
    if (undo == null) return;
    _revealShape();
    final nextPicture = _pictureFor(undo);
    setState(() {
      _look = undo;
      _picture = nextPicture;
      _undo = null;
      _imageError = null;
    });
  }

  Future<void> _editImage() async {
    if (_imageBusy) return;
    setState(() {
      _imageBusy = true;
      _imageError = null;
    });
    PotLook? next;
    try {
      next = await widget.editImage(context, _look);
    } on Object {
      if (!mounted) return;
      setState(() {
        _imageBusy = false;
        _imageError = AppLocalizations.of(context).potLookImageFailed;
      });
      return;
    }
    if (!mounted) return;
    final nextPicture = next == null ? null : _pictureFor(next);
    setState(() {
      _imageBusy = false;
      if (next != null) {
        _look = next;
        _picture = nextPicture;
        _undo = null;
        _imageError = null;
      }
    });
  }

  void _removeImage() {
    _apply(
      _look.copyWith(kind: PotAppearance.creatureKind, image: null, edit: null),
    );
  }

  void _cancel() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _done() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(_look);
  }

  Future<void> _openShapes() async {
    final l10n = AppLocalizations.of(context);
    final chosen = await showPircSheet<String>(
      context,
      title: l10n.potLookShapesTitle,
      semanticLabel: l10n.potLookShapesTitle,
      builder: (sheetContext) => _ShapeSheet(
        selected: _creatureShape,
        seed: _look.creature.seed ?? _sampleSeed,
        color: PircPot.paletteDefault[_creatureSwatch - 1],
        onSelected: (shape) => Navigator.of(sheetContext).pop(shape),
      ),
    );
    if (chosen != null && mounted) _setCreatureShape(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final shapeName = _shapeLabel(l10n, _creatureShape);

    return Scaffold(
      key: const ValueKey('pot-look-editor'),
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TopBar(
              name: widget.name,
              onCancel: _cancel,
              onDone:
                  _imageBusy ||
                      (_look.kind == PotAppearance.imageKind &&
                          _look.image == null &&
                          _look.edit == null)
                  ? null
                  : _done,
            ),
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('pot-look-scroll'),
                controller: _scrollController,
                slivers: [
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _PreviewHeaderDelegate(
                      name: widget.name,
                      look: _look,
                      picture: _picture,
                      background: colors['surface.page'],
                      border: colors['line.hairline'],
                      semanticLabel: l10n.potLookPreview(widget.name),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _Section(
                                title: l10n.potLookModeSection,
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _ModeChip(
                                      key: const ValueKey(
                                        'pot-look-mode-creature',
                                      ),
                                      label: l10n.potLookModeCreature,
                                      selected:
                                          _look.kind ==
                                          PotAppearance.creatureKind,
                                      onTap: () =>
                                          _setMode(PotAppearance.creatureKind),
                                    ),
                                    _ModeChip(
                                      key: const ValueKey(
                                        'pot-look-mode-color',
                                      ),
                                      label: l10n.potLookModeColor,
                                      selected:
                                          _look.kind == PotAppearance.colorKind,
                                      onTap: () =>
                                          _setMode(PotAppearance.colorKind),
                                    ),
                                    _ModeChip(
                                      key: const ValueKey(
                                        'pot-look-mode-image',
                                      ),
                                      label: l10n.potLookModeImage,
                                      selected:
                                          _look.kind == PotAppearance.imageKind,
                                      onTap: () =>
                                          _setMode(PotAppearance.imageKind),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (_look.kind == PotAppearance.creatureKind)
                                _creatureSections(context, l10n, shapeName),
                              if (_look.kind == PotAppearance.colorKind)
                                _solidSections(context, l10n),
                              if (_look.kind == PotAppearance.imageKind)
                                _imageSection(context, l10n),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _creatureSections(
    BuildContext context,
    AppLocalizations l10n,
    String shapeName,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final shape = _creatureShape;
    final color = PircPot.paletteDefault[_creatureSwatch - 1];
    final quick = <String>[
      ..._quickShapeIds,
      if (!_quickShapeIds.contains(shape)) shape,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(
          title: l10n.potLookColorSection,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < PircPot.paletteDefault.length; i++)
                _SwatchButton(
                  key: ValueKey('pot-look-color-${i + 1}'),
                  color: PircPot.paletteDefault[i],
                  selected: _creatureSwatch == i + 1,
                  label: _creatureColorLabel(l10n, i + 1),
                  onTap: () => _setCreatureSwatch(i + 1),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _Section(
          title: l10n.potLookShapeSection,
          trailing: Text(
            shapeName,
            style: textTheme.labelSmall?.copyWith(
              color: PircColorTokens.of(context)['text.muted'],
            ),
          ),
          note: shape == PotAppearance.randomShape
              ? l10n.potLookShapeRandomHint
              : l10n.potLookCreatureNote,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                container: true,
                child: SingleChildScrollView(
                  key: const ValueKey('pot-look-shape-strip'),
                  controller: _strip,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    spacing: 8,
                    children: [
                      for (final id in quick)
                        KeyedSubtree(
                          key: _tiles.putIfAbsent(id, () => GlobalKey()),
                          child: _ShapeTile(
                            key: ValueKey('pot-look-shape-$id'),
                            shapeId: id,
                            seed: id == PotAppearance.randomShape
                                ? _look.creature.seed ?? _sampleSeed
                                : 1,
                            color: color,
                            selected: shape == id,
                            label: _shapeLabel(l10n, id),
                            onTap: () => _setCreatureShape(id),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('pot-look-more-shapes'),
                    style: ghostButtonStyle(context),
                    onPressed: _openShapes,
                    icon: const Icon(
                      LucideIcons.shapes,
                      size: PircSize.iconRow,
                    ),
                    label: Text(l10n.potLookMoreShapes),
                  ),
                  if (shape == PotAppearance.randomShape)
                    Tooltip(
                      message: l10n.potLookShuffleHint,
                      child: OutlinedButton.icon(
                        key: const ValueKey('pot-look-shuffle'),
                        style: ghostButtonStyle(context),
                        onPressed: _shuffle,
                        icon: const Icon(
                          LucideIcons.shuffle,
                          size: PircSize.iconRow,
                        ),
                        label: Text(l10n.potLookShuffle),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _RandomPairingSection(
          l10n: l10n,
          canUndo: _undo != null,
          onRandomize: _randomize,
          onUndo: _undoLast,
        ),
      ],
    );
  }

  Widget _solidSections(BuildContext context, AppLocalizations l10n) {
    final color = _look.color.clamp(1, PircPot.paletteMono.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(
          title: l10n.potLookColorSection,
          note: l10n.potLookSolidNote,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < PircPot.paletteMono.length; i++)
                _SwatchButton(
                  key: ValueKey('pot-look-solid-color-${i + 1}'),
                  color: PircPot.paletteMono[i],
                  selected: color == i + 1,
                  label: _solidColorLabel(l10n, i + 1),
                  onTap: () => _setSolidColor(i + 1),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _RandomPairingSection(
          l10n: l10n,
          canUndo: _undo != null,
          onRandomize: _randomize,
          onUndo: _undoLast,
        ),
      ],
    );
  }

  Widget _imageSection(BuildContext context, AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final hasImage = _look.image != null || _look.edit != null;
    final busyIcon = SizedBox.square(
      dimension: 16,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: colors['text.primary'],
      ),
    );
    return _Section(
      title: l10n.potLookImageSection,
      note: l10n.potLookImageNote,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (!hasImage) ...[
            Icon(LucideIcons.image, size: 32, color: colors['text.muted']),
            Text(
              l10n.potLookImageEmpty,
              textAlign: TextAlign.center,
              style: textTheme.titleSmall?.copyWith(
                color: colors['text.primary'],
              ),
            ),
            Text(
              l10n.potLookImageEmptyHint,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: colors['text.muted']),
            ),
          ],
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: ValueKey(
                  hasImage ? 'pot-look-image-change' : 'pot-look-image-choose',
                ),
                style: inkButtonStyle(context),
                onPressed: _imageBusy ? null : _editImage,
                icon: _imageBusy
                    ? busyIcon
                    : const Icon(LucideIcons.slidersHorizontal, size: 18),
                label: Text(
                  hasImage ? l10n.potLookImageChange : l10n.potLookImageChoose,
                ),
              ),
              if (hasImage)
                TextButton.icon(
                  key: const ValueKey('pot-look-image-remove'),
                  style: pircTextButtonStyle(colors, textTheme),
                  onPressed: _imageBusy ? null : _removeImage,
                  icon: const Icon(LucideIcons.trash2, size: PircSize.iconRow),
                  label: Text(l10n.potLookImageRemove),
                ),
            ],
          ),
          if (_imageError != null)
            Text(
              _imageError!,
              key: const ValueKey('pot-look-image-error'),
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colors['status.danger'],
              ),
            ),
        ],
      ),
    );
  }
}

/// The top bar with cancel, title and name, and done.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.name,
    required this.onCancel,
    required this.onDone,
  });

  final String name;
  final VoidCallback onCancel;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final buttonStyle = pircTextButtonStyle(colors, textTheme);
    return Container(
      constraints: const BoxConstraints(minHeight: PircSize.topBar),
      decoration: BoxDecoration(
        color: colors['surface.page'],
        border: Border(bottom: BorderSide(color: colors['line.hairline'])),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        spacing: 4,
        children: [
          TextButton(
            key: const ValueKey('pot-look-cancel'),
            style: buttonStyle.copyWith(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
            onPressed: onCancel,
            child: Text(l10n.potLookCancel),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  l10n.potLookTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: textTheme.titleSmall?.copyWith(
                    color: colors['text.primary'],
                  ),
                ),
                if (name.trim().isNotEmpty)
                  Text(
                    name.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors['text.muted'],
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            key: const ValueKey('pot-look-done'),
            style: buttonStyle.copyWith(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 12),
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? colors['text.primary'].withValues(
                        alpha: PircGeometry.disabledOpacity,
                      )
                    : colors['text.primary'],
              ),
              textStyle: WidgetStatePropertyAll(
                pircButtonLabel(
                  textTheme,
                )?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            onPressed: onDone,
            child: Text(l10n.potLookDone),
          ),
        ],
      ),
    );
  }
}

/// A labeled card section with an optional trailing summary and note.
class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.child,
    this.trailing,
    this.note,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: textTheme.labelMedium?.copyWith(
                    color: colors['text.secondary'],
                  ),
                ),
              ),
              if (trailing != null) Flexible(child: trailing!),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors['surface.layer'],
            borderRadius: BorderRadius.circular(PircRadius.lg),
          ),
          child: Padding(padding: const EdgeInsets.all(12), child: child),
        ),
        if (note != null && note!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              note!,
              style: textTheme.labelSmall?.copyWith(
                color: colors['text.muted'],
              ),
            ),
          ),
      ],
    );
  }
}

/// Randomize with a single-step undo of the last random pairing.
class _RandomPairingSection extends StatelessWidget {
  const _RandomPairingSection({
    required this.l10n,
    required this.canUndo,
    required this.onRandomize,
    required this.onUndo,
  });

  final AppLocalizations l10n;
  final bool canUndo;
  final VoidCallback onRandomize;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return _Section(
      title: l10n.potLookRandomPairingTitle,
      note: l10n.potLookRandomizeNote,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          Tooltip(
            message: l10n.potLookRandomizeHint,
            child: FilledButton.icon(
              key: const ValueKey('pot-look-randomize'),
              style: plainButtonStyle(context),
              onPressed: onRandomize,
              icon: const Icon(LucideIcons.dices, size: PircSize.iconRow),
              label: Text(l10n.potLookRandomize),
            ),
          ),
          if (canUndo)
            Tooltip(
              message: l10n.potLookUndoRandom,
              child: TextButton.icon(
                key: const ValueKey('pot-look-undo'),
                style: pircTextButtonStyle(colors, textTheme),
                onPressed: onUndo,
                icon: const Icon(LucideIcons.undo2, size: PircSize.iconRow),
                label: Text(l10n.potLookUndo),
              ),
            ),
        ],
      ),
    );
  }
}

/// The pinned preview that shrinks from 88 to 40 while the page scrolls.
class _PreviewHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _PreviewHeaderDelegate({
    required this.name,
    required this.look,
    required this.picture,
    required this.background,
    required this.border,
    required this.semanticLabel,
  });

  final String name;
  final PotLook look;
  final ImageProvider? picture;
  final Color background;
  final Color border;
  final String semanticLabel;

  @override
  double get minExtent => 76;

  @override
  double get maxExtent => 160;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final span = maxExtent - minExtent;
    final t = span <= 0 ? 1.0 : (shrinkOffset / span).clamp(0.0, 1.0);
    final diameter =
        _previewMaxDiameter - (_previewMaxDiameter - _previewMinDiameter) * t;
    final mode = switch (look.kind) {
      PotAppearance.colorKind => PotMode.solid,
      PotAppearance.imageKind => PotMode.image,
      _ => PotMode.creature,
    };
    final shape = mode == PotMode.creature
        ? (look.creature.shape ?? 'blob')
        : 'circle';
    final seed = mode == PotMode.creature ? look.creature.seed ?? 1 : 1;
    final swatch = (look.creature.swatch ?? 1).clamp(
      1,
      PircPot.paletteDefault.length,
    );
    final color = switch (mode) {
      PotMode.creature => PircPot.paletteDefault[swatch - 1],
      PotMode.solid =>
        PircPot.paletteMono[(look.color - 1).clamp(
          0,
          PircPot.paletteMono.length - 1,
        )],
      PotMode.image => PircPot.paletteDefault.first,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        border: Border(bottom: BorderSide(color: border)),
      ),
      child: Center(
        child: Semantics(
          image: true,
          label: semanticLabel,
          excludeSemantics: true,
          child: PircPotAvatar(
            key: const ValueKey('pot-look-preview'),
            name: name,
            statusLabel: '',
            color: color,
            diameter: diameter,
            surface: PotSurface.profile,
            shapeId: shape,
            seed: seed,
            mode: mode,
            image: mode == PotMode.image ? picture : null,
            showInitial: mode == PotMode.solid,
            excludeSemantics: true,
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _PreviewHeaderDelegate oldDelegate) =>
      oldDelegate.name != name ||
      oldDelegate.look != look ||
      oldDelegate.picture != picture ||
      oldDelegate.background != background ||
      oldDelegate.border != border ||
      oldDelegate.semanticLabel != semanticLabel;
}

/// A keyboard- and screen-reader-accessible source chip.
class _ModeChip extends StatefulWidget {
  const _ModeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ModeChip> createState() => _ModeChipState();
}

class _ModeChipState extends State<_ModeChip> {
  final _focusNode = FocusNode(debugLabel: 'pot-look-mode');
  bool _hover = false;
  bool _focus = false;
  bool _pressed = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _activate() => widget.onTap();

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final selected = widget.selected;
    final background = selected
        ? colors['action.primary']
        : _pressed
        ? colors['fill.hoverStrong']
        : _hover
        ? colors['fill.hoverStrong']
        : colors['fill.hover'];
    final foreground = selected
        ? colors['action.onPrimary']
        : colors['text.secondary'];
    return FocusableActionDetector(
      enabled: true,
      focusNode: _focusNode,
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      onShowHoverHighlight: (value) {
        if (_hover != value) setState(() => _hover = value);
      },
      onShowFocusHighlight: (value) {
        if (_focus != value) setState(() => _focus = value);
      },
      child: Semantics(
        button: true,
        enabled: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        label: widget.label,
        onTap: _activate,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activate,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedContainer(
            duration: policy.fadeDuration,
            curve: policy.fadeCurve,
            constraints: const BoxConstraints(
              minHeight: PircSize.touchTargetMin,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(PircRadius.pill),
              border: Border.all(
                color: _focus ? colors['accent.default'] : Colors.transparent,
                width: PircSize.strokeFocus,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (selected)
                  Icon(LucideIcons.check, size: 16, color: foreground),
                Text(
                  widget.label,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A 48 px hit target around a 32 px color swatch, with a selected ring and
/// check mark and a visible keyboard focus ring.
class _SwatchButton extends StatefulWidget {
  const _SwatchButton({
    super.key,
    required this.color,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  State<_SwatchButton> createState() => _SwatchButtonState();
}

class _SwatchButtonState extends State<_SwatchButton> {
  final _focusNode = FocusNode(debugLabel: 'pot-look-swatch');
  bool _focus = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _activate() => widget.onTap();

  Color _checkColor() {
    final background = widget.color;
    final luminance =
        0.299 * background.r + 0.587 * background.g + 0.114 * background.b;
    return luminance < PircPot.eyeLuminanceThreshold
        ? PircPot.eyeLight
        : PircPot.eyeDark;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final selected = widget.selected;
    final ringColor = _focus
        ? colors['accent.default']
        : selected
        ? colors['text.primary']
        : Colors.transparent;
    return FocusableActionDetector(
      enabled: true,
      focusNode: _focusNode,
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      onShowFocusHighlight: (value) {
        if (_focus != value) setState(() => _focus = value);
      },
      child: Semantics(
        button: true,
        enabled: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        label: widget.label,
        onTap: _activate,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activate,
          child: SizedBox.square(
            dimension: PircSize.touchTargetPreferred,
            child: Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: ringColor,
                    width: _focus ? PircSize.strokeFocus : 2,
                  ),
                ),
                padding: const EdgeInsets.all(2),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.color,
                    shape: BoxShape.circle,
                  ),
                  child: selected
                      ? Center(
                          child: Icon(
                            LucideIcons.check,
                            size: 16,
                            color: _checkColor(),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A shape picture with a selected inner frame and check mark. Used both in
/// the horizontal main strip and in the labeled grid sheet.
class _ShapeTile extends StatefulWidget {
  const _ShapeTile({
    super.key,
    required this.shapeId,
    required this.seed,
    required this.color,
    required this.selected,
    required this.label,
    required this.onTap,
    this.showLabel = false,
  });

  final String shapeId;
  final int seed;
  final Color color;
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final bool showLabel;

  @override
  State<_ShapeTile> createState() => _ShapeTileState();
}

class _ShapeTileState extends State<_ShapeTile> {
  final _focusNode = FocusNode(debugLabel: 'pot-look-shape');
  bool _hover = false;
  bool _focus = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _activate() => widget.onTap();

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final selected = widget.selected;
    final tile = FocusableActionDetector(
      enabled: true,
      focusNode: _focusNode,
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      onShowHoverHighlight: (value) {
        if (_hover != value) setState(() => _hover = value);
      },
      onShowFocusHighlight: (value) {
        if (_focus != value) setState(() => _focus = value);
      },
      child: Semantics(
        button: true,
        enabled: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        label: widget.label,
        onTap: _activate,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activate,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: widget.showLabel
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              Container(
                width: widget.showLabel ? double.infinity : 56,
                height: widget.showLabel ? 58 : 56,
                decoration: BoxDecoration(
                  color: selected
                      ? colors['accent.soft']
                      : _hover
                      ? colors['fill.hoverStrong']
                      : colors['fill.hover'],
                  borderRadius: BorderRadius.circular(PircRadius.md),
                  border: Border.all(
                    color: _focus
                        ? colors['accent.default']
                        : selected
                        ? colors['accent.default']
                        : Colors.transparent,
                    width: _focus ? PircSize.strokeFocus : 1.5,
                  ),
                ),
                padding: const EdgeInsets.all(4),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    _ShapePreview(
                      shapeId: widget.shapeId,
                      seed: widget.seed,
                      color: widget.color,
                      diameter: widget.showLabel ? 44 : 38,
                    ),
                    if (selected)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: colors['accent.default'],
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors['surface.layer'],
                              width: 1.5,
                            ),
                          ),
                          child: Icon(
                            LucideIcons.check,
                            size: 10,
                            color: colors['accent.on'],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.showLabel) ...[
                const SizedBox(height: 6),
                Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  style: textTheme.labelSmall?.copyWith(
                    color: selected
                        ? colors['text.primary']
                        : colors['text.secondary'],
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!widget.showLabel) {
      return ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: PircSize.touchTargetMin,
          minHeight: PircSize.touchTargetMin,
        ),
        child: tile,
      );
    }
    return tile;
  }
}

/// The formal painter's static preview of one shape.
class _ShapePreview extends StatelessWidget {
  const _ShapePreview({
    required this.shapeId,
    required this.seed,
    required this.color,
    required this.diameter,
  });

  final String shapeId;
  final int seed;
  final Color color;
  final double diameter;

  @override
  Widget build(BuildContext context) => PircPotAvatar(
    name: '',
    statusLabel: '',
    color: color,
    diameter: diameter,
    surface: PotSurface.history,
    shapeId: shapeId,
    seed: seed,
    mode: PotMode.creature,
    presentation: const PotPresentation(animate: false),
    naturalIdle: false,
    showInitial: false,
    excludeSemantics: true,
  );
}

/// The grid sheet with all twenty shapes and the random shape.
class _ShapeSheet extends StatelessWidget {
  const _ShapeSheet({
    required this.selected,
    required this.seed,
    required this.color,
    required this.onSelected,
  });

  final String selected;
  final int seed;
  final Color color;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 32;
        final columns = width < 280
            ? 3
            : width < 440
            ? 4
            : width < 620
            ? 5
            : 6;
        const spacing = 8.0;
        final tileWidth = (width - spacing * (columns - 1)) / columns;
        Widget group(String title, List<String> ids, {String? note}) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
              child: Text(
                title,
                style: textTheme.labelMedium?.copyWith(
                  color: colors['text.secondary'],
                ),
              ),
            ),
            Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final id in ids)
                  SizedBox(
                    width: tileWidth,
                    child: _ShapeTile(
                      key: ValueKey('pot-look-sheet-shape-$id'),
                      shapeId: id,
                      seed: id == PotAppearance.randomShape ? seed : 1,
                      color: color,
                      selected: selected == id,
                      label: _shapeLabel(l10n, id),
                      showLabel: true,
                      onTap: () => onSelected(id),
                    ),
                  ),
              ],
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
                child: Text(
                  note,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors['text.muted'],
                  ),
                ),
              ),
            const SizedBox(height: 16),
          ],
        );
        final basic = [
          for (final shape in PircPotGeometry.shapes)
            if (shape.kind == PircPotShapeKind.basic) shape.id,
        ];
        final special = [
          for (final shape in PircPotGeometry.shapes)
            if (shape.kind == PircPotShapeKind.special) shape.id,
        ];
        return SingleChildScrollView(
          key: const ValueKey('pot-look-shape-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              group(l10n.potLookShapeBasic, basic),
              group(l10n.potLookShapeSpecial, special),
              group(l10n.potLookShapeRandom, const [
                PotAppearance.randomShape,
              ], note: l10n.potLookShapeRandomHint),
            ],
          ),
        );
      },
    );
  }
}

String _shapeLabel(AppLocalizations l10n, String id) => switch (id) {
  'blob' => l10n.potLookShapeBlob,
  'circle' => l10n.potLookShapeCircle,
  'round' => l10n.potLookShapeRound,
  'pill' => l10n.potLookShapePill,
  'cloud' => l10n.potLookShapeCloud,
  'flower' => l10n.potLookShapeFlower,
  'scallop' => l10n.potLookShapeScallop,
  'star4' => l10n.potLookShapeStar4,
  'hexagon' => l10n.potLookShapeHexagon,
  'triangle' => l10n.potLookShapeTriangle,
  'drop' => l10n.potLookShapeDrop,
  'tilt' => l10n.potLookShapeTilt,
  'pot' => l10n.potLookShapePot,
  'pudding' => l10n.potLookShapePudding,
  'slime' => l10n.potLookShapeSlime,
  'ghost' => l10n.potLookShapeGhost,
  'sprout' => l10n.potLookShapeSprout,
  'apple' => l10n.potLookShapeApple,
  'gummy' => l10n.potLookShapeGummy,
  'cat' => l10n.potLookShapeCat,
  PotAppearance.randomShape => l10n.potLookShapeRandom,
  _ => id,
};

String _creatureColorLabel(AppLocalizations l10n, int swatch) =>
    switch (swatch) {
      1 => l10n.potLookColor1,
      2 => l10n.potLookColor2,
      3 => l10n.potLookColor3,
      4 => l10n.potLookColor4,
      5 => l10n.potLookColor5,
      6 => l10n.potLookColor6,
      7 => l10n.potLookColor7,
      8 => l10n.potLookColor8,
      _ => l10n.potLookColorSwatch(swatch),
    };

String _solidColorLabel(AppLocalizations l10n, int swatch) => switch (swatch) {
  1 => l10n.potLookSolidColor1,
  2 => l10n.potLookSolidColor2,
  3 => l10n.potLookSolidColor3,
  4 => l10n.potLookSolidColor4,
  5 => l10n.potLookSolidColor5,
  _ => l10n.potLookColorSwatch(swatch),
};
