import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/ui/widgets/glass_segments.dart';

const _labels = ['全部', '进行中', '已完成', '失败'];

class _Host extends StatefulWidget {
  final int initial;
  final ValueChanged<int>? onChanged;
  const _Host({this.initial = 0, this.onChanged});
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late int index = widget.initial;
  @override
  Widget build(BuildContext context) {
    return GlassSegments(
      labels: _labels,
      index: index,
      onChanged: (i) {
        widget.onChanged?.call(i);
        setState(() => index = i);
      },
    );
  }
}

Future<void> _pump(
  WidgetTester tester, {
  double width = 400,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  int initial = 0,
  ValueChanged<int>? onChanged,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: _Host(initial: initial, onChanged: onChanged),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('taps Chinese segments and updates controlled selection', (
    tester,
  ) async {
    final calls = <int>[];
    await _pump(tester, onChanged: calls.add);
    await tester.pump();

    for (final label in ['进行中', '已完成', '失败', '全部']) {
      await tester.tap(find.text(label));
      await tester.pump();
    }

    expect(calls, [1, 2, 3, 0]);
    expect(tester.getSemantics(find.text('全部')), isSemantics(isSelected: true));
    expect(
      tester.getSemantics(find.text('失败')),
      isSemantics(isSelected: false),
    );
  });

  testWidgets('renders at 260px with 1.6x text in dark and light', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await _pump(tester, width: 260, brightness: brightness, textScale: 1.6);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('失败'), findsOneWidget);
    }
  });

  testWidgets(
    'keyboard: Tab then right arrow moves selection from first to second',
    (tester) async {
      final calls = <int>[];
      await _pump(tester, initial: 0, onChanged: calls.add);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();

      expect(calls, contains(1));
      expect(
        tester.getSemantics(find.text('进行中')),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(find.text('全部')),
        isSemantics(isSelected: false),
      );
    },
  );
}
