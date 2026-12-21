import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The four `d-banner` kinds with icon, inline lead, supplementary paragraph,
/// two wrapping actions and a separate dismiss button, at one width.
class StatusBannerGallery extends StatelessWidget {
  const StatusBannerGallery({super.key, required this.zh});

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
            padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackLg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PircStatusBanner(
                  kind: PircStatusBannerKind.normal,
                  icon: Icon(
                    LucideIcons.cloudOff,
                    color: colors['text.secondary'],
                  ),
                  title: zh ? '離線。' : 'Offline.',
                  message: zh
                      ? ' 目前顯示的內容可能不是最新，草稿會保留。'
                      : ' What you see may be out of date; your draft is kept.',
                ),
                PircStatusBanner(
                  kind: PircStatusBannerKind.info,
                  icon: Icon(LucideIcons.info, color: colors['accent.onSoft']),
                  title: zh ? '切換主機中' : 'Switching hosts',
                  message: zh ? ' 草稿會保留。' : ' Your draft is kept.',
                  detail: zh
                      ? '舊主機的權限正在撤銷，完成後才會在新主機開始工作。'
                      : 'Old permissions are being revoked before work starts '
                            'on the new host.',
                ),
                PircStatusBanner(
                  key: const Key('warning-banner'),
                  kind: PircStatusBannerKind.warning,
                  icon: Icon(
                    LucideIcons.triangleAlert,
                    color: colors['text.warning'],
                  ),
                  title: zh ? '等待 Laptop 確認' : 'Waiting for Laptop',
                  detail: zh
                      ? 'Laptop 目前離線，無法確認舊工作已停止。確認前不會在 CI-runner 開始新工作。'
                      : 'Laptop is offline, so pirc cannot confirm the old work '
                            'stopped. Nothing starts on CI-runner until it does.',
                  actions: [
                    TextButton(
                      onPressed: () {},
                      child: Text(zh ? '查看版本資訊' : 'View release'),
                    ),
                    TextButton(
                      onPressed: () {},
                      child: Text(zh ? '重新載入此頁面' : 'Reload this page'),
                    ),
                  ],
                  onDismiss: () {},
                  dismissTooltip: zh ? '隱藏公告' : 'Hide advisory',
                ),
                PircStatusBanner(
                  kind: PircStatusBannerKind.danger,
                  icon: Icon(
                    LucideIcons.circleX,
                    color: colors['status.danger'],
                  ),
                  title: zh ? '連不到 Gateway' : 'Cannot reach Gateway',
                  detail: zh
                      ? '顯示的是快取內容，可能不是最新。'
                      : 'Showing cached content, which may not be current.',
                  actions: [
                    TextButton(
                      onPressed: () {},
                      child: Text(zh ? '重試' : 'Retry'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
