import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/ui/widgets/setting_slider_tile.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'slider previews locally and commits only on release, motion disabled $reduced',
      (t) async {
        int saved = 1;
        final commits = <int>[];
        var rootBuilds = 0;
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Scaffold(
                body: StatefulBuilder(
                  builder: (context, update) {
                    rootBuilds++;
                    return SettingSliderTile(
                      icon: Icons.settings,
                      title: 'interval',
                      value: saved,
                      min: 1,
                      max: 11,
                      divisions: 10,
                      format: (n) => '$n minutes',
                      onCommit: (newValue) => update(() {
                        commits.add(newValue);
                        saved = newValue;
                      }),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        final slider = find.byType(Slider);
        final r = t.getRect(slider);
        final g = await t.startGesture(r.centerLeft + const Offset(24, 0));
        for (int i = 2; i <= 8; i++) {
          await g.moveTo(r.centerLeft + Offset(r.width * i / 10, 0));
          await t.pump(const Duration(milliseconds: 20));
        }
        final value = t.widget<Slider>(slider).value.round();
        expect(value, greaterThan(6));
        expect(find.text('$value minutes'), findsOneWidget);
        expect(commits, isEmpty);
        expect(saved, 1);
        expect(rootBuilds, 1);
        await g.up();
        await t.pumpAndSettle();
        expect(commits, [value]);
        expect(rootBuilds, 2);
        expect(saved, value);
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await t.pumpAndSettle();
        expect(commits, [value, value - 1]);
        expect(t.takeException(), isNull);
      },
    );
  }
}
