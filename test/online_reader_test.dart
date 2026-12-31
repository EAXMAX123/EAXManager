import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:jm_reader/services/online_bookmark.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/ui/pages/online_reader_page.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _PngAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      _png,
      200,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Fake extends Fake implements ComicSource {
  final Dio _dio = Dio(BaseOptions(responseType: ResponseType.bytes));
  int count = 1;
  bool failOnce = false;
  String? delayId;
  Completer<void>? gate;
  final requested = <String>[];

  _Fake() {
    _dio.httpClientAdapter = _PngAdapter();
  }

  @override
  Dio get dio => _dio;

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    requested.add(chapter.id);
    if (chapter.id == delayId) await gate!.future;
    if (failOnce) {
      failOnce = false;
      throw Exception('章节获取失败');
    }
    return ChapterPlan(
      images: [
        for (int i = 0; i < count; i++)
          ChapterImage(
            url: 'https://img.test/${chapter.id}/$i.png',
            aspectRatio: 1,
            fileName: '$i.png',
          ),
      ],
    );
  }
}

const _detail = ComicDetail(
  sid: SourceId('kuaikan', '1'),
  title: '书',
  chapters: [
    ComicChapter(id: '11', index: 1, title: '第一话'),
    ComicChapter(id: '12', index: 2, title: '第二话'),
  ],
);

Future<void> _show(
  WidgetTester tester,
  _Fake fake, {
  ComicChapter? chapter,
  Future<void> Function(ComicChapter)? onDownload,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: OnlineReaderPage(
        source: fake,
        detail: _detail,
        chapter: chapter ?? _detail.chapters.first,
        onDownload: onDownload ?? (_) async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('默认标题、首章翻不过头、跳转后下载对应话', (tester) async {
    final fake = _Fake();
    final downloaded = <String>[];
    await _show(tester, fake, onDownload: (c) async => downloaded.add(c.id));

    expect(find.text('第一话'), findsWidgets);

    await tester.tap(find.byTooltip('上一话'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('第一话'), findsWidgets);

    await tester.tap(find.byTooltip('下一话'));
    await tester.pumpAndSettle();
    expect(find.text('第二话'), findsWidgets);

    await tester.tap(find.byTooltip('下载本话'));
    await tester.pumpAndSettle();
    expect(downloaded, ['12']);
  });

  testWidgets('滚轮翻页不缩放，切话后回到首屏并独立记忆进度', (tester) async {
    final fake = _Fake()..count = 6;
    await _show(tester, fake);
    final pos = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(pos.pixels, 0);
    for (final y in [900.0, -40.0]) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: const Offset(165, 200),
          scrollDelta: Offset(0, y),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(pos.pixels, greaterThan(800));
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .getMaxScaleOnAxis(),
      closeTo(1, .00001),
    );
    expect((await OnlineBookmark.read(_detail.sid))?.page, 1);
    await tester.tap(find.byTooltip('下一话'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 6'), findsOneWidget);
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels,
      0,
    );
    expect((await OnlineBookmark.read(_detail.sid))?.chapterId, '12');
    expect((await OnlineBookmark.read(_detail.sid))?.page, 0);
  });

  testWidgets('双击放大和复位，右翻模式正常切话', (tester) async {
    final fake = _Fake()..count = 4;
    await _show(tester, fake);
    for (final scale in [2.0, 1.0]) {
      await tester.tapAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(const Offset(400, 300));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        closeTo(scale, .00001),
      );
    }
    await tester.tap(find.byTooltip('阅读方向'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从右向左'));
    await tester.pumpAndSettle();
    expect(tester.widget<PageView>(find.byType(PageView)).reverse, true);
    await tester.drag(find.byType(PageView), const Offset(610, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.tap(find.byTooltip('下一话'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
  });

  testWidgets('章节获取失败可重试', (tester) async {
    final fake = _Fake()..failOnce = true;
    await _show(tester, fake);

    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('第一话'), findsWidgets);
    expect(fake.requested, ['11', '11']);
  });

  testWidgets('退出后晚到章节不串数据', (tester) async {
    final fake = _Fake();
    await _show(tester, fake);

    fake.delayId = '12';
    fake.gate = Completer<void>();
    await tester.tap(find.byTooltip('下一话'));
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    fake.gate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('320x568 屏幕无布局溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _show(tester, _Fake());

    expect(tester.takeException(), isNull);
    expect(find.text('第一话'), findsWidgets);
  });
}
