import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/data/search_history_store.dart';
import 'package:jm_reader/data/settings_store.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/source_registry.dart';
import 'package:jm_reader/state/app_services.dart';
import 'package:jm_reader/ui/pages/home_page.dart';
import 'package:jm_reader/ui/theme.dart';
import 'package:jm_reader/ui/widgets/album_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PendingRequest {
  PendingRequest(this.query, this.page, this.mode);
  final String query;
  final int page;
  final SearchMode mode;
  final response = Completer<ComicSearchPage>();

  void complete(String title, {int count = 1, int total = 1}) {
    response.complete(
      ComicSearchPage(
        items: List.generate(
          count,
          (index) => ComicItem(
            sid: SourceId('jm', '$title-$index'),
            title: '$title-$index',
            author: '示例作者',
          ),
        ),
        page: page,
        total: total,
      ),
    );
  }
}

class FakeSource implements ComicSource {
  final searches = <PendingRequest>[];
  final ranks = <PendingRequest>[];
  bool failReady = false;
  List<RankOption> categories = [];
  String? lastCategory;

  @override
  String get key => 'jm';
  @override
  String get name => 'JM';
  @override
  List<RankOption> get rankTimes => const [
    RankOption('day', '今日'),
    RankOption('week', '本周'),
  ];
  @override
  List<RankOption> rankCategories(String time) => categories;
  @override
  Future<bool> ready() async {
    if (failReady) throw const SourceException('ready failed');
    return true;
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) {
    final request = PendingRequest(keyword, page, mode);
    searches.add(request);
    return request.response.future;
  }

  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) {
    lastCategory = category;
    final request = PendingRequest(time, page, SearchMode.site);
    ranks.add(request);
    return request.response.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMangaSource extends FakeSource {
  @override
  String get key => 'zaimanhua';
  @override
  String get name => '再漫画';
}

void main() {
  late FakeSource source;
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    source = FakeSource();
    AppServices.I.sources = SourceRegistry()..register(source);
    AppServices.I.settings.value = const AppSettings();
  });

  Future<void> showHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(brightness: Brightness.light, seed: 0xFFE91E63),
        home: const Scaffold(body: HomePage()),
      ),
    );
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField).first, query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
  }

  testWidgets('多源先显示快速结果，慢站补齐时不挪动已显示条目，清空后旧响应失效', (tester) async {
    final fast = FakeMangaSource();
    AppServices.I.sources.register(fast);
    AppServices.I.settings.value = const AppSettings(
      enabledSources: ['jm', 'zaimanhua'],
    );
    await showHome(tester);
    await tester.pumpAndSettle();
    await search(tester, 'first');
    fast.searches.first.complete('quick');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('quick-0'), findsOneWidget);
    final before = tester.getTopLeft(find.text('quick-0'));
    source.searches.first.complete('slow');
    await tester.pumpAndSettle();
    expect(find.text('quick-0'), findsOneWidget);
    expect(find.text('slow-0'), findsOneWidget);
    expect(tester.getTopLeft(find.text('quick-0')), before);
    await search(tester, 'second');
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    fast.searches.last.complete('old-fast');
    await tester.pump();
    expect(find.text('old-fast-0'), findsNothing);
    source.searches.last.complete('old-slow');
    await tester.pumpAndSettle();
    expect(find.text('old-slow-0'), findsNothing);
  });

  testWidgets(
    'opening discovery is passive and a late response cannot undo clear',
    (tester) async {
      await showHome(tester);
      await tester.pumpAndSettle();
      expect(source.ranks, isEmpty);
      expect(source.searches, isEmpty);
      expect(find.byType(Image), findsNothing);
      expect(find.text('本周榜'), findsOneWidget);
      await search(tester, 'pending');
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pump();
      source.searches.single.complete('late');
      await tester.pumpAndSettle();
      expect(find.text('late-0'), findsNothing);
      expect(find.text('本周榜'), findsOneWidget);
      expect(source.ranks, isEmpty);
    },
  );

  testWidgets('a discovery category selects the right ranking in one request', (
    tester,
  ) async {
    source.categories = const [
      RankOption('all', '全部'),
      RankOption('single', '单本'),
    ];
    await showHome(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('单本').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(source.ranks.single.query, 'week');
    expect(source.lastCategory, 'single');
    source.ranks.single.complete('weekly');
    await tester.pumpAndSettle();
    expect(find.text('weekly-0'), findsOneWidget);
    expect(source.searches, isEmpty);
  });

  testWidgets('narrow phone supports every search scope via a single menu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 660);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await showHome(tester);
    await tester.tap(find.byTooltip('搜索范围'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, '登场角色'));
    await tester.pumpAndSettle();
    await search(tester, 'example');
    expect(source.searches.single.mode, SearchMode.actor);
    source.searches.single.complete('actor');
    await tester.pumpAndSettle();
    expect(find.text('actor-0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new search wins even when an older response finishes later', (
    tester,
  ) async {
    await showHome(tester);
    await search(tester, 'old');
    await search(tester, 'new');
    source.searches[1].complete('new-result');
    await tester.pumpAndSettle();
    source.searches[0].complete('old-result');
    await tester.pumpAndSettle();
    expect(find.text('new-result-0'), findsOneWidget);
    expect(find.text('old-result-0'), findsNothing);
  });

  testWidgets(
    'swiping to ranking initializes once without losing search results',
    (tester) async {
      await showHome(tester);
      await search(tester, 'search');
      source.searches.single.complete('search-result');
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(700, 450), const Offset(-650, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);
      expect(source.ranks, hasLength(1));
      source.ranks.single.complete('rank-result');
      await tester.pumpAndSettle();
      expect(find.text('rank-result-0'), findsOneWidget);
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('search-result-0'), findsOneWidget);
      expect(find.text('rank-result-0'), findsNothing);
      await tester.tap(find.text('排行'));
      await tester.pumpAndSettle();
      expect(source.ranks, hasLength(1));
    },
  );

  testWidgets('fast ranking filter change ignores old response', (
    tester,
  ) async {
    await showHome(tester);
    await tester.tap(find.text('排行'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('本周'));
    await tester.pump();
    expect(source.ranks, hasLength(2));
    source.ranks.last.complete('week');
    await tester.pumpAndSettle();
    source.ranks.first.complete('day');
    await tester.pumpAndSettle();
    expect(find.text('week-0'), findsOneWidget);
    expect(find.text('day-0'), findsNothing);
  });

  testWidgets('editing draft and mode does not mix paginated search results', (
    tester,
  ) async {
    await showHome(tester);
    await search(tester, 'original');
    source.searches.single.complete('original', count: 12, total: 30);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'draft');
    await tester.tap(find.text('作者'));
    await tester.pump();
    final list = find.byKey(const PageStorageKey('discovery-0'));
    await tester.drag(list, const Offset(0, -1500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(source.searches, hasLength(2));
    expect(source.searches.last.query, 'original');
    expect(source.searches.last.mode, SearchMode.site);
    expect(source.searches.last.page, 2);
    source.searches.last.complete('page2', total: 13);
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(SearchHistoryStore.storageKey), ['original']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ready error exits loading and displays retry', (tester) async {
    source.failReady = true;
    await showHome(tester);
    await search(tester, 'query');
    await tester.pumpAndSettle();
    expect(find.textContaining('ready failed'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('blank submit shows validation and never records history', (
    tester,
  ) async {
    await showHome(tester);
    await tester.enterText(find.byType(TextField).first, '   ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(source.searches, isEmpty);
    expect(find.text('请输入搜索关键词'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(SearchHistoryStore.storageKey);
    expect(saved, anyOf(isNull, isEmpty));
  });

  testWidgets(
    'history persists across HomePage rebuilds, repeat and order kept',
    (tester) async {
      await showHome(tester);
      for (final term in ['a', 'b', 'c', 'd', 'e', 'f', 'g']) {
        await search(tester, '  $term  ');
        source.searches.last.complete('$term-result');
        await tester.pumpAndSettle();
      }
      expect(find.text('g-result-0'), findsOneWidget);
      expect(find.byKey(const ValueKey('search-history')), findsNothing);
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-history')), findsOneWidget);
      await tester.tap(find.text('搜索').first);
      await tester.pumpAndSettle();
      expect(find.text('搜索历史'), findsNothing);
      expect(find.text('g-result-0'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'draft');
      await tester.pump();

      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(SearchHistoryStore.storageKey)!;
      expect(saved, ['g', 'f', 'e', 'd', 'c', 'b']);
      expect(saved, isNot(contains('')));
      expect(saved, isNot(contains('draft')));

      await tester.pumpWidget(const SizedBox());
      await showHome(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('search-history')), findsNothing);

      final input = find.byType(TextField).first;
      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).focusNode?.hasFocus, isTrue);
      expect(find.byKey(const ValueKey('search-history')), findsOneWidget);
      expect(find.text('g'), findsOneWidget);
      expect(find.text('f'), findsOneWidget);
      final searchesBefore = source.searches.length;
      await tester.tap(find.text('e'));
      await tester.pump();
      expect(source.searches, hasLength(searchesBefore + 1));
      expect(source.searches.last.query, 'e');
      expect(source.searches.last.page, 1);
      source.searches.last.complete('e-result');
      await tester.pumpAndSettle();
      expect(find.text('e-result-0'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await showHome(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-history')), findsNothing);
      final after = prefs.getStringList(SearchHistoryStore.storageKey)!;
      expect(after, ['e', 'g', 'f', 'd', 'c', 'b']);
    },
  );

  testWidgets('empty pane tap closes history and keeps results visible', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      SearchHistoryStore.storageKey: ['alpha'],
    });
    await showHome(tester);
    await search(tester, 'seed');
    source.searches.single.complete('seed-result');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-history')), findsNothing);

    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-history')), findsOneWidget);

    await tester.tapAt(const Offset(4, 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-history')), findsNothing);
    expect(find.text('seed-result-0'), findsOneWidget);
  });

  testWidgets('deleting a term removes only it and keeps dropdown open', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      SearchHistoryStore.storageKey: ['keep', 'drop'],
    });
    await showHome(tester);
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-history')), findsOneWidget);

    final searchesBefore = source.searches.length;
    final dropRow = find.widgetWithText(ListTile, 'drop');
    final deleteButton = find.descendant(
      of: dropRow,
      matching: find.byTooltip('删除搜索记录'),
    );
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    expect(source.searches, hasLength(searchesBefore));
    expect(find.byKey(const ValueKey('search-history')), findsOneWidget);
    expect(find.text('keep'), findsOneWidget);
    expect(find.text('drop'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(SearchHistoryStore.storageKey), ['keep']);
  });

  testWidgets('history can scroll above the keyboard on a compact screen', (
    tester,
  ) async {
    const terms = ['六', '五', '四', '三', '二', '一'];
    SharedPreferences.setMockInitialValues({
      SearchHistoryStore.storageKey: terms,
    });
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    addTearDown(tester.view.reset);
    await showHome(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();

    final history = find.byKey(const ValueKey('search-history'));
    expect(history, findsOneWidget);
    final scrollable = find.descendant(
      of: history,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final oldest = find.text('一');
    expect(oldest, findsOneWidget);
    expect(tester.getRect(history).contains(tester.getCenter(oldest)), isTrue);
    await tester.tap(oldest);
    await tester.pump();
    expect(source.searches.single.query, '一');
    source.searches.single.complete('compact-result');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'result cards fit compact screen with large text in $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(brightness: brightness, seed: 0xFFE91E63),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
              child: Scaffold(
                body: ListView(
                  children: [
                    AlbumTile(
                      item: const ComicItem(
                        sid: SourceId('pixiv', '1'),
                        title: '本地阅读与插画收藏 · 一个很长的示例标题',
                        author: '示例作者与工作室',
                      ),
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
