import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/browser_bridge.dart';
import '../../data/providers.dart';
import '../../l10n/l10n.dart';
import '../../widgets/common.dart';

/// Settings for the loopback API used by the CLI and MCP server.
class AutomationApiCard extends ConsumerWidget {
  const AutomationApiCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final api = ref.watch(automationApiProvider);
    final l = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final token = s.automationToken ?? '';

    return Column(children: [
      SwitchListTile(
        secondary: const Icon(Icons.smart_toy_outlined),
        title: Text(l.settingsAutomationEnabled),
        subtitle: Text(l.settingsAutomationEnabledSubtitle),
        value: s.automationEnabled,
        onChanged: (v) {
          notifier.update((cur) => cur.copyWith(
                automationEnabled: v,
                automationToken: () => cur.automationToken ?? newBridgeToken(),
              ));
        },
      ),
      if (s.automationEnabled)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: ValueListenableBuilder<bool>(
              valueListenable: api.running,
              builder: (context, running, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(
                      running
                          ? Icons.check_circle_rounded
                          : Icons.error_outline_rounded,
                      size: 18,
                      color: running ? scheme.primary : scheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        running
                            ? l.settingsBrowserListening('${s.automationPort}')
                            : l.settingsBrowserNotListening('${s.automationPort}'),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: Text(l.settingsAutomationToken,
                          style: theme.textTheme.labelLarge),
                    ),
                    TextButton.icon(
                      onPressed: token.isEmpty
                          ? null
                          : () {
                              Clipboard.setData(ClipboardData(text: token));
                              showSnack(context, l.settingsBrowserTokenCopied);
                            },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: Text(l.settingsBrowserCopyToken),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  SelectableText(
                    token,
                    textDirection: TextDirection.ltr,
                    style: monoStyle.copyWith(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l.settingsAutomationHint,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
    ]);
  }
}
