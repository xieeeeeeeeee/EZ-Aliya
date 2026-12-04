import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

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
    inlineSyntaxes: [FormulaSyntax(), ScriptSyntax()],
    blockSyntaxes: [FormulaBlockSyntax()],
    builders: {
      'formula': FormulaBuilder(),
      'formulaBlock': FormulaBuilder(block: true),
      'sub': ScriptBuilder(false),
      'sup': ScriptBuilder(true),
    },
    onTapLink: onTapLink,
    imageBuilder: (_, _, _) => const Text('[远程图片已省略]'),
  );
}
