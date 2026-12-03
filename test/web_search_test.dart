import 'dart:convert';
import 'dart:async';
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
  for (final ending in ['truncated', 'failed', 'complete']) {
    test('stream $ending retains completion checks and source links', () async {
      String event(Map<String, dynamic> data) =>
          'data: ${jsonEncode(data)}\r\n\r\n';
      final wire =
          event({
            'type': 'response.output_item.done',
            'item': {'type': 'web_search_call', 'status': 'completed'},
          }) +
          event({'type': 'response.output_text.delta', 'delta': '官网信息'}) +
          (ending == 'complete'
              ? event({'type': 'response.completed', 'response': result()})
              : ending == 'failed'
              ? event({'type': 'response.failed'})
              : '');
      final phases = <String>[];
      final api = ChatApi(
        'https://example.com/v1',
        'secret',
        'model',
        webSearch: true,
        onWebStatus: phases.add,
        client: MockClient.streaming((request, body) async {
          expect(
            jsonDecode(utf8.decode(await body.toBytes()))['stream'],
            isTrue,
          );
          return http.StreamedResponse(
            Stream.fromIterable(utf8.encode(wire).map((b) => [b])),
            200,
          );
        }),
      );
      final values = <String>[];
      if (ending == 'complete') {
        await for (final chunk in api.reply([ChatMessage.user('搜索')])) {
          values.add(chunk);
        }
        expect(values.join().split('官网信息').length, 2);
        expect(values.join(), contains('[OpenAI](https://openai.com/)'));
        expect(phases, contains('正在生成回答…'));
      } else {
        await expectLater(
          api.reply([ChatMessage.user('搜索')]),
          emitsInOrder(['官网信息', emitsError(isA<Exception>())]),
        );
      }
      api.close();
    });
  }
  test('web answer appears before slow response finishes', () async {
    final transport = StreamController<List<int>>();
    final first = Completer<void>();
    final output = <String>[];
    final api = ChatApi(
      'https://example.com/v1',
      'secret',
      'model',
      webSearch: true,
      client: MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          transport.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      ),
    );
    void event(Map<String, dynamic> data) =>
        transport.add(utf8.encode('data: ${jsonEncode(data)}\n\n'));
    final subscription = api.reply([ChatMessage.user('搜索')]).listen((chunk) {
      output.add(chunk);
      if (!first.isCompleted) first.complete();
    });
    event({
      'type': 'response.output_item.done',
      'item': {'type': 'web_search_call', 'status': 'completed'},
    });
    event({'type': 'response.output_text.delta', 'delta': '官网信息'});
    try {
      await first.future.timeout(const Duration(milliseconds: 300));
      expect(output.join(), '官网信息');
    } finally {
      event({'type': 'response.completed', 'response': result()});
      await transport.close();
      await subscription.cancel();
      api.close();
    }
  });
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
