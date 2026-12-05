import 'chat_core.dart';

String conversationMarkdown(Conversation conversation) {
  final title = conversation.title.replaceAll(RegExp(r'[\r\n]'), ' ');
  final out = StringBuffer('# $title\n\n导出自 EZ Aliya。附件仅记录名称，不嵌入原文件或图片。\n');
  for (final message in conversation.messages) {
    out.writeln('\n## ${message.role == 'user' ? '你' : 'EZ Aliya'}\n');
    out.writeln(message.text);
    if (message.run != null) {
      final run = message.run!;
      final state =
          {
            'completed': '已完成',
            'failed': '失败，回复可能不完整',
            'stopped': '已停止，回复不完整',
            'running': '进行中，回复不完整',
          }[run.status] ??
          run.status;
      out.writeln(
        '\n> 执行状态：$state；真实工具调用 ${run.toolCount} 次；耗时 ${(run.elapsedMs / 1000).toStringAsFixed(1)} 秒。',
      );
    }
    for (final file in message.attachments) {
      out.writeln('\n附件：${file.name.replaceAll(RegExp(r'[\r\n]'), ' ')}');
    }
    final spec = message.document;
    if (spec != null) {
      out.writeln('\n### 文稿：${spec['title']}（${spec['format']}）\n');
      for (final section in spec['sections'] as List? ?? []) {
        out.writeln('#### ${section['heading']}\n\n${section['body']}\n');
      }
    }
  }
  return out.toString();
}
