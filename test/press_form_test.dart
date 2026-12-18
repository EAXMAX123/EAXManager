import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/ui/theme.dart';

void main() {
  const seed = 0xFF0A32FF;
  const sizes = <Size>[Size(320, 650), Size(1152, 800)];
  const brightnesses = <Brightness>[Brightness.light, Brightness.dark];

  for (final brightness in brightnesses) {
    for (final size in sizes) {
      testWidgets(
        'global UI ${brightness.name} ${size.width.toInt()}x${size.height.toInt()} textScale 1.35',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final theme = AppTheme.build(brightness: brightness, seed: seed);

          expect(
            _contrastRatio(
              theme.colorScheme.onSurface,
              theme.colorScheme.surface,
            ),
            greaterThanOrEqualTo(4.5),
          );

          await tester.pumpWidget(_TestApp(theme: theme));
          expect(tester.takeException(), isNull);

          expect(find.byType(AppBar), findsOneWidget);
          expect(find.text('中文表单'), findsOneWidget);
          expect(find.byType(TextField), findsOneWidget);
          expect(find.byType(SwitchListTile), findsOneWidget);
          expect(find.widgetWithText(FilledButton, '提交'), findsOneWidget);

          _expectVisible(tester, find.byType(AppBar));
          _expectVisible(tester, find.byType(TextField));
          _expectVisible(tester, find.byType(SwitchListTile));
          _expectVisible(tester, find.widgetWithText(FilledButton, '提交'));

          await tester.enterText(find.byType(TextField), '张三');
          await tester.pump();
          await tester.tap(find.byType(SwitchListTile));
          await tester.pump();
          expect(tester.takeException(), isNull);

          await tester.tap(find.widgetWithText(FilledButton, '提交'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          expect(find.byType(AlertDialog), findsOneWidget);
          expect(find.text('确认提交'), findsOneWidget);
          expect(find.text('信息已记录'), findsOneWidget);

          await tester.tap(find.widgetWithText(TextButton, '关闭'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(AlertDialog), findsNothing);
        },
      );
    }
  }
}

void _expectVisible(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final rect = tester.getRect(finder);
  final screenSize = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.top, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(screenSize.width));
  expect(rect.bottom, lessThanOrEqualTo(screenSize.height));
  expect(rect.width, greaterThan(0));
  expect(rect.height, greaterThan(0));
}

double _contrastRatio(Color a, Color b) {
  final luminanceA = a.computeLuminance();
  final luminanceB = b.computeLuminance();
  final lighter = luminanceA > luminanceB ? luminanceA : luminanceB;
  final darker = luminanceA > luminanceB ? luminanceB : luminanceA;
  return (lighter + 0.05) / (darker + 0.05);
}

class _TestApp extends StatelessWidget {
  const _TestApp({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(textScaler: const TextScaler.linear(1.35)),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const _TestForm(),
    );
  }
}

class _TestForm extends StatefulWidget {
  const _TestForm();

  @override
  State<_TestForm> createState() => _TestFormState();
}

class _TestFormState extends State<_TestForm> {
  final TextEditingController _controller = TextEditingController();
  bool _enabled = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _showDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('确认提交'),
          content: const Text('信息已记录'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('中文表单')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _controller,
                decoration: const InputDecoration(
                  labelText: '姓名',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                title: const Text('启用通知'),
                value: _enabled,
                onChanged: (value) {
                  setState(() {
                    _enabled = value;
                  });
                },
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _showDialog, child: const Text('提交')),
            ],
          ),
        ),
      ),
    );
  }
}
