import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qingliao/chat_core.dart';

Map<String, dynamic> result({
  String status = 'completed',
  bool search = true,
}) => {
  'status': status,
  'output': [
    if (search) {'type': 'web_search_call', 'status': 'completed'},
    {
      'type': 'message',
      'content': [
        {
          'type': 'output_text',
          'text': '官网信息',
          'annotations': [
            {
              'type': 'url_citation',
              'title': 'OpenAI',
              'url': 'https://openai.com/',
            },
            {
              'type': 'url_citation',
              'title': '坏链接',
              'url': 'javascript:alert(1)',
            },
          ],
        },
      ],
    },
  ],
};

void main() {
  test(
    'web mode uses Responses with search, effort, history and images',
    () async {
      final api = ChatApi(
        'https://example.com/v1',
        'secret',
        'model',
        webSearch: true,
        reasoningEffort: 'high',
        client: MockClient((r) async {
          expect(r.url.path, '/v1/responses');
          final body = jsonDecode(r.body);
          expect(body['tools'], [
            {'type': 'web_search'},
          ]);
          expect(body['tool_choice'], 'required');
          expect(body['reasoning']['effort'], 'high');
          expect(body['input'][1]['content'][0]['type'], 'output_text');
          expect(body['input'][2]['content'][1]['type'], 'input_image');
          expect(body['input'][2]['content'][0]['text'], contains('文件文字'));
          return http.Response.bytes(utf8.encode(jsonEncode(result())), 200);
        }),
      );
      final text = await api.reply([
        ChatMessage.user('你好'),
        ChatMessage('assistant', '你好'),
        ChatMessage.user(
          '看图片和文件',
          attachments: [
            Attachment(name: 'doc', text: '文件文字'),
            Attachment(name: 'pic', image: 'YWJj'),
          ],
        ),
      ]).join();
      expect(text, contains('官网信息'));
      expect(text, contains('[OpenAI](https://openai.com/)'));
      expect(text, isNot(contains('javascript:')));
    },
  );
  for (final scenario in ['no search', 'incomplete', 'http error']) {
    test('web mode rejects $scenario instead of claiming searched', () async {
      final api = ChatApi(
        'https://example.com/v1',
        'secret',
        'model',
        webSearch: true,
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode(
                result(
                  search: scenario != 'no search',
                  status: scenario == 'incomplete' ? 'incomplete' : 'completed',
                ),
              ),
            ),
            scenario == 'http error' ? 400 : 200,
          ),
        ),
      );
      await expectLater(
        api.reply([ChatMessage.user('搜索')]),
        emitsError(isA<Exception>()),
      );
    });
  }
}
