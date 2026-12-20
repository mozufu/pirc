import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

class _Part {
  const _Part(this.text, {this.colorToken, this.weight});

  final String text;
  final String? colorToken;
  final FontWeight? weight;
}

class _Sample {
  const _Sample({
    required this.status,
    required this.title,
    required this.parts,
  });

  final ResultStatus status;
  final String title;
  final List<_Part> parts;
}

const _statusLabels = <(ResultStatus, String, String)>[
  (ResultStatus.running, 'Running', '執行中'),
  (ResultStatus.completed, 'Completed', '已完成'),
  (ResultStatus.partial, 'Partial', '部分完成'),
  (ResultStatus.failed, 'Failed', '失敗'),
  (ResultStatus.stopping, 'Stopping', '停止中'),
  (ResultStatus.cancelled, 'Stopped', '已停止'),
  (ResultStatus.needsInput, 'Needs you', '等你確認'),
  (ResultStatus.unknown, 'Unknown', '不明'),
];

/// A compact board of every UX-07 result row at one width, for visual review
/// against docs/design/screenshots/F-手機 06, 07 and 12. Running marks are
/// sampled at a quarter lap by the golden test's fixed pump.
class ResultIndicatorGallery extends StatelessWidget {
  const ResultIndicatorGallery({super.key, required this.zh});

  final bool zh;

  List<_Sample> _samples() {
    final work = zh ? '重跑 #412 測試' : 'Rerun #412 tests';
    return [
      _Sample(
        status: ResultStatus.running,
        title: work,
        parts: [_Part(zh ? '執行中 · pirc · ci.yml' : 'Running · pirc · ci.yml')],
      ),
      _Sample(
        status: ResultStatus.completed,
        title: work,
        parts: [_Part(zh ? '32 通過 · 2 分 14 秒' : '32 passed · 2m 14s')],
      ),
      _Sample(
        status: ResultStatus.partial,
        title: work,
        parts: [
          _Part(zh ? '32 通過' : '32 passed'),
          _Part(
            zh ? '3 失敗' : '3 failed',
            colorToken: 'status.danger',
            weight: FontWeight.w600,
          ),
          _Part(zh ? '2 分 14 秒' : '2m 14s'),
        ],
      ),
      _Sample(
        status: ResultStatus.failed,
        title: work,
        parts: [
          _Part(zh ? '3 個測試逾時' : '3 tests timed out'),
          _Part(zh ? '開啟工作' : 'Open work', colorToken: 'accent.default'),
        ],
      ),
      _Sample(
        status: ResultStatus.stopping,
        title: work,
        parts: [_Part(zh ? '停止中… 等待主機確認' : 'Stopping… waiting for host')],
      ),
      _Sample(
        status: ResultStatus.cancelled,
        title: work,
        parts: [_Part(zh ? '完成前已停止' : 'Stopped before finishing')],
      ),
      _Sample(
        status: ResultStatus.needsInput,
        title: zh ? '合併 #409' : 'Merge #409',
        parts: [
          _Part(zh ? '等你核准' : 'Waiting for your approval'),
          _Part(zh ? '查看' : 'Review', colorToken: 'accent.default'),
        ],
      ),
      _Sample(
        status: ResultStatus.unknown,
        title: zh ? '更新相依套件' : 'Update dependencies',
        parts: [
          _Part(zh ? '結果不明' : 'Result unknown'),
          _Part(zh ? '確認狀態' : 'Check status', colorToken: 'accent.default'),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final samples = _samples();
    return ColoredBox(
      color: colors['surface.page'],
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final gutter = constraints.maxWidth < 600 ? 16.0 : 24.0;
              final innerWidth = constraints.maxWidth - gutter * 2;
              final columns = innerWidth >= 560 ? 2 : 1;
              final cardWidth = columns == 2
                  ? (innerWidth - 12) / 2
                  : innerWidth;
              return Padding(
                padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zh ? '工作結果' : 'Work results',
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
                          ? 'UX-07 結果指示器 · 進度圈取一圈的 0.25'
                          : 'UX-07 result indicator · running ring at 0.25 lap',
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        color: colors['text.secondary'],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final sample in samples)
                          SizedBox(
                            width: cardWidth,
                            child: _ResultSampleCard(sample: sample),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Divider(height: 1, color: colors['line.default']),
                    const SizedBox(height: 16),
                    Text(
                      zh ? '狀態符號' : 'Marks',
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        fontWeight: FontWeight.w600,
                        color: colors['text.secondary'],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 18,
                      runSpacing: 10,
                      children: [
                        for (final (status, en, cn) in _statusLabels)
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ResultIndicator(status: status),
                              const SizedBox(height: 4),
                              Text(
                                zh ? cn : en,
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 14 / 11,
                                  color: colors['text.muted'],
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ResultSampleCard extends StatelessWidget {
  const _ResultSampleCard({required this.sample});

  final _Sample sample;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final spans = <InlineSpan>[];
    for (var index = 0; index < sample.parts.length; index++) {
      if (index > 0) {
        spans.add(
          TextSpan(
            text: ' · ',
            style: TextStyle(color: colors['text.muted']),
          ),
        );
      }
      final part = sample.parts[index];
      spans.add(
        TextSpan(
          text: part.text,
          style: TextStyle(
            color: colors[part.colorToken ?? 'text.secondary'],
            fontWeight: part.weight,
          ),
        ),
      );
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors['line.default']),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: ResultIndicator(status: sample.status),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sample.title,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 20 / 14.5,
                    fontWeight: FontWeight.w600,
                    color: colors['text.primary'],
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(children: spans),
                  style: const TextStyle(fontSize: 13, height: 18 / 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
