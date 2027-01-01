import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform_actions.dart';
import '../../core/theme/theme.dart';
import '../../data/providers.dart';
import '../../l10n/l10n.dart';
import '../../widgets/shapes.dart';

class AppUpdateCard extends ConsumerWidget {
  const AppUpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(appUpdateProvider);
    final l = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return update.when(
      loading: () => ListTile(
        leading: const Icon(Icons.system_update_alt_rounded),
        title: Text(l.settingsAppUpdate),
        subtitle: Text(l.settingsAppUpdateChecking),
        trailing: const Padding(
          padding: EdgeInsets.all(8),
          child: MorphingLoader(size: 20),
        ),
      ),
      error: (_, _) => ListTile(
        leading: Icon(Icons.sync_problem_rounded, color: scheme.error),
        title: Text(l.settingsAppUpdate),
        subtitle: Text(l.settingsAppUpdateFailed),
        trailing: IconButton(
          tooltip: l.settingsAppUpdateRetry,
          onPressed: () => ref.invalidate(appUpdateProvider),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ),
      data: (u) => u.available
          ? Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Container(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd + 4),
                ),
                child: Row(children: [
                  Icon(Icons.new_releases_rounded,
                      color: scheme.onPrimaryContainer),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.settingsAppUpdateAvailable(u.latest),
                          style: theme.textTheme.titleSmall
                              ?.copyWith(color: scheme.onPrimaryContainer),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l.settingsAppUpdateCurrent(u.current),
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: scheme.onPrimaryContainer),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: () => PlatformActions.openLink(u.url),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                    ),
                    child: Text(l.settingsAppUpdateOpen),
                  ),
                ]),
              ),
            )
          : ListTile(
              leading: Icon(Icons.verified_rounded, color: scheme.primary),
              title: Text(l.settingsAppUpdate),
              subtitle: Text(l.settingsAppUpdateUpToDate(u.current)),
              trailing: IconButton(
                tooltip: l.settingsAppUpdateRetry,
                onPressed: () => ref.invalidate(appUpdateProvider),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ),
    );
  }
}
