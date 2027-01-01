import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/browser_bridge.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/theme.dart';
import '../../data/providers.dart';
import '../../l10n/l10n.dart';
import '../../widgets/common.dart';

/// Settings for the loopback receiver used by the browser extension.
class BrowserBridgeCard extends ConsumerWidget {
  const BrowserBridgeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final bridge = ref.watch(browserBridgeProvider);
    final l = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final token = s.browserBridgeToken ?? '';

    return Column(children: [
      SwitchListTile(
        secondary: const Icon(Icons.extension_rounded),
        title: Text(l.settingsBrowserEnabled),
        subtitle: Text(l.settingsBrowserEnabledSubtitle),
        value: s.browserBridgeEnabled,
        onChanged: (v) {
          notifier.update((cur) => cur.copyWith(
                browserBridgeEnabled: v,
                browserBridgeToken: () =>
                    cur.browserBridgeToken ?? newBridgeToken(),
              ));
        },
      ),
      AnimatedSize(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.spatial,
        alignment: Alignment.topCenter,
        child: !s.browserBridgeEnabled
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: ValueListenableBuilder<bool>(
                  valueListenable: bridge.running,
                  builder: (context, running, _) => Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: running
                          ? scheme.surfaceContainerHigh
                          : scheme.errorContainer.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd + 4),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(
                            running
                                ? Icons.check_circle_rounded
                                : Icons.error_outline_rounded,
                            size: 18,
                            color: running
                                ? scheme.primary
                                : scheme.onErrorContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              running
                                  ? l.settingsBrowserListening(
                                      '${s.browserBridgePort}')
                                  : l.settingsBrowserNotListening(
                                      '${s.browserBridgePort}'),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: running
                                    ? scheme.onSurface
                                    : scheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 14),
                        Row(children: [
                          Expanded(
                            child: Text(
                              l.settingsBrowserToken,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: running
                                    ? scheme.onSurfaceVariant
                                    : scheme.onErrorContainer,
                              ),
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: token.isEmpty
                                ? null
                                : () {
                                    Clipboard.setData(
                                        ClipboardData(text: token));
                                    showSnack(
                                        context, l.settingsBrowserTokenCopied);
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: running
                                  ? null
                                  : scheme.surface.withValues(alpha: 0.78),
                              foregroundColor:
                                  running ? null : scheme.onErrorContainer,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 8),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: Text(l.settingsBrowserCopyToken),
                          ),
                        ]),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.72),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusSm),
                          ),
                          child: SelectableText(
                            token,
                            textDirection: TextDirection.ltr,
                            style: monoStyle.copyWith(fontSize: 13),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          l.settingsBrowserHint,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: running
                                ? scheme.onSurfaceVariant
                                : scheme.onErrorContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    ]);
  }
}
