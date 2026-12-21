import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Focused board for F §5.10: invalid input at rest, at the -6 px shake frame
/// and under reduced motion, plus a needs-attention row at rest, at the
/// 250 ms flash peak and with reduced/off motion.
class FeedbackMotionGallery extends StatefulWidget {
  const FeedbackMotionGallery({super.key, required this.zh});

  final bool zh;

  @override
  State<FeedbackMotionGallery> createState() => FeedbackMotionGalleryState();
}

class FeedbackMotionGalleryState extends State<FeedbackMotionGallery> {
  final _invalidShake = PircInvalidShakeController();
  final _invalidReduced = PircInvalidShakeController();
  final _attentionActive = ValueNotifier<bool>(false);

  void startAttention() => _attentionActive.value = true;

  void startInvalid() {
    _invalidShake.shake();
    _invalidReduced.shake();
  }

  @override
  void dispose() {
    _invalidShake.dispose();
    _invalidReduced.dispose();
    _attentionActive.dispose();
    super.dispose();
  }

  Widget _caption(BuildContext context, String text) {
    final colors = PircColorTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          height: 15 / 11.5,
          fontWeight: FontWeight.w600,
          color: colors['text.muted'],
        ),
      ),
    );
  }

  Widget _invalidField(
    BuildContext context, {
    required Key shakeKey,
    required PircInvalidShakeController? controller,
  }) {
    final zh = widget.zh;
    return PircInvalidShake(
      controller: controller,
      transformKey: shakeKey,
      child: TextField(
        key: ValueKey('feedback-field-${shakeKey.toString()}'),
        readOnly: true,
        decoration: InputDecoration(
          labelText: zh ? '裝置名稱' : 'Device name',
          errorText: zh
              ? '名稱需為 1 至 60 個字元。'
              : 'A name must be 1 to 60 characters.',
        ),
      ),
    );
  }

  Widget _attentionRow(
    BuildContext context, {
    required Key backgroundKey,
    required bool active,
  }) {
    final zh = widget.zh;
    final colors = PircColorTokens.of(context);
    final muted = colors['text.muted'];
    final secondary = colors['text.secondary'];
    return PircAttentionFlash(
      active: active,
      backgroundKey: backgroundKey,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: zh ? '檢查 nightly 測試' : 'Check the nightly test',
                          style: TextStyle(
                            fontSize: 15,
                            height: 20 / 15,
                            fontWeight: FontWeight.w600,
                            color: colors['text.primary'],
                          ),
                        ),
                        TextSpan(
                          text: zh ? '  來自 Tester' : '  From Tester',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 18 / 12.5,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    zh
                        ? 'CI-runner · 等你的回答'
                        : 'CI-runner · Waiting for your answer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 18 / 14,
                      color: secondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '10:42',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 16 / 12.5,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 4),
                NeedsYouIcon(zh ? '待你' : 'Needs you'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String text) {
    final colors = PircColorTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          height: 18 / 13,
          fontWeight: FontWeight.w600,
          color: colors['text.secondary'],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final colors = PircColorTokens.of(context);
    const invalidRestKey = ValueKey('invalid-rest');
    const invalidShakeKey = ValueKey('invalid-shake');
    const invalidReducedKey = ValueKey('invalid-reduced');
    const attentionRestKey = ValueKey('attention-rest');
    const attentionFlashKey = ValueKey('attention-flash');
    const attentionReducedKey = ValueKey('attention-reduced');
    return ColoredBox(
      color: colors['surface.page'],
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  zh ? '回饋動效' : 'Feedback motion',
                  style: TextStyle(
                    fontSize: 20,
                    height: 28 / 20,
                    fontWeight: FontWeight.w600,
                    color: colors['text.primary'],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  zh
                      ? 'F §5.10 無效輸入搖動與待你項目背景閃爍'
                      : 'F §5.10 invalid shake and needs-attention flash',
                  style: TextStyle(
                    fontSize: 13,
                    height: 18 / 13,
                    color: colors['text.secondary'],
                  ),
                ),
                const SizedBox(height: 18),
                _sectionLabel(
                  context,
                  zh
                      ? '無效輸入 · 紅框與錯誤文字'
                      : 'Invalid input - red border and error',
                ),
                _caption(context, zh ? '靜止' : 'Rest'),
                _invalidField(
                  context,
                  shakeKey: invalidRestKey,
                  controller: null,
                ),
                const SizedBox(height: 12),
                _caption(
                  context,
                  zh ? '搖動 · 120 ms 時 -6 px' : 'Shake - -6 px at 120 ms',
                ),
                _invalidField(
                  context,
                  shakeKey: invalidShakeKey,
                  controller: _invalidShake,
                ),
                const SizedBox(height: 12),
                PircMotionScope(
                  preference: PircMotionPreference.reduced,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _caption(
                        context,
                        zh
                            ? '減少動態 · 只留紅框與文字'
                            : 'Reduced motion - border and text only',
                      ),
                      _invalidField(
                        context,
                        shakeKey: invalidReducedKey,
                        controller: _invalidReduced,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Divider(height: 1, color: colors['line.default']),
                const SizedBox(height: 16),
                _sectionLabel(
                  context,
                  zh
                      ? '待你項目 · 新狀態閃爍一次'
                      : 'Needs attention - one flash on a new state',
                ),
                _caption(
                  context,
                  zh
                      ? '靜止 · 初始已待你不會重播'
                      : 'Rest - already waiting on first build',
                ),
                _attentionRow(
                  context,
                  backgroundKey: attentionRestKey,
                  active: true,
                ),
                const SizedBox(height: 12),
                _caption(
                  context,
                  zh
                      ? '閃爍 · 250 ms 高峰 accent.soft'
                      : 'Flash - accent.soft peak at 250 ms',
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: _attentionActive,
                  builder: (context, active, _) => _attentionRow(
                    context,
                    backgroundKey: attentionFlashKey,
                    active: active,
                  ),
                ),
                const SizedBox(height: 12),
                PircMotionScope(
                  preference: PircMotionPreference.off,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _caption(
                        context,
                        zh
                            ? '減少／關閉 · 直接停在靜止背景'
                            : 'Reduced / off - shows rest background',
                      ),
                      _attentionRow(
                        context,
                        backgroundKey: attentionReducedKey,
                        active: true,
                      ),
                    ],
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
