import 'dart:convert';
import 'package:flutter/services.dart';
import 'chat_core.dart';

class NativeServices {
  static Future<void> openUrl(String url) =>
      channel.invokeMethod('openUrl', url);
  static const channel = MethodChannel('qingliao/native');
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
