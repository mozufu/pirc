import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'html_media_spec.dart';
import 'native_raster_images.dart';
import 'public_image.dart';
import 'render_host.dart';
import 'render_l10n.dart';
import 'render_theme.dart';

/// Whether remote images and media in a subtree load only after the user taps.
///
/// Chat messages, file previews, tool output and documents served by the
/// paired Gateway are untrusted content: a remote reference there must not
/// reach the network by merely being displayed. The default, with no policy in
/// scope, is therefore to hold remote content back. The one subtree that opts
/// out is a document the user navigated to on another origin, which is a page
/// of its own and runs under its own origin.
class NativeRemoteContentPolicy extends InheritedWidget {
  const NativeRemoteContentPolicy({
    super.key,
    required this.loadOnActivation,
    required super.child,
  });

  final bool loadOnActivation;

  static bool _openForTests = false;

  /// Test seam for suites that exercise the image and media loaders
  /// themselves. Only honored while assertions are enabled, so it cannot
  /// loosen the hold-back in a release build.
  static set debugOpenForTests(bool value) {
    assert(() {
      _openForTests = value;
      return true;
    }());
  }

  /// True when remote content under [context] must wait for the user.
  static bool holdsRemoteContent(BuildContext context) {
    final policy = context
        .dependOnInheritedWidgetOfExactType<NativeRemoteContentPolicy>();
    if (policy != null) return policy.loadOnActivation;
    return !_openForTests;
  }

  @override
  bool updateShouldNotify(NativeRemoteContentPolicy old) =>
      old.loadOnActivation != loadOnActivation;
}

/// A reference that would need the network: anything that is not inline
/// (`data:`) or a local object URL (`blob:`). No part of the URL's shape, path
/// or host earns an exemption.
bool nativeRemoteContentSource(Uri uri) =>
    uri.scheme != 'data' && uri.scheme != 'blob';

enum NativeRemoteContentKind { image, media }

/// Shows [builder] only once the user activated the placeholder, when the
/// policy in scope holds remote content back. Where the host opens remote
/// content in a browser tab ([RenderHost.remoteTab]), activating does that
/// instead, and [builder] is never called for held content.
///
/// The placeholder is a Flutter widget owned by the app. Document script,
/// markup, attributes, CSS and bridge arguments have no way to activate it;
/// only a pointer or accessibility action on this widget does. Nothing is
/// requested for the source before that: the builder (which starts the load)
/// is not even called.
class NativeRemoteContentGate extends StatefulWidget {
  const NativeRemoteContentGate({
    super.key,
    required this.source,
    required this.builder,
    this.alt,
    this.kind = NativeRemoteContentKind.image,
  });

  /// The reference as written in the content, resolved or not.
  final String source;
  final String? alt;
  final NativeRemoteContentKind kind;
  final WidgetBuilder builder;

  @override
  State<NativeRemoteContentGate> createState() =>
      _NativeRemoteContentGateState();
}

class _NativeRemoteContentGateState extends State<NativeRemoteContentGate> {
  bool _activated = false;

  @override
  void didUpdateWidget(covariant NativeRemoteContentGate old) {
    super.didUpdateWidget(old);
    // A different source is different content and needs its own activation.
    if (old.source != widget.source) _activated = false;
  }

  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    if (_activated || !NativeRemoteContentPolicy.holdsRemoteContent(context)) {
      return widget.builder(context);
    }
    final tab = RenderHost.of(context).remoteTab;
    if (tab != null) {
      return _tabPlaceholder(
        tab,
        [widget.source],
        alt: widget.alt,
        kind: widget.kind,
      );
    }
    return NativeRemoteContentPlaceholder(
      source: widget.source,
      alt: widget.alt,
      kind: widget.kind,
      onActivate: () => setState(() => _activated = true),
    );
  }
}

/// The stand-in that opens the first of [sources] content may reach, or says
/// that none can be opened.
Widget _tabPlaceholder(
  RenderRemoteTab tab,
  List<String> sources, {
  required NativeRemoteContentKind kind,
  String? alt,
}) {
  for (final source in sources) {
    final address = tab.address(source);
    if (address == null) continue;
    return NativeRemoteContentPlaceholder(
      // The host shown is the one the tab opens, not the one the text reads
      // like.
      source: address.toString(),
      alt: alt,
      kind: kind,
      action: NativeRemoteContentAction.openTab,
      onActivate: () => tab.open(address),
    );
  }
  return NativeRemoteContentPlaceholder(
    source: sources.first,
    alt: alt,
    kind: kind,
    action: NativeRemoteContentAction.refused,
  );
}

/// `<audio>` and `<video>` of content where the host has no player (the Web
/// and macOS builds): a placeholder, which opens the address in a browser tab
/// where the host can. Nothing is requested for it here. Media inside a
/// fetched document is left to that document.
Widget? nativeLinkedMedia(
  RenderDocumentScope? scope,
  NativeHtmlMediaSpec spec,
  Map<String, String> styles, {
  String? baseUrl,
  Object? accountIdentity,
}) {
  if (scope != null || spec.candidates.isEmpty) return null;
  return _NativeLinkedMedia([
    for (final candidate in spec.candidates)
      if (!candidate.url.trimLeft().toLowerCase().startsWith('data:'))
        candidate.url,
  ]);
}

class _NativeLinkedMedia extends StatelessWidget {
  const _NativeLinkedMedia(this.sources);

  /// The remote candidates, in the element's order; empty when it has only
  /// inline data.
  final List<String> sources;

  @override
  Widget build(BuildContext context) {
    final tab = RenderHost.of(context).remoteTab;
    if (tab != null && sources.isNotEmpty) {
      return _tabPlaceholder(tab, sources, kind: NativeRemoteContentKind.media);
    }
    return NativeRemoteContentPlaceholder(
      source: sources.isEmpty ? null : sources.first,
      kind: NativeRemoteContentKind.media,
      action: NativeRemoteContentAction.unplayable,
    );
  }
}

/// Where a remote reference points, as shown to the user before it is fetched.
({String where, String detail}) nativeRemoteContentOrigin(String source) {
  final uri = Uri.tryParse(source.trim());
  if (uri != null && uri.hasAuthority && uri.host.isNotEmpty) {
    final port = uri.hasPort ? ':${uri.port}' : '';
    return (where: '${uri.host}$port', detail: source.trim());
  }
  return (where: tr("this server"), detail: source.trim());
}

/// What activating a placeholder does.
enum NativeRemoteContentAction {
  /// Loads the content in place.
  load,

  /// Opens the address in a new browser tab.
  openTab,

  /// Nothing: content may not open this address.
  refused,

  /// Nothing: this build has no player for the media.
  unplayable,
}

/// The inert stand-in for a remote image or media element.
class NativeRemoteContentPlaceholder extends StatelessWidget {
  const NativeRemoteContentPlaceholder({
    super.key,
    required this.source,
    this.onActivate,
    this.alt,
    this.kind = NativeRemoteContentKind.image,
    this.action = NativeRemoteContentAction.load,
  });

  /// The address shown; null when there is none to show.
  final String? source;
  final String? alt;
  final NativeRemoteContentKind kind;
  final NativeRemoteContentAction action;

  /// Null when [action] does nothing.
  final VoidCallback? onActivate;

  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    final theme = Theme.of(context);
    final colors = theme.extension<RenderColors>();
    Color token(String name, Color fallback) =>
        colors?.values[name] ?? fallback;
    final primary = token('text.primary', theme.colorScheme.onSurface);
    final secondary = token(
      'text.secondary',
      theme.colorScheme.onSurfaceVariant,
    );
    final border = token('border.default', theme.dividerColor);
    final origin = source == null ? null : nativeRemoteContentOrigin(source!);
    // A refused address has no host to decide about: the address and the
    // reason say it.
    final label = origin == null || action == NativeRemoteContentAction.refused
        ? null
        : kind == NativeRemoteContentKind.image
        ? tr("Remote image from {0}", [origin.where])
        : tr("Remote media from {0}", [origin.where]);
    final line = switch (action) {
      NativeRemoteContentAction.load => tr("Tap to load"),
      NativeRemoteContentAction.openTab => tr("Tap to open in a new tab"),
      NativeRemoteContentAction.refused => tr(
        "This address cannot be opened here",
      ),
      NativeRemoteContentAction.unplayable => tr(
        "This media cannot be played here.",
      ),
    };
    final tappable = onActivate != null;
    final description = (alt ?? '').trim();
    final detail = origin == null
        ? null
        : origin.detail.length > 120
        ? '${origin.detail.substring(0, 117)}...'
        : origin.detail;
    return Semantics(
      container: true,
      button: tappable,
      label: [
        if (description.isNotEmpty) description,
        ?label,
        if (!tappable) line,
      ].join('. '),
      hint: tappable ? line : null,
      onTap: onActivate,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, minHeight: 48),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const ValueKey('remote-content-placeholder'),
            borderRadius: BorderRadius.circular(8),
            onTap: onActivate,
            child: Ink(
              decoration: BoxDecoration(
                border: Border.all(color: border),
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      kind == NativeRemoteContentKind.image
                          ? LucideIcons.image
                          : LucideIcons.circlePlay,
                      size: 18,
                      color: secondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (description.isNotEmpty)
                          Text(
                            description,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, color: primary),
                          ),
                        if (label != null)
                          Text(
                            label,
                            // A tab leaves the app: the whole host shows,
                            // however long it is.
                            maxLines:
                                action == NativeRemoteContentAction.openTab
                                ? null
                                : 1,
                            overflow:
                                action == NativeRemoteContentAction.openTab
                                ? null
                                : TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: primary,
                            ),
                          ),
                        if (detail != null)
                          Text(
                            detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: secondary),
                          ),
                        Text(
                          line,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tappable
                                ? theme.colorScheme.primary
                                : secondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The in-line image builder used when a Markdown surface is given none: the
/// same hold-back applies, and nothing here can be configured by content.
Widget nativeHeldMarkdownImage(Uri uri, String? title, String? alt) {
  if (!nativeRemoteContentSource(uri)) {
    final data = uri.scheme == 'data' ? uri.data : null;
    if (data != null && data.mimeType.startsWith('image/')) {
      return NativeMemoryImage(
        data.contentAsBytes(),
        data.mimeType,
        semanticLabel: alt,
        errorBuilder: (_, _, _) => Text(alt ?? ''),
      );
    }
    return Text(alt ?? '');
  }
  if (uri.scheme != '' && uri.scheme != 'http' && uri.scheme != 'https') {
    return Text(alt ?? '');
  }
  return NativeRemoteContentGate(
    source: uri.toString(),
    alt: alt,
    builder: (_) => NativeRemoteImage(uri.toString(), alt: alt),
  );
}

/// A remote picture. One that failed to load says so, and a tap loads it
/// again.
class NativeRemoteImage extends StatefulWidget {
  const NativeRemoteImage(this.url, {super.key, this.scale = 1, this.alt});

  final String url;
  final double scale;
  final String? alt;

  @override
  State<NativeRemoteImage> createState() => _NativeRemoteImageState();
}

class _NativeRemoteImageState extends State<NativeRemoteImage> {
  int _attempt = 0;

  Future<void> _retry(ImageProvider<Object> image) async {
    await image.evict();
    if (mounted) setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) {
    final image = publicNetworkImage(widget.url, scale: widget.scale);
    final alt = widget.alt ?? '';
    return Image(
      key: ValueKey((widget.url, _attempt)),
      image: image,
      semanticLabel: widget.alt,
      errorBuilder: (context, _, _) => InkWell(
        onTap: () => _retry(image),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            [if (alt.isNotEmpty) alt, tr("Tap to try again")].join(' · '),
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        ),
      ),
    );
  }
}
