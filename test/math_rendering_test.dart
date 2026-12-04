import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingliao/main.dart';
import 'package:qingliao/formatted_message.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('display formula suffix retains source links and second formula', () {
    final document = md.Document(
      inlineSyntaxes: [FormulaSyntax()],
      blockSyntaxes: [FormulaBlockSyntax()],
    );
    final nodes = document.parseLines([
      r'\[x^2\] [来源](https://example.com/)，另一式 \(y\)',
    ]);
    final children = (nodes.single as md.Element).children!
        .whereType<md.Element>()
        .toList();
    expect(
      children.where((e) => e.tag == 'a').single.attributes['href'],
      'https://example.com/',
    );
    expect(children.where((e) => e.tag == 'formula').length, 2);
  });
  for (final text in [r'\[x^2\]，其中 x 是变量。', r'$$x^2$$，其中 x 是变量。']) {
    testWidgets('display formula preserves trailing prose: $text', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FormattedMessage(data: '$text\n\n**结论**')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Math), findsOneWidget);
      expect(
        find.textContaining('其中 x 是变量', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('结论', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('streaming unfinished formula becomes rendered when completed', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FormattedMessage(data: r'\[\frac{1}{')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FormattedMessage(data: r'\[\frac{1}{2}\]')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final formula in [
    r'\(\mathrm{Ph{-}CH(CH_3){-}NH_2}\)',
    r'$E=mc^2$',
    r'$$\frac{-b\pm\sqrt{b^2-4ac}}{2a}$$',
    '\\[\n\\begin{pmatrix}1&2\\\\3&4\\end{pmatrix}\n\\]',
    '\$\$\n\\int_0^1 x^2\\,dx=\\frac{1}{3}\n\$\$',
  ]) {
    testWidgets('renders $formula', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FormattedMessage(data: formula)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Math), findsOneWidget);
      expect(find.textContaining('公式暂无法渲染'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('code, currency, tables and HTML scripts retain their meaning', (
    tester,
  ) async {
    const text =
        '价格 \$5 和 \$10。\n\n`\$x^2\$`\n\n```tex\n\\(x^2\\)\n```\n\n'
        '|物质|公式|\n|---|---|\n|水|\\(H_2O\\)|\n\nH<sub>2</sub>O，x<sup>2</sup>';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FormattedMessage(data: text)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(
      find.textContaining('价格 \$5 和 \$10', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining(r'$x^2$', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('wide and unsupported formulas stay visible on small screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FormattedMessage(
            data:
                r'\[x_1+x_2+x_3+x_4+x_5+x_6+x_7+x_8+x_9+x_{10}=0\]'
                '\n\n'
                r'\(\unknownmacro{x}\)',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('公式暂无法渲染'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('screenshot chemistry is rendered as math in assistant reply', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('qingliao/native'),
          (call) async => call.method == 'readHistory'
              ? jsonEncode([
                  {
                    'id': 'formula',
                    'title': '化学式',
                    'messages': [
                      {
                        'role': 'assistant',
                        'text': r'1-苯基乙胺：\(\mathrm{Ph{-}CH(CH_3){-}NH_2}\)',
                        'attachments': [],
                      },
                    ],
                  },
                ])
              : '',
        );
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Math'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
