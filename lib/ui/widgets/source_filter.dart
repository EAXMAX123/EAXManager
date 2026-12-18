import 'package:flutter/material.dart';

import '../../state/app_services.dart';

class SourceFilter extends StatelessWidget {
  const SourceFilter({super.key, required this.onToggle});
  final Future<void> Function(String, bool) onToggle;
  @override
  Widget build(BuildContext context) {
    final sources = AppServices.I.sources.all.toList();
    final count = sources
        .where(
          (s) => AppServices.I.settings.value.enabledSources.contains(s.key),
        )
        .length;
    return TextButton.icon(
      icon: const Icon(Icons.tune_rounded, size: 18),
      label: Text(count == sources.length ? '全部来源' : '来源 $count'),
      onPressed: () {
        FocusScope.of(context).unfocus();
        bool busy = false;
        showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          constraints: const BoxConstraints(maxWidth: 500),
          builder: (ctx) => SafeArea(
            child: StatefulBuilder(
              builder: (ctx, refresh) {
                final enabled = AppServices.I.settings.value.enabledSources;
                final active = sources
                    .where((s) => enabled.contains(s.key))
                    .length;
                return ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * .78,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '搜索来源 · $active',
                                style: Theme.of(ctx).textTheme.titleMedium,
                              ),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('完成'),
                            ),
                          ],
                        ),
                      ),
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final source in sources)
                              CheckboxListTile(
                                value: enabled.contains(source.key),
                                title: Text(source.name),
                                onChanged:
                                    busy ||
                                        (active <= 1 &&
                                            enabled.contains(source.key))
                                    ? null
                                    : (v) async {
                                        refresh(() => busy = true);
                                        try {
                                          await onToggle(source.key, v!);
                                        } finally {
                                          if (ctx.mounted) {
                                            refresh(() => busy = false);
                                          }
                                        }
                                      },
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
