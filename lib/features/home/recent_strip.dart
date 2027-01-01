import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../shell.dart';
import '../../widgets/common.dart';
import '../downloads/downloads_actions.dart';
import '../queue/download_manager.dart';

/// The last few downloads, as rows, so Home is useful on the 100th visit too.
class RecentStrip extends ConsumerWidget {
  const RecentStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(completedDownloadsProvider).take(3).toList();
    if (recent.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(context.l10n.homeRecent,
              style: theme.textTheme.titleMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
        TextButton(
          onPressed: () => ref.read(tabProvider.notifier).go(AppTab.downloads),
          child: Text(context.l10n.homeSeeAll),
        ),
      ]),
      const SizedBox(height: 4),
      for (final item in recent)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: MediaThumb(
            url: item.meta.thumbnail,
            width: 88,
            radius: 12,
            icon: kindIcon(item.spec),
          ),
          title: Text(item.title,
              textDirection: contentDirection(item.title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          subtitle: Text(
            [
              if (item.meta.uploader != null) item.meta.uploader!,
              context.fmt.relative(item.finishedAt ?? item.createdAt),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => DownloadsActions.open(context, ref, item),
        ),
    ]);
  }
}
