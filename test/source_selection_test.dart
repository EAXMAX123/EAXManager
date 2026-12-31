import 'package:flutter_test/flutter_test.dart';

import 'package:jm_reader/source/source_selection.dart';

void main() {
  group('SourceSelection', () {
    test('清理无效和重复 key，并按来源原有顺序返回', () {
      final doujin = <String, String>{'b2': '本子2', 'b1': '本子1'};
      final manga = <String, String>{'m2': '漫画2', 'm1': '漫画1'};
      final savedKeys = <String>['m1', 'missing', 'b1', 'b1', 'm1', 'b2'];

      final doujinSnapshot = Map<String, String>.from(doujin);
      final mangaSnapshot = Map<String, String>.from(manga);
      final savedSnapshot = List<String>.of(savedKeys);

      final selection = SourceSelection.fromSaved(
        doujinSources: doujin,
        mangaSources: manga,
        savedKeys: savedKeys,
      );

      expect(selection.sources.map((source) => source.key).toList(), [
        'b2',
        'b1',
        'm2',
        'm1',
      ]);
      expect(selection.selectedKeys, ['b2', 'b1', 'm1']);
      expect(selection.toSavedKeys(), ['b2', 'b1', 'm1']);
      expect(selection.selectedKeys.toSet().length, 3);
      expect(selection.isSelected('missing'), isFalse);

      expect(doujin, equals(doujinSnapshot));
      expect(manga, equals(mangaSnapshot));
      expect(savedKeys, savedSnapshot);
    });

    test('跨组重复来源只保留先出现的一个', () {
      final selection = SourceSelection.fromSaved(
        doujinSources: const <String, String>{'dup': '本子重复来源', 'b': '本子来源'},
        mangaSources: const <String, String>{'dup': '漫画重复来源', 'm': '漫画来源'},
        savedKeys: const <String>['dup', 'm'],
      );

      expect(selection.sources.map((source) => source.key).toList(), [
        'dup',
        'b',
        'm',
      ]);
      expect(selection.sources.first.name, '本子重复来源');
      expect(selection.sources.first.group, SourceGroup.doujin);
      expect(selection.selectedKeys, ['dup', 'm']);
    });

    test('无有效旧 key 时按当前筛选组回退，并保证至少选中一个', () {
      final allFallback = SourceSelection.fromSaved(
        doujinSources: const <String, String>{'b1': '本子1', 'b2': '本子2'},
        mangaSources: const <String, String>{'m1': '漫画1'},
        savedKeys: const <String>['ghost', 'ghost'],
      );
      expect(allFallback.selectedKeys, ['b1', 'b2', 'm1']);
    });
    test('独立勾选、忽略无效 key，且不能取消最后一个来源', () {
      final selection = SourceSelection.fromSaved(
        doujinSources: const <String, String>{'b1': '本子1'},
        mangaSources: const <String, String>{'m1': '漫画1'},
        savedKeys: const <String>['b1'],
      );

      expect(selection.toggle('b1').selectedKeys, ['b1']);
      expect(identical(selection.toggle('b1'), selection), isTrue);
      expect(identical(selection.toggle('ghost'), selection), isTrue);

      final added = selection.toggle('m1');
      expect(added.selectedKeys, ['b1', 'm1']);
      expect(selection.selectedKeys, ['b1']);

      final onlyManga = added.setSelected('b1', false);
      expect(onlyManga.selectedKeys, ['m1']);
      expect(onlyManga.toggle('m1').selectedKeys, ['m1']);
    });

    test('切换整组只改变草稿，恢复全部仍按注册顺序', () {
      final old = SourceSelection.fromSaved(
        doujinSources: const {'d': 'D', 'b': 'B'},
        mangaSources: const {'k': '快看', 'c': '拷贝'},
        savedKeys: const ['d'],
      );
      final manga = old.selectGroup(SourceGroup.manga);
      expect(old.selectedKeys, ['d']);
      expect(manga.selectedKeys, ['k', 'c']);
      expect(manga.selectGroup(SourceGroup.doujin).selectedKeys, ['d', 'b']);
      expect(manga.toggle('k').selectedKeys, ['c']);
      expect(manga.selectGroup(null).selectedKeys, ['d', 'b', 'k', 'c']);
    });
  });
}
