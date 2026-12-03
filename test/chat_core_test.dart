import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qingliao/chat_core.dart';

void main() {
  for (final effort in [
    'none',
    'minimal',
    'low',
    'medium',
    'high',
    'xhigh',
    'max',
  ]) {
    test('selected effort $effort is sent to the provider', () async {
      final api = ChatApi(
        'https://example.com/v1',
        'x',
        'test',
        reasoningEffort: effort,
        client: MockClient((request) async {
          expect(jsonDecode(request.body)['reasoning_effort'], effort);
          return http.Response(
            'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: [DONE]\n\n',
            200,
          );
        }),
      );
      expect(await api.reply([ChatMessage.user('hi')]).join(), 'OK');
    });
  }
  test('default effort leaves provider default intact', () async {
    final api = ChatApi(
      'https://example.com/v1',
      'x',
      'test',
      client: MockClient((request) async {
        expect(
          jsonDecode(request.body).containsKey('reasoning_effort'),
          isFalse,
        );
        return http.Response(
          'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: [DONE]\n\n',
          200,
        );
      }),
    );
    expect(await api.reply([ChatMessage.user('hi')]).join(), 'OK');
  });
  test('truncated SSE is not accepted as a completed answer', () async {
    final api = ChatApi(
      'https://example.com/v1',
      'x',
      'test',
      client: MockClient(
        (r) async => http.Response(
          'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n',
          200,
        ),
      ),
    );
    await expectLater(
      api.reply([ChatMessage.user('hi')]),
      emitsInOrder(['partial', emitsError(isA<Exception>())]),
    );
  });
  test('SSE preserves Chinese across arbitrary byte boundaries', () async {
    final bytes = utf8.encode(
      'data: {"choices":[{"delta":{"content":"你好"}}]}\r\n\r\ndata: [DONE]\n\n',
    );
    final api = ChatApi(
      'https://example.com/v1/',
      'secret',
      'test',
      client: MockClient.streaming((r, b) async {
        expect(r.url.path, '/v1/chat/completions');
        final request = jsonDecode(utf8.decode(await b.toBytes()));
        expect(request['messages'].last['content'], '你好');
        return http.StreamedResponse(
          Stream.fromIterable(bytes.map((b) => [b])),
          200,
        );
      }),
    );
    expect(await api.reply([ChatMessage.user('你好')]).join(), '你好');
  });
  test('HTTP errors do not expose credentials', () async {
    final api = ChatApi(
      'https://example.com/v1',
      'secret',
      'test',
      client: MockClient(
        (r) async => http.Response('{"error":{"message":"bad secret"}}', 401),
      ),
    );
    await expectLater(
      api.reply([ChatMessage.user('hi')]),
      emitsError(
        predicate(
          (e) =>
              e.toString().contains('密钥') && !e.toString().contains('secret'),
        ),
      ),
    );
  });
  test('attachments survive persistence and remain in multi-turn context', () {
    final m = ChatMessage.user(
      '总结',
      attachments: [
        Attachment(name: 'note.txt', text: '项目内容'),
        Attachment(name: 'a.jpg', image: 'YWJj'),
      ],
    );
    final restored = ChatMessage.fromJson(jsonDecode(jsonEncode(m.toJson())));
    final parts = restored.toApi()['content'] as List;
    expect(parts[0]['text'], contains('项目内容'));
    expect(parts[1]['image_url']['url'], 'data:image/jpeg;base64,YWJj');
    expect(restored.attachments.first.name, 'note.txt');
  });
  test('non-streaming provider responses are supported', () async {
    final api = ChatApi(
      'https://example.com/v1',
      'x',
      'test',
      client: MockClient(
        (r) async => http.Response(
          '{"choices":[{"message":{"content":"reply"}}]}',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    expect(await api.reply([ChatMessage.user('hi')]).join(), 'reply');
  });
  test('empty assistant response fails', () async {
    final api = ChatApi(
      'https://example.com/v1',
      'x',
      'test',
      client: MockClient((r) async => http.Response('data: [DONE]\n\n', 200)),
    );
    await expectLater(
      api.reply([ChatMessage.user('hi')]),
      emitsError(isA<Exception>()),
    );
  });
  test('unsafe endpoints are rejected', () {
    expect(
      () => normalizeEndpoint('http://example.com/v1'),
      throwsFormatException,
    );
    expect(
      normalizeEndpoint('https://example.com/v1/'),
      'https://example.com/v1',
    );
  });
}
