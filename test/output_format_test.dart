import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingliao/formatted_message.dart';

void main() {
  testWidgets(
    'compact tables fill the card and toolbar copies, saves and expands',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      MethodCall? export;
      String? clipboard;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('qingliao/native'),
        (call) async {
          export = call;
          return 'content://saved';
        },
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel('qingliao/native'),
          null,
        );
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FormattedMessage(
              data: '|名次|车号|轮次|用时|\n|---|---|---|---|\n|12|E16|1|4.02|',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Table)).width, closeTo(388, 2));
      await tester.tap(find.byTooltip('复制表格'));
      await tester.pumpAndSettle();
      expect(clipboard, '名次\t车号\t轮次\t用时\n12\tE16\t1\t4.02');
      await tester.tap(find.byTooltip('下载 CSV 表格'));
      await tester.pumpAndSettle();
      expect(export?.method, 'exportConversation');
      expect((export!.arguments as Map)['format'], 'csv');
      expect(
        (export!.arguments as Map)['content'],
        '"名次","车号","轮次","用时"\r\n"12","E16","1","4.02"',
      );
      await tester.tap(find.byTooltip('全屏查看表格'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Table)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('wide tables scroll independently instead of squeezing columns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const data =
        '|品牌|产品|用途|联系建议|\n|---|---|---|---|\n'
        '|**PEAK-System**|PCAN-Explorer|CAN 接口与分析软件|可作为接口硬件与分析软件赞助的开发对象。|\n\n后续正文';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FormattedMessage(data: data)),
      ),
    );
    await tester.pumpAndSettle();
    final table = find.byType(Table);
    expect(table, findsOneWidget);
    expect(tester.getSize(table).width, greaterThan(360));
    final scroll = find.ancestor(of: table, matching: find.byType(Scrollable));
    expect(scroll, findsOneWidget);
    final position = tester.state<ScrollableState>(scroll).position;
    expect(position.axis, Axis.horizontal);
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.dragFrom(
      tester.getTopLeft(scroll) + const Offset(300, 12),
      const Offset(-240, 0),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(find.text('后续正文', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('numeric column values line up on the right edge', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FormattedMessage(
            data: '|结果|时间|\n|---|---|\n|已完成|4.02|\n|待确认|109.40|',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final short = tester.getRect(find.text('4.02', findRichText: true));
    final long = tester.getRect(find.text('109.40', findRichText: true));
    expect(long.width, greaterThan(short.width));
    expect(short.right, closeTo(long.right, .1));
  });

  testWidgets('Chinese bold closes next to punctuation and following prose', (
    tester,
  ) async {
    const data =
        '**如果一定要我给选择建议：先看 Vector、PEAK。**这是建议。\n\n'
        '**带空格的加粗。 **后续文字。\n\n** 带前导空格**，**（带括号）**接着说。\n\n`**代码星号**` 和 2 * 3 = 6';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FormattedMessage(data: data)),
      ),
    );
    await tester.pumpAndSettle();
    final selected = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.textSpan?.toPlainText() ?? w.data ?? '')
        .join('\n');
    expect(selected, contains('先看 Vector、PEAK。这是建议。'));
    expect(selected, contains('带空格的加粗。'));
    expect(selected, isNot(contains('**带空格')));
    expect(selected, contains('带前导空格，（带括号）接着说。'));
    expect(selected, contains('**代码星号**'));
    expect(selected, contains('2 * 3 = 6'));
    expect(tester.takeException(), isNull);
  });
}
