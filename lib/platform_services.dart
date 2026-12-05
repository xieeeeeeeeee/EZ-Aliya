import 'dart:convert';
import 'package:flutter/services.dart';
import 'chat_core.dart';
import 'conversation_export.dart';

class NativeServices {
  static Future<String?> exportConversation(
    Conversation conversation, {
    bool share = false,
  }) => channel.invokeMethod<String>('exportConversation', {
    'title': conversation.title,
    'content': conversationMarkdown(conversation),
    'share': share,
  });
  static Future<void> openUrl(String url) =>
      channel.invokeMethod('openUrl', url);
  static const channel = MethodChannel('qingliao/native');
  static Future<void> pruneIndexes(List<String> retained) async {
    try {
      await channel.invokeMethod('pruneIndexes', retained);
    } catch (_) {
      /* Retry on the next save. */
    }
  }

  static Future<String?> saveDocument(Map<String, dynamic> spec) =>
      channel.invokeMethod<String>('saveDocument', spec);
  static Future<List<ChatMessage>> resolveAttachments(
    List<ChatMessage> messages,
    String query,
  ) async {
    final cache = <String, String>{};
    final result = <ChatMessage>[];
    for (final message in messages) {
      final files = <Attachment>[];
      for (final file in message.attachments) {
        if (file.documentId == null) {
          files.add(file);
          continue;
        }
        final id = file.documentId!;
        final content =
            cache[id] ??
            await channel.invokeMethod<String>('resolveDocument', {
              'documentId': id,
              'query': query,
            });
        if (content == null || content.isEmpty) {
          throw const FormatException('附件索引读取失败，请重新添加文件');
        }
        cache[id] = content;
        files.add(Attachment(name: file.name, text: content));
      }
      result.add(
        ChatMessage(message.role, message.text, files)
          ..document = message.document
          ..run = message.run,
      );
    }
    return result;
  }

  static Future<String> readKey() async {
    try {
      return await channel.invokeMethod<String>('readKey') ?? '';
    } on MissingPluginException {
      return '';
    }
  }

  static Future<void> saveKey(String key) =>
      channel.invokeMethod('saveKey', key);
  static Future<Attachment?> pickFile() async {
    final result = await channel.invokeMapMethod<String, dynamic>('pickFile');
    return result == null
        ? null
        : Attachment.fromJson(Map<String, dynamic>.from(result));
  }

  static Future<List<Conversation>> loadHistory() async {
    try {
      final raw = await channel.invokeMethod<String>('readHistory');
      if (raw == null || raw.isEmpty) return [];
      return (jsonDecode(raw) as List)
          .map((c) => Conversation.fromJson(Map<String, dynamic>.from(c)))
          .toList();
    } on MissingPluginException {
      return [];
    }
  }

  static Future<void> saveHistory(List<Conversation> conversations) =>
      channel.invokeMethod(
        'saveHistory',
        jsonEncode(conversations.map((c) => c.toJson()).toList()),
      );
}
