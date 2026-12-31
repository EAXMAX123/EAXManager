/// 源角标与源名映射
library;

import 'package:flutter/material.dart';

import '../../source/comic_source.dart';

const Map<String, String> sourceNames = {
  'jm': 'JM',
  'pica': '哔咔',
  'eh': 'EH',
  'pixiv': 'Pixiv',
  'r34': 'Rule34',
  'sankaku': 'SankakuBlack',
  'hitomi': 'Hitomi',
  'wnacg': '绅士漫画',
  ...mangaSourceNames,
};

String sourceName(String key) => sourceNames[key] ?? key;

class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        sourceName(source),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.35,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
