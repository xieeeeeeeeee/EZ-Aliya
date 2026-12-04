import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingliao/document_creation.dart';
import 'package:qingliao/chat_core.dart';
import 'package:qingliao/platform_services.dart';
import 'package:flutter/services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'retrieval replaces excerpts once per index and retains generated content',
    () async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('qingliao/native'), (
            call,
          ) async {
            if (call.method == 'resolveDocument') {
              calls++;
              return '相关片段 END200MB';
            }
            return null;
          });
      final file = Attachment(
        name: 'large.txt',
        text: '原始预览',
        documentId: 'abc',
      );
      final generated = ChatMessage('assistant', '准备完成')
        ..document = {
          'format': 'pptx',
          'title': '报告',
          'sections': [
            {'heading': '第二页', 'body': '实际正文'},
          ],
        };
      final result = await NativeServices.resolveAttachments([
        ChatMessage.user('读文件', attachments: [file, file]),
        generated,
      ], '修改第二页');
      expect(calls, 1);
      expect(result.first.attachments.first.text, contains('END200MB'));
      expect(file.text, '原始预览');
      expect(result.last.toApi()['content'], contains('实际正文'));
    },
  );
  test(
    'document specification validates format and sections, strips fences',
    () {
      final spec = parseDocumentSpec(
        '```json\n${jsonEncode({
          'title': '课堂报告',
          'sections': [
            {'heading': '背景', 'body': '中文内容 & <图表>'},
          ],
        })}\n```',
        'pptx',
      );
      expect(spec['format'], 'pptx');
      expect(spec['sections'].length, 1);
    },
  );
  test('empty or oversized model documents fail clearly', () {
    expect(
      () => parseDocumentSpec('{"title":"x","sections":[]}', 'pptx'),
      throwsFormatException,
    );
    expect(
      () => parseDocumentSpec(
        jsonEncode({
          'title': 'x',
          'sections': [
            {'heading': 'x', 'body': 'x' * 80001},
          ],
        }),
        'docx',
      ),
      throwsFormatException,
    );
    expect(
      () => parseDocumentSpec('{"title":"x","sections":[]}', 'exe'),
      throwsFormatException,
    );
  });
  test(
    'indexed attachment metadata persists without embedding entire file',
    () {
      final a = Attachment.fromJson({
        'name': 'large.pdf',
        'text': '已全文索引',
        'documentId': 'abc',
        'sizeBytes': 209715200,
        'characterCount': 1000000,
      });
      expect(a.documentId, 'abc');
      expect(a.toJson()['sizeBytes'], 209715200);
      final c = ChatMessage('assistant', '创建完成')
        ..document = {
          'title': '报告',
          'format': 'pdf',
          'sections': [
            {'heading': '一', 'body': '中文'},
          ],
        };
      expect(ChatMessage.fromJson(c.toJson()).document?['format'], 'pdf');
    },
  );
}
