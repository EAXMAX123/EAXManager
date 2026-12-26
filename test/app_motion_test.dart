import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/ui/widgets/app_motion.dart';
import 'package:jm_reader/ui/widgets/retained_tabs.dart';
import 'package:jm_reader/ui/widgets/mascot_navigation_bar.dart';
import 'package:jm_reader/ui/widgets/surfaces.dart';

Widget stage(Widget child, {bool reduce = false, bool rtl = false}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          disableAnimations: reduce,
        ),
        child: Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'desktop highlight crosses the divider, can reverse and stays aligned ($reduced)',
      (t) async {
        Widget app(int index) => stage(
          MascotNavigationRail(
            selectedIndex: index,
            onDestinationSelected: (_) {},
          ),
          reduce: reduced,
        );
        double y(String name) =>
            t.getCenter(find.byKey(ValueKey('rail-$name'))).dy;
        await t.pumpWidget(app(0));
        final first = y('discover');
        final last = y('about');
        expect(y('highlight'), closeTo(first, .01));
        await t.pumpWidget(app(4));
        await t.pump(const Duration(milliseconds: 70));
        final mid = y('highlight');
        expect(
          mid,
          reduced ? closeTo(last, .01) : inExclusiveRange(first, last),
        );
        await t.pumpWidget(app(1));
        if (!reduced) expect(y('highlight'), closeTo(mid, .01));
        await t.pumpAndSettle();
        expect(y('highlight'), closeTo(y('library'), .01));
        await t.pumpWidget(app(3));
        await t.pumpAndSettle();
        expect(y('highlight'), closeTo(y('settings'), .01));
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'outgoing settings rows cannot receive an accidental tap ($reduced)',
      (t) async {
        int touched = 0;
        Widget app(bool detail) => stage(
          MotionPanel(
            showDetail: detail,
            child: detail
                ? const Center(child: Text('detail'))
                : GestureDetector(
                    onTap: () => touched++,
                    behavior: HitTestBehavior.opaque,
                    child: const Center(child: Text('directory')),
                  ),
          ),
          reduce: reduced,
        );
        await t.pumpWidget(app(false));
        await t.pumpWidget(app(true));
        await t.pump(const Duration(milliseconds: 30));
        await t.tapAt(const Offset(100, 150));
        expect(touched, 0);
        await t.pumpAndSettle();
        expect(find.text('directory'), findsNothing);
        await t.pumpWidget(app(false));
        await t.pumpAndSettle();
        expect(find.text('detail'), findsNothing);
        await t.tap(find.text('directory'));
        expect(touched, 1);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'a live secondary tab switches to reduced motion without losing the selected index',
    (t) async {
      final tabs = SectionTabController(length: 3, vsync: t);
      addTearDown(tabs.dispose);
      Widget app(bool reduced) => stage(
        Column(
          children: [
            SectionTabs(
              controller: tabs,
              labels: const ['first', 'next', 'last'],
            ),
            Expanded(
              child: TabBarView(
                controller: tabs,
                children: const [Text('0'), Text('1'), Text('2')],
              ),
            ),
          ],
        ),
        reduce: reduced,
      );
      await t.pumpWidget(app(false));
      await t.tap(find.text('next'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 65));
      expect(tabs.animation!.value, inExclusiveRange(0, 1));
      await t.pumpAndSettle();
      tabs.reduceMotion = true;
      await t.pumpWidget(app(true));
      expect(tabs.index, 1);
      await t.tap(find.text('last'));
      await t.pump();
      expect(tabs.animation!.value, 2);
      expect(t.getTopLeft(find.text('2')).dx, closeTo(0, .1));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'press is passive, handles cancellation and settles ($reduced)',
      (t) async {
        int taps = 0;
        final key = GlobalKey();
        Widget app() => stage(
          MotionPress(
            key: key,
            child: GestureDetector(
              onTap: () => taps++,
              child: const ColoredBox(
                color: Colors.blue,
                child: SizedBox(width: 100, height: 50),
              ),
            ),
          ),
          reduce: reduced,
        );
        await t.pumpWidget(app());
        final press = find.byKey(key);
        double scale() => t
            .widget<ScaleTransition>(
              find.descendant(
                of: press,
                matching: find.byType(ScaleTransition),
              ),
            )
            .scale
            .value;
        final down = await t.startGesture(t.getCenter(press));
        await t.pump();
        await t.pump(const Duration(milliseconds: 90));
        expect(scale(), closeTo(reduced ? 1 : .97, .0001));
        await down.moveBy(const Offset(0, -72));
        await t.pumpAndSettle();
        expect(scale(), 1);
        await down.cancel();
        expect(taps, 0);
        await t.tap(press);
        expect(taps, 1);
        await t.pump();
        await t.pump(const Duration(milliseconds: 25));
        expect(scale(), reduced ? equals(1) : lessThan(1));
        await t.pumpAndSettle();
        expect(scale(), 1);
        expect(t.takeException(), isNull);
      },
    );

    for (final rtl in [false, true]) {
      testWidgets(
        'pill tracks a drag, commits once on release, respects RTL ($reduced,$rtl)',
        (t) async {
          final commits = <int>[];
          const key = ValueKey('thumb');
          await t.pumpWidget(
            stage(
              SizedBox(
                width: 300,
                height: 50,
                child: MotionSelector(
                  index: 0,
                  count: 3,
                  onSelected: commits.add,
                  pill: const ColoredBox(key: key, color: Colors.blue),
                  child: const SizedBox.expand(),
                ),
              ),
              reduce: reduced,
              rtl: rtl,
            ),
          );
          final thumb = find.byKey(key);
          final origin = t.getCenter(thumb);
          Offset target(double x) => origin + Offset(rtl ? -x : x, 0);
          final drag = await t.startGesture(origin);
          await drag.moveTo(target(25));
          await drag.moveTo(target(130));
          await t.pump();
          expect((t.getCenter(thumb) - target(130)).distance, lessThan(.01));
          expect(commits, isEmpty);
          await drag.moveTo(target(210));
          await t.pump();
          expect(commits, isEmpty);
          await drag.up();
          await t.pumpAndSettle();
          expect(commits, [2]);
          final cancel = await t.startGesture(origin);
          await cancel.moveTo(target(40));
          await cancel.moveTo(target(190));
          await t.pump();
          await cancel.cancel();
          await t.pumpAndSettle();
          expect(commits, [2]);
          expect((t.getCenter(thumb) - origin).distance, lessThan(.01));
        },
      );
    }
  }
  testWidgets(
    'reversing or redirecting a page leaves its painted coordinates continuous',
    (t) async {
      Widget app(int index, {bool reduced = false}) => stage(
        RetainedTabs(
          index: index,
          builders: [for (int i = 0; i < 3; i++) (_) => Text('tab-$i')],
        ),
        reduce: reduced,
      );
      Offset location(int i) => t.getTopLeft(find.text('tab-$i'));
      double alpha(int i) => t
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.text('tab-$i'),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      await t.pumpWidget(app(0));
      await t.pumpWidget(app(1));
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      expect(alpha(0) + alpha(1), closeTo(1, .001));
      expect(alpha(1), inExclusiveRange(.05, .95));
      for (final target in [0, 2]) {
        final a0 = alpha(0), a1 = alpha(1);
        final p0 = location(0), p1 = location(1);
        await t.pumpWidget(app(target));
        expect(alpha(0), closeTo(a0, .001));
        expect(alpha(1), closeTo(a1, .001));
        expect((location(0) - p0).distance, lessThan(.001));
        expect((location(1) - p1).distance, lessThan(.001));
        await t.pump();
        await t.pump(const Duration(milliseconds: 48));
      }
      expect(alpha(0) + alpha(1) + alpha(2), closeTo(1, .001));
      await t.pumpWidget(app(2, reduced: true));
      expect(find.text('tab-0'), findsNothing);
      expect(find.text('tab-1'), findsNothing);
      expect(alpha(2), 1);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('recycled rows do not replay their entrance during scroll', (
    t,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await t.pumpWidget(
      stage(
        ListMotion(
          child: ListView.builder(
            controller: scroll,
            itemExtent: 50,
            itemCount: 200,
            itemBuilder: (context, i) =>
                MotionItem(index: i, child: Text('item-$i')),
          ),
        ),
      ),
    );
    double alpha(int i) => t
        .widget<Opacity>(
          find
              .ancestor(
                of: find.text('item-$i'),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(alpha(2), lessThan(1));
    await t.pumpAndSettle();
    expect(alpha(2), 1);
    scroll.jumpTo(5000);
    await t.pump();
    expect(alpha(101), 1);
    scroll.jumpTo(0);
    await t.pump();
    expect(alpha(2), 1);
    expect(t.takeException(), isNull);
  });
}
