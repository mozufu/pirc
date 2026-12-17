import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../web_cjk_fonts.dart';

/// The native language name `繁體中文`. On the Web it asks the shared CJK
/// fallback to load the three slices this label needs; the theme then renders
/// it with the same fallback as the rest of the app.
class TraditionalChineseLabel extends ConsumerStatefulWidget {
  const TraditionalChineseLabel(this.text, {super.key});

  final String text;

  @override
  ConsumerState<TraditionalChineseLabel> createState() =>
      _TraditionalChineseLabelState();
}

class _TraditionalChineseLabelState
    extends ConsumerState<TraditionalChineseLabel> {
  @override
  void initState() {
    super.initState();
    if (ref.read(webFontFallbackEnabledProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(webCjkFontsProvider.notifier).ensureLabel();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(webFontFallbackEnabledProvider)) return Text(widget.text);
    final fonts = ref.watch(webCjkFontsProvider);
    if (fonts.labelReady || fonts.labelFailed) return Text(widget.text);
    return Semantics(
      label: widget.text,
      child: const ExcludeSemantics(child: SizedBox(width: 64, height: 20)),
    );
  }
}
