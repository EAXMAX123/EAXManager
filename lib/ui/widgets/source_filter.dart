import 'package:flutter/material.dart';

import '../../source/comic_source.dart';
import '../../source/source_selection.dart';
import '../../state/app_services.dart';

class SourceFilter extends StatelessWidget {
  const SourceFilter({super.key, required this.onChanged});
  final Future<void> Function(List<String>) onChanged;

  @override
  Widget build(BuildContext context) {
    final app = AppServices.I;
    final sources = app.sources.all;
    return ValueListenableBuilder(
      valueListenable: app.settings,
      builder: (context, settings, _) {
        final chosen = SourceSelection.fromSaved(
          doujinSources: {
            for (final s in sources)
              if (!mangaSourceNames.containsKey(s.key)) s.key: s.name,
          },
          mangaSources: {
            for (final s in sources)
              if (mangaSourceNames.containsKey(s.key)) s.key: s.name,
          },
          savedKeys: settings.enabledSources,
        );
        final m = chosen.selectedCount(SourceGroup.manga);
        final d = chosen.selectedCount(SourceGroup.doujin);
        final group = d == 0
            ? '漫画'
            : m == 0
            ? '本子'
            : m + d == sources.length
            ? '全部'
            : '混合';
        return TextButton.icon(
          icon: const Icon(Icons.tune_rounded, size: 18),
          label: Text('来源 · $group'),
          onPressed: () async {
            FocusScope.of(context).unfocus();
            final next = await showModalBottomSheet<List<String>>(
              context: context,
              useSafeArea: true,
              isScrollControlled: true,
              constraints: const BoxConstraints(maxWidth: 520),
              builder: (_) => SourceSelectionSheet(initial: chosen),
            );
            if (next == null || !context.mounted) return;
            final current = settings.enabledSources;
            if (next.length != current.length ||
                !next.every(current.contains)) {
              await onChanged(next);
            }
          },
        );
      },
    );
  }
}

class SourceSelectionSheet extends StatefulWidget {
  const SourceSelectionSheet({super.key, required this.initial});
  final SourceSelection initial;
  @override
  State<SourceSelectionSheet> createState() => _SourceSelectionSheetState();
}

class _SourceSelectionSheetState extends State<SourceSelectionSheet> {
  late SourceSelection value = widget.initial;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final count = value.selectedKeys.length;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '搜索来源 · $count',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(context, value.toSavedKeys()),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  for (final option in const [
                    (SourceGroup.manga, '仅漫画'),
                    (SourceGroup.doujin, '仅本子'),
                    (null, '全部'),
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: _isActive(option.$1)
                                ? theme.colorScheme.onPrimary
                                : muted,
                            backgroundColor: _isActive(option.$1)
                                ? theme.colorScheme.primary
                                : theme.colorScheme.surfaceContainerLow,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          onPressed: () => setState(
                            () => value = value.selectGroup(option.$1),
                          ),
                          child: Text(option.$2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 10),
                children: [
                  for (final g in [SourceGroup.manga, SourceGroup.doujin]) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 12, 22, 4),
                      child: Text(
                        g == SourceGroup.manga ? '漫画' : '本子',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: muted,
                        ),
                      ),
                    ),
                    for (final row in value.sources.where((e) => e.group == g))
                      CheckboxListTile(
                        key: ValueKey(row.key),
                        controlAffinity: ListTileControlAffinity.trailing,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 22,
                        ),
                        title: Text(row.name),
                        subtitle: row.group == SourceGroup.manga
                            ? Text(
                                switch (row.key) {
                                  'zaimanhua' => '国漫、日漫 · 优先高清画页',
                                  'mkzhan' => '原创国漫 · 免费章节可下载',
                                  'mangadex' => '简中、繁中译本 · 海外站点',
                                  _ => '公开章节可在线阅读和下载',
                                },
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: muted,
                                ),
                              )
                            : null,
                        value: value.isSelected(row.key),
                        onChanged: count == 1 && value.isSelected(row.key)
                            ? null
                            : (_) =>
                                  setState(() => value = value.toggle(row.key)),
                      ),
                    if (g == SourceGroup.manga)
                      const Divider(indent: 22, endIndent: 22, height: 12),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isActive(SourceGroup? group) => value.sources.every(
    (s) => value.isSelected(s.key) == (group == null || s.group == group),
  );
}
