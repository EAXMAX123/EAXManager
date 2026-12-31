import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/data/settings_store.dart';
import 'package:jm_reader/data/search_history_store.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/manga/kuaikan_source.dart';
import 'package:jm_reader/source/manga/dongman_source.dart';
import 'package:jm_reader/source/manga/guazi_source.dart';
import 'package:jm_reader/source/manga/zai_source.dart';
import 'package:jm_reader/source/manga/mkzhan_source.dart';
import 'package:jm_reader/source/manga/mangadex_source.dart';
import 'package:jm_reader/source/source_registry.dart';
import 'package:jm_reader/state/app_services.dart';
import 'package:jm_reader/ui/pages/home_page.dart';
import 'package:jm_reader/ui/pages/online_reader_page.dart';
import 'package:jm_reader/ui/widgets/manga_download_sheet.dart';
import 'package:jm_reader/ui/widgets/source_filter.dart';
import 'package:jm_reader/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeOld extends Fake implements ComicSource {
  @override
  String get key => 'jm';
  @override
  String get name => 'JM';
  @override
  List<RankOption> get rankTimes => const [RankOption('week', '本周')];
  @override
  List<RankOption> rankCategories(String time) => const [];
}

void main() {
  final app = AppServices.I;
  setUp(() {
    SharedPreferences.setMockInitialValues({
      SearchHistoryStore.storageKey: ['以前搜索的内容'],
    });
    app.settings.value = const AppSettings(
      enabledSources: ['jm'],
      sourcesVersion: 5,
    );
    app.sources = SourceRegistry()
      ..register(FakeOld())
      ..register(KuaikanSource())
      ..register(DongmanSource())
      ..register(GuaziSource())
      ..register(ZaiSource())
      ..register(MkzhanSource())
      ..register(MangaDexSource());
  });
  Future<void> open(
    WidgetTester tester,
    Widget child, {
    double width = 360,
    double height = 670,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(brightness: brightness, seed: 0xff2869de),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String title) async {
    await t.tap(find.text(title).first);
    await t.pumpAndSettle();
  }

  for (final width in [320.0, 990.0]) {
    testWidgets('来源分组 $width，切换与取消，保留旧历史隔离', (t) async {
      await open(
        t,
        const HomePage(),
        width: width,
        height: width > 500 ? 760 : 568,
        brightness: width > 500 ? Brightness.dark : Brightness.light,
      );
      await tap(t, '来源 · 本子');
      await tap(t, '仅漫画');
      expect(find.text('搜索来源 · 6'), findsOneWidget);
      expect(app.settings.value.enabledSources, ['jm']);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(app.settings.value.enabledSources, ['jm']);
      await tap(t, '来源 · 本子');
      await tap(t, '仅漫画');
      await tap(t, '完成');
      expect(app.settings.value.enabledSources, [
        'kuaikan',
        'dongman',
        'guazi',
        'zaimanhua',
        'mkzhan',
        'mangadex',
      ]);
      expect(find.text('来源 · 漫画'), findsOneWidget);
      expect(find.text('免费榜'), findsWidgets);
      expect(find.text('本周'), findsNothing);
      await t.tap(find.byType(TextField).first);
      await t.pumpAndSettle();
      expect(find.text('以前搜索的内容'), findsNothing);
      expect(await const SearchHistoryStore().read(), ['以前搜索的内容']);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('来源只能保留一个且确认只写一次', (t) async {
    final writes = <List<String>>[];
    await open(
      t,
      SourceFilter(
        onChanged: (v) async {
          writes.add(v);
        },
      ),
    );
    await tap(t, '来源 · 本子');
    await tap(t, '仅漫画');
    await tap(t, '咚漫漫画');
    expect(find.text('拷贝漫画'), findsNothing);
    expect(find.text('原站阅读'), findsNothing);
    await tap(t, '瓜子漫画');
    for (final name in ['再漫画', '漫客栈', 'MangaDex 中文']) {
      await t.ensureVisible(find.text(name));
      await t.pumpAndSettle();
      await tap(t, name);
    }
    await t.drag(
      find.descendant(
        of: find.byType(SourceSelectionSheet),
        matching: find.byType(ListView),
      ),
      const Offset(0, 480),
    );
    await t.pumpAndSettle();
    await tap(t, '快看漫画');
    expect(writes, isEmpty);
    await tap(t, '完成');
    expect(writes, [
      ['kuaikan'],
    ]);
  });
  testWidgets('长篇按标题查找，清空和反序勾选不会改变结果排序', (t) async {
    final chapters = [
      for (int i = 1; i <= 1288; i++)
        ComicChapter(id: '$i', index: i, title: '测试第 $i 话'),
    ];
    await open(t, ChapterPicker(chapters: chapters, current: chapters.last));
    await t.enterText(find.byType(TextField), '第 1065 话');
    await t.pumpAndSettle();
    expect(find.text('测试第 1065 话'), findsOneWidget);
    await open(t, MangaDownloadSheet(chapters: chapters));
    await tap(t, '全选');
    expect(find.text('下载 1288 话'), findsOneWidget);
    await tap(t, '清空');
    await t.tap(find.byTooltip('倒序'));
    await t.pumpAndSettle();
    await tap(t, '测试第 1288 话');
    expect(find.text('下载 1 话'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
