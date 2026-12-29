import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;
import 'platform_services.dart';

// CommonMark rejects a closing emphasis delimiter after punctuation when the
// next character is a word character. Chinese frequently omits that space.
// Also accept simple paired bold markers containing Chinese text with stray
// spaces. The normal parser still handles nested emphasis and escaped/code text.
class CjkStrongSyntax extends md.InlineSyntax {
  CjkStrongSyntax()
    : super(
        r'(?<!\*)\*\*[ \t]*(?![\s*])(?=[^*\n]*[\u3400-\u9fff])((?:\\.|[^*\\\n])+?)\*\*(?!\*)',
        startCharacter: 42,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(
      md.Element(
        'strong',
        parser.document.parseInline(match.group(1)!.trimRight()),
      ),
    );
    return true;
  }
}

/// Parse before Markdown consumes backslash escapes; leave code spans untouched.
class FormulaSyntax extends md.InlineSyntax {
  FormulaSyntax()
    : super(
        r'\\\(([\s\S]+?)\\\)|\\\[([\s\S]+?)\\\]|\$\$([\s\S]+?)\$\$|\$(?!\s|\$)([^$\n]*?\S)\$(?!\d)',
      );
  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final content =
        match.group(1) ?? match.group(2) ?? match.group(3) ?? match.group(4)!;
    final element = md.Element.text('formula', content);
    if (match.group(2) != null || match.group(3) != null) {
      element.attributes['display'] = 'true';
    }
    parser.addNode(element);
    return true;
  }
}

class FormulaBlockSyntax extends md.BlockSyntax {
  @override
  RegExp get pattern => RegExp(r'^ {0,3}(\\\[|\$\$)(.*)$');
  @override
  md.Node parse(md.BlockParser parser) {
    final opening = pattern.firstMatch(parser.current.content)!;
    final closing = opening.group(1) == r'\[' ? r'\]' : r'$$';
    final lines = <String>[];
    var line = opening.group(2)!;
    while (true) {
      final index = line.indexOf(closing);
      if (index >= 0) {
        lines.add(line.substring(0, index));
        final trailing = line.substring(index + closing.length);
        parser.advance();
        if (trailing.trim().isNotEmpty) {
          final formula = md.Element.text('formula', lines.join('\n').trim());
          formula.attributes['display'] = 'true';
          return md.Element('p', [formula, md.UnparsedContent(trailing)]);
        }
        return md.Element.text('formulaBlock', lines.join('\n').trim());
      }
      lines.add(line);
      parser.advance();
      if (parser.isDone) {
        return md.Element.text('p', '${opening.group(1)}${lines.join('\n')}');
      }
      line = parser.current.content;
    }
  }
}

class FormulaBuilder extends MarkdownElementBuilder {
  FormulaBuilder({this.block = false});
  final bool block;
  @override
  bool isBlockElement() => block;
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final source = element.textContent;
    final style = (parentStyle ?? DefaultTextStyle.of(context).style).merge(
      preferredStyle,
    );
    return Semantics(
      label: '公式：$source',
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.max(
            48,
            math.min(780, MediaQuery.sizeOf(context).width - 100),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: block ? 8 : 2),
            child: Math.tex(
              source,
              mathStyle: block || element.attributes['display'] == 'true'
                  ? MathStyle.display
                  : MathStyle.text,
              textStyle: style,
              onErrorFallback: (_) => Text('公式暂无法渲染：$source', style: style),
            ),
          ),
        ),
      ),
    );
  }
}

class ScriptSyntax extends md.InlineSyntax {
  ScriptSyntax() : super(r'<(sub|sup)>([^<>]+)</\1>');
  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text(match.group(1)!, match.group(2)!));
    return true;
  }
}

class ScriptBuilder extends MarkdownElementBuilder {
  ScriptBuilder(this.sup);
  final bool sup;
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final style = parentStyle ?? DefaultTextStyle.of(context).style;
    return Transform.translate(
      offset: Offset(0, sup ? -5 : 3),
      child: Text(
        element.textContent,
        style: style.copyWith(fontSize: (style.fontSize ?? 14) * .75),
      ),
    );
  }
}

class FormattedMessage extends StatelessWidget {
  const FormattedMessage({super.key, required this.data, this.onTapLink});
  final String data;
  final MarkdownTapLinkCallback? onTapLink;
  @override
  Widget build(BuildContext context) => MarkdownBody(
    data: data,
    selectable: true,
    styleSheet: messageStyle(context),
    inlineSyntaxes: [FormulaSyntax(), ScriptSyntax(), CjkStrongSyntax()],
    blockSyntaxes: [FormulaBlockSyntax(), TableCardSyntax()],
    builders: {...formulaBuilders(), 'tableCard': TableCardBuilder(onTapLink)},
    onTapLink: onTapLink,
    imageBuilder: (_, _, _) => const Text('[远程图片已省略]'),
  );
}

Map<String, MarkdownElementBuilder> formulaBuilders() => {
  'formula': FormulaBuilder(),
  'formulaBlock': FormulaBuilder(block: true),
  'sub': ScriptBuilder(false),
  'sup': ScriptBuilder(true),
};

MarkdownStyleSheet messageStyle(BuildContext context) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final body = theme.textTheme.bodyMedium!.copyWith(fontSize: 16, height: 1.6);
  return MarkdownStyleSheet.fromTheme(theme).copyWith(
    p: body,
    h1: body.copyWith(fontSize: 23, height: 1.35, fontWeight: FontWeight.w700),
    h2: body.copyWith(fontSize: 20, height: 1.4, fontWeight: FontWeight.w700),
    h3: body.copyWith(fontSize: 18, height: 1.4, fontWeight: FontWeight.w600),
    strong: const TextStyle(fontWeight: FontWeight.w700),
    a: body.copyWith(
      color: colors.primary,
      decoration: TextDecoration.underline,
    ),
    blockSpacing: 12,
    listIndent: 18,
    code: body.copyWith(
      fontFamily: 'monospace',
      fontSize: 14,
      backgroundColor: colors.surfaceContainerHighest,
    ),
    codeblockDecoration: BoxDecoration(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
    ),
    codeblockPadding: const EdgeInsets.all(12),
    tableHead: body.copyWith(fontWeight: FontWeight.w700),
    tableBody: body,
    tableHeadAlign: TextAlign.left,
    tableColumnWidth: const ReadableColumnWidth(),
    tableVerticalAlignment: TableCellVerticalAlignment.top,
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    tableHeadCellsDecoration: BoxDecoration(color: colors.surfaceContainerLow),
    tableBorder: TableBorder(
      horizontalInside: BorderSide(color: colors.outlineVariant),
      verticalInside: BorderSide(color: colors.outlineVariant),
    ),
    tablePadding: const EdgeInsets.only(bottom: 5),
    tableScrollbarThumbVisibility: true,
  );
}

/// Cap long paragraphs at a readable width so they wrap within their column.
class ReadableColumnWidth extends IntrinsicColumnWidth {
  const ReadableColumnWidth();
  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      super.minIntrinsicWidth(cells, containerWidth).clamp(76.0, 300.0);
  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      super.maxIntrinsicWidth(cells, containerWidth).clamp(76.0, 300.0);
}

class TableCardSyntax extends md.TableSyntax {
  @override
  md.Node? parse(md.BlockParser parser) {
    final table = super.parse(parser);
    return table is md.Element ? TableCardElement(table) : table;
  }
}

// Keep the table in the AST for inline parsing/reference resolution. The card
// then renders that same parsed table once, with its own scroll viewport.
class TableCardElement extends md.Element {
  TableCardElement(this.table) : super('tableCard', [table]);
  final md.Element table;
  @override
  void accept(md.NodeVisitor visitor) {
    if (visitor.visitElementBefore(this)) visitor.visitElementAfter(this);
  }
}

class TableCardBuilder extends MarkdownElementBuilder {
  TableCardBuilder(this.onTapLink);
  final MarkdownTapLinkCallback? onTapLink;
  @override
  bool isBlockElement() => true;
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => TableCard(
    table: (element as TableCardElement).table,
    onTapLink: onTapLink,
  );
}

class TableCard extends StatelessWidget {
  const TableCard({super.key, required this.table, this.onTapLink});
  final md.Element table;
  final MarkdownTapLinkCallback? onTapLink;

  List<List<String>> get rows => [
    for (final section in table.children!.whereType<md.Element>())
      for (final row in section.children!.whereType<md.Element>())
        [for (final cell in row.children!) cell.textContent],
  ];

  void notice(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> copy(BuildContext context) async {
    await Clipboard.setData(
      ClipboardData(text: rows.map((row) => row.join('\t')).join('\n')),
    );
    if (context.mounted) notice(context, '表格已复制');
  }

  Future<void> download(BuildContext context) async {
    try {
      final csv = rows
          .map(
            (row) =>
                row.map((cell) => '"${cell.replaceAll('"', '""')}"').join(','),
          )
          .join('\r\n');
      final path = await NativeServices.exportTable(csv);
      if (path != null && context.mounted) notice(context, '表格已保存');
    } catch (_) {
      if (context.mounted) notice(context, '表格保存失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: colors.surfaceContainerHighest,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '表格',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '复制表格',
                  onPressed: () => copy(context),
                  icon: const Icon(Icons.copy_outlined, size: 19),
                ),
                IconButton(
                  tooltip: '下载 CSV 表格',
                  onPressed: () => download(context),
                  icon: const Icon(Icons.download_outlined, size: 21),
                ),
                IconButton(
                  tooltip: '全屏查看表格',
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog.fullscreen(
                      child: Scaffold(
                        appBar: AppBar(title: const Text('表格')),
                        body: SafeArea(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(12),
                            child: ParsedTable(
                              table: table,
                              onTapLink: onTapLink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.open_in_full, size: 19),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant),
          ParsedTable(table: table, onTapLink: onTapLink),
        ],
      ),
    );
  }
}

class ParsedTable extends StatefulWidget {
  const ParsedTable({super.key, required this.table, this.onTapLink});
  final md.Element table;
  final MarkdownTapLinkCallback? onTapLink;
  @override
  State<ParsedTable> createState() => _ParsedTableState();
}

class _ParsedTableState extends State<ParsedTable>
    implements MarkdownBuilderDelegate {
  final recognizers = <GestureRecognizer>[];
  final scroll = ScrollController();
  List<TableRow> rows = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    parse();
  }

  @override
  void didUpdateWidget(ParsedTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.table != widget.table) parse();
  }

  void clearRecognizers() {
    for (final recognizer in recognizers) {
      recognizer.dispose();
    }
    recognizers.clear();
  }

  void parse() {
    clearRecognizers();
    final style = messageStyle(context);
    final colors = Theme.of(context).colorScheme;
    rows = [
      for (final section in widget.table.children!.whereType<md.Element>())
        for (final row in section.children!.whereType<md.Element>())
          TableRow(
            decoration: section.tag == 'thead'
                ? BoxDecoration(color: colors.surfaceContainerLow)
                : null,
            children: [
              for (final cell in row.children!.whereType<md.Element>())
                buildCell(cell, style),
            ],
          ),
    ];
  }

  Widget buildCell(md.Element cell, MarkdownStyleSheet style) {
    final header = cell.tag == 'th';
    final children = MarkdownBuilder(
      delegate: this,
      selectable: true,
      styleSheet: style.copyWith(p: header ? style.tableHead : style.tableBody),
      imageDirectory: null,
      imageBuilder: (_, _, _) => const Text('[远程图片已省略]'),
      checkboxBuilder: null,
      bulletBuilder: null,
      builders: formulaBuilders(),
      paddingBuilders: {},
      listItemCrossAxisAlignment: MarkdownListItemCrossAxisAlignment.start,
    ).build([md.Element('p', cell.children)]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: switch (cell.attributes['align']) {
          'center' => CrossAxisAlignment.center,
          'right' => CrossAxisAlignment.end,
          _ => CrossAxisAlignment.start,
        },
        children: children,
      ),
    );
  }

  @override
  GestureRecognizer createLink(String text, String? href, String title) {
    final recognizer = TapGestureRecognizer()
      ..onTap = () => widget.onTapLink?.call(text, href, title);
    recognizers.add(recognizer);
    return recognizer;
  }

  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) =>
      TextSpan(style: styleSheet.code, text: code);
  @override
  void dispose() {
    clearRecognizers();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Scrollbar(
      controller: scroll,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: scroll,
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: constraints.hasBoundedWidth ? constraints.maxWidth : 0,
          ),
          child: Table(
            defaultColumnWidth: const ReadableColumnWidth(),
            defaultVerticalAlignment: TableCellVerticalAlignment.top,
            border: messageStyle(context).tableBorder,
            children: rows,
          ),
        ),
      ),
    ),
  );
}
