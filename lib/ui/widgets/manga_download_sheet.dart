import 'package:flutter/material.dart';

import '../../source/comic_source.dart';

class MangaDownloadSheet extends StatefulWidget {
  const MangaDownloadSheet({super.key, required this.chapters});
  final List<ComicChapter> chapters;
  @override
  State<MangaDownloadSheet> createState() => _MangaDownloadSheetState();
}

class _MangaDownloadSheetState extends State<MangaDownloadSheet> {
  final selected = <String>{};
  bool descending = false;
  List<ComicChapter> get chapters => widget.chapters;
  @override
  Widget build(BuildContext context) {
    final all = selected.length == chapters.length;
    final t = Theme.of(context);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: (200.0 + chapters.length * 60).clamp(
          0.0,
          MediaQuery.sizeOf(context).height * .76,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
              child: Row(
                children: [
                  Expanded(child: Text('选择下载', style: t.textTheme.titleMedium)),
                  IconButton(
                    tooltip: descending ? '正序' : '倒序',
                    icon: const Icon(Icons.swap_vert_rounded),
                    onPressed: () => setState(() => descending = !descending),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      selected.clear();
                      if (!all) selected.addAll(chapters.map((c) => c.id));
                    }),
                    child: Text(all ? '清空' : '全选'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '可下载 ${chapters.length} 话，已排除未公开和已加入的章节',
                  style: t.textTheme.bodySmall,
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: chapters.length,
                itemBuilder: (ctx, i) {
                  final c = chapters[descending ? chapters.length - 1 - i : i];
                  return CheckboxListTile(
                    key: ValueKey(c.id),
                    title: Text(
                      c.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    value: selected.contains(c.id),
                    onChanged: (on) => setState(() {
                      if (on == true) {
                        selected.add(c.id);
                      } else {
                        selected.remove(c.id);
                      }
                    }),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.download_rounded, size: 19),
                  onPressed: selected.isEmpty
                      ? null
                      : () {
                          Navigator.pop(
                            context,
                            chapters
                                .where((c) => selected.contains(c.id))
                                .toList(),
                          );
                        },
                  label: Text(
                    selected.isEmpty ? '请勾选章节' : '下载 ${selected.length} 话',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
