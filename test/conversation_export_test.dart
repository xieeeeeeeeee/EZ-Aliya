import 'package:flutter_test/flutter_test.dart';
import 'package:qingliao/chat_core.dart';
import 'package:qingliao/conversation_export.dart';

void main() {
  test(
    'Markdown export preserves math, files and structured documents without binary payloads',
    () {
      final message = ChatMessage('assistant', r'方程 \(x^2\)')
        ..document = {
          'format': 'pptx',
          'title': '课题',
          'sections': [
            {'heading': '结论', 'body': '实际正文'},
          ],
        };
      final chat = Conversation(
        title: '学习笔记',
        messages: [
          ChatMessage.user(
            '分析附件',
            attachments: [
              Attachment(name: 'photo.jpg', image: 'BINARY_SENTINEL'),
            ],
          ),
          message,
        ],
      );
      final text = conversationMarkdown(chat);
      expect(text, contains(r'\(x^2\)'));
      expect(text, contains('photo.jpg'));
      expect(text, contains('实际正文'));
      expect(text, isNot(contains('BINARY_SENTINEL')));
    },
  );
}
