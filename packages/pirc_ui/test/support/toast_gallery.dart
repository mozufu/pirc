import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The shared ink-pill success notice in short and long (wrapping) forms.
class ToastGallery extends StatelessWidget {
  const ToastGallery({super.key, required this.zh});

  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return ColoredBox(
      color: colors['surface.page'],
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.gutterPhone,
              vertical: PircSpacing.stackXl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: PircSize.snackbarWidth,
                  ),
                  child: PircToast(message: zh ? '已複製。' : 'Copied.'),
                ),
                const SizedBox(height: PircSpacing.stackLg),
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: PircSize.snackbarWidth,
                  ),
                  child: PircToast(
                    message: zh
                        ? '已儲存裝置名稱。之後的工作階段會使用新名稱。'
                        : 'Device name saved. Future sessions use the new name.',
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
