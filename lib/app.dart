import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'formatted_message.dart';
import 'document_creation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'chat_core.dart';
import 'platform_services.dart';
import 'web_search.dart';

class QingliaoApp extends StatelessWidget {
  const QingliaoApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'EZ Aliya',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7C3AED)),
      useMaterial3: true,
    ),
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFA78BFA),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: const ChatPage(),
  );
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final input = TextEditingController();
  final scroll = ScrollController();
  List<Conversation> conversations = [];
  Conversation current = Conversation();
  List<Attachment> pending = [];
  String endpoint = 'https://www.yoyoapi.top/v1',
      apiKey = '',
      model = 'gpt-6.2-sol';
  List<String> models = [];
  String reasoningEffort = '';
  bool webSearch = true;
  bool savingDocument = false;
  bool creatingDocument = false;
  String? documentRetryRequest, documentRetryFormat;
  String webStatus = '正在连接联网服务…';
  bool ready = false, busy = false, picking = false;
  bool historyLoaded = false;
  String? error;
  ChatApi? activeApi;
  int generation = 0;
  Future<void> saveQueue = Future.value();
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      endpoint = prefs.getString('endpoint') ?? endpoint;
      model = prefs.getString('model') ?? model;
      webSearch = prefs.getBool('web_search') ?? true;
      final savedEffort = prefs.getString('reasoning_effort') ?? '';
      reasoningEffort = reasoningEfforts.containsKey(savedEffort)
          ? savedEffort
          : '';
    } catch (_) {
      error = '配置读取失败，请检查设置。';
    }
    try {
      apiKey = await NativeServices.readKey();
    } catch (_) {
      error = '密钥读取失败，请在设置中重新填写。';
    }
    try {
      conversations = await NativeServices.loadHistory();
      historyLoaded = true;
      if (conversations.isNotEmpty) current = conversations.first;
    } catch (_) {
      historyLoaded = false;
      error = '历史读取失败，已暂停保存以保护原始记录。请重试读取。';
    }
    if (mounted) setState(() => ready = true);
    if (historyLoaded) {
      unawaited(NativeServices.pruneIndexes(retainedDocumentIds()));
    }
  }

  void notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  List<String> retainedDocumentIds() => <String>{
    for (final c in conversations)
      for (final m in c.messages)
        for (final a in m.attachments)
          if (a.documentId != null) a.documentId!,
    for (final m in current.messages)
      for (final a in m.attachments)
        if (a.documentId != null) a.documentId!,
    for (final a in pending)
      if (a.documentId != null) a.documentId!,
  }.toList();
  void save() {
    if (!historyLoaded) return;
    final snapshot = conversations
        .map((c) => Conversation.fromJson(c.toJson()))
        .toList();
    saveQueue = saveQueue
        .then((_) => NativeServices.saveHistory(snapshot))
        .then((_) => NativeServices.pruneIndexes(retainedDocumentIds()))
        .catchError((Object e) {
          notice('历史记录保存失败，请检查手机存储空间。');
        });
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  void newChat() {
    if (busy || picking) return;
    setState(() {
      current = Conversation();
      pending = [];
      error = null;
      input.clear();
    });
    unawaited(NativeServices.pruneIndexes(retainedDocumentIds()));
  }

  Future<void> attach() async {
    if (pending.length >= 4) {
      notice('每条消息最多添加 4 个文件。');
      return;
    }
    setState(() => picking = true);
    try {
      final file = await NativeServices.pickFile();
      if (mounted && file != null) {
        setState(() => pending.add(file));
        unawaited(NativeServices.pruneIndexes(retainedDocumentIds()));
      }
    } on PlatformException catch (e) {
      notice(e.message ?? '文件读取失败');
    } catch (_) {
      notice('无法读取文件，请重试。');
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  void stop() {
    generation++;
    activeApi?.close();
    activeApi = null;
    if (current.messages.isNotEmpty &&
        current.messages.last.role == 'assistant' &&
        current.messages.last.text.isEmpty) {
      current.messages.removeLast();
    }
    setState(() {
      busy = false;
      creatingDocument = false;
    });
    save();
  }

  Future<void> send({bool retry = false}) async {
    if (busy || picking) return;
    documentRetryRequest = null;
    documentRetryFormat = null;
    if (!historyLoaded) {
      notice('请先重试读取历史记录，避免覆盖旧数据。');
      return;
    }
    if (apiKey.isEmpty) {
      notice('请先在设置中填入 API 密钥。');
      await settings();
      return;
    }
    if (!retry && input.text.trim().isEmpty && pending.isEmpty) return;
    if (!retry) {
      final message = ChatMessage.user(
        input.text.trim().isEmpty ? '请分析这些附件。' : input.text.trim(),
        attachments: List.of(pending),
      );
      current.messages.add(message);
      if (!conversations.contains(current)) conversations.insert(0, current);
      if (current.messages.length == 1) {
        current.title = message.text.length > 22
            ? message.text.substring(0, 22)
            : message.text;
      }
      pending.clear();
      input.clear();
    } else {
      if (current.messages.isEmpty) return;
      if (current.messages.last.role == 'assistant') {
        current.messages.removeLast();
      }
    }
    final token = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    save();
    await saveQueue;
    if (!mounted || token != generation) return;
    final contextMessages = List<ChatMessage>.of(current.messages);
    final assistant = ChatMessage('assistant', '');
    current.messages.add(assistant);
    setState(() {
      busy = true;
      error = null;
    });
    bottom();
    final api = ChatApi(
      endpoint,
      apiKey,
      model,
      reasoningEffort: reasoningEffort,
      webSearch: webSearch,
      onWebStatus: (status) {
        if (mounted && token == generation && webStatus != status) {
          setState(() => webStatus = status);
        }
      },
    );
    activeApi = api;
    try {
      final query = contextMessages.lastWhere((m) => m.role == 'user').text;
      final resolved = await NativeServices.resolveAttachments(
        contextMessages,
        query,
      );
      if (!mounted || token != generation) return;
      await for (final chunk in api.reply(resolved)) {
        if (!mounted || token != generation) break;
        setState(() => assistant.text += chunk);
        bottom();
      }
    } catch (e) {
      if (mounted && token == generation) {
        current.messages.remove(assistant);
        setState(
          () => error = e is TimeoutException
              ? '连接超时，请重试。'
              : e.toString().startsWith('Exception: ')
              ? e.toString().substring(11)
              : '连接失败，请检查网络或 API 地址。',
        );
      }
    } finally {
      api.close();
      if (mounted && token == generation) {
        setState(() => busy = false);
        activeApi = null;
        save();
      }
    }
  }

  Future<void> saveDocument(Map<String, dynamic> spec) async {
    if (savingDocument) return;
    setState(() => savingDocument = true);
    try {
      final uri = await NativeServices.saveDocument(spec);
      if (uri != null) {
        notice('文件已保存，可在所选目录中打开。');
      } else {
        notice('已取消保存，仍可点击文件卡片再次保存。');
      }
    } on PlatformException catch (e) {
      notice(e.message ?? '文件生成或保存失败');
    } catch (_) {
      notice('文件生成或保存失败，请重试。');
    } finally {
      if (mounted) setState(() => savingDocument = false);
    }
  }

  Future<void> createDocument() async {
    if (busy || picking || savingDocument || !historyLoaded) return;
    if (apiKey.isEmpty) {
      notice('请先在设置中填写 API 密钥。');
      await settings();
      return;
    }
    final requestController = TextEditingController(
      text: input.text.isNotEmpty ? input.text : documentRetryRequest ?? '',
    );
    var format = documentRetryFormat ?? 'pptx';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('创建文件'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: format,
                  decoration: const InputDecoration(labelText: '文件格式'),
                  items: documentFormats.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => update(() => format = value!),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: requestController,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: '内容要求',
                    hintText: '例如：根据这份附件创建一份10页的课堂汇报',
                  ),
                ),
                const SizedBox(height: 8),
                const Text('使用当前对话及附件。生成后点击文件卡片另存到手机；支持可编辑的基础文字排版。'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('生成文件'),
            ),
          ],
        ),
      ),
    );
    final request = requestController.text.trim();
    requestController.dispose();
    if (accepted != true || !mounted) return;
    if (request.isEmpty) {
      notice('请填写文件内容要求。');
      return;
    }
    documentRetryRequest = null;
    documentRetryFormat = null;
    if (pending.isNotEmpty) {
      current.messages.add(
        ChatMessage.user('文件资料', attachments: List.of(pending)),
      );
      pending = [];
    }
    current.messages.add(
      ChatMessage.user('创建 ${format.toUpperCase()}：$request'),
    );
    if (!conversations.contains(current)) conversations.insert(0, current);
    if (current.title == '新对话') {
      current.title = request.length > 24 ? request.substring(0, 24) : request;
    }
    input.clear();
    final token = ++generation;
    setState(() {
      busy = true;
      creatingDocument = true;
      error = null;
    });
    save();
    await saveQueue;
    if (!mounted || token != generation) return;
    final contextMessages = List<ChatMessage>.of(current.messages);
    final assistant = ChatMessage('assistant', '');
    current.messages.add(assistant);
    final api = ChatApi(
      endpoint,
      apiKey,
      model,
      reasoningEffort: reasoningEffort,
    );
    activeApi = api;
    try {
      final resolved = await NativeServices.resolveAttachments(
        contextMessages,
        request,
      );
      if (!mounted || token != generation) return;
      final buffer = StringBuffer();
      await for (final chunk in api.reply([
        ...resolved,
        ChatMessage.user(documentPrompt(request, format)),
      ])) {
        if (token != generation) return;
        buffer.write(chunk);
        if (buffer.length > 200000) {
          throw const FormatException('模型返回内容过长，请减少篇幅。');
        }
      }
      final spec = parseDocumentSpec(buffer.toString(), format);
      if (!mounted || token != generation) return;
      setState(() {
        assistant.document = spec;
        assistant.text =
            '已准备《${spec['title']}》的 ${format.toUpperCase()} 文件内容。点击下方按钮生成并保存。';
      });
      bottom();
    } catch (e) {
      if (mounted && token == generation) {
        current.messages.remove(assistant);
        documentRetryRequest = request;
        documentRetryFormat = format;
        setState(
          () => error = e is FormatException
              ? e.message.toString()
              : '文件内容生成失败，请检查网络、模型和额度后重试。',
        );
      }
    } finally {
      api.close();
      if (mounted && token == generation) {
        setState(() {
          busy = false;
          creatingDocument = false;
        });
        activeApi = null;
        save();
      }
    }
  }

  Future<void> settings() async {
    if (busy) return;
    final result = await Navigator.of(context).push<SettingsResult>(
      MaterialPageRoute(
        builder: (_) =>
            SettingsPage(endpoint: endpoint, apiKey: apiKey, model: model),
      ),
    );
    if (result != null && mounted) {
      setState(() {
        endpoint = result.endpoint;
        apiKey = result.key;
        model = result.model;
        models = result.models;
      });
    }
  }

  Future<void> chooseReasoningEffort() async {
    if (busy) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('思考强度'),
              subtitle: Text('较高强度可能增加等待时间和用量。可用档位由模型决定，切换后从下一次请求生效。'),
            ),
            ...reasoningEfforts.entries.map(
              (entry) => ListTile(
                title: Text(
                  entry.key.isEmpty
                      ? '默认（由模型决定）'
                      : '${entry.value}（${entry.key}）',
                ),
                trailing: reasoningEffort == entry.key
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(context, entry.key),
              ),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => reasoningEffort = selected);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString('reasoning_effort', selected)) {
        throw Exception('save');
      }
    } catch (_) {
      notice('思考强度已切换，但未能保存；重启后可能恢复默认。');
    }
  }

  Future<void> chooseModel() async {
    if (busy) return;
    if (models.isEmpty) {
      await settings();
      return;
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('选择模型')),
            ...models.map(
              (m) => ListTile(
                title: Text(m),
                trailing: m == model ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, m),
              ),
            ),
          ],
        ),
      ),
    );
    if (selected != null) {
      setState(() => model = selected);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('model', selected);
    }
  }

  Future<void> deleteChat(Conversation c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这段对话？'),
        content: const Text('该对话及其附件将从本机移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      setState(() {
        conversations.remove(c);
        if (current == c) {
          current = conversations.isEmpty
              ? Conversation()
              : conversations.first;
        }
      });
      save();
    }
  }

  @override
  void dispose() {
    generation++;
    activeApi?.close();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'EZ Aliya',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              current.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '新建对话',
            onPressed: busy || picking ? null : newChat,
            icon: const Icon(Icons.add_comment_outlined),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: busy ? null : settings,
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '你的对话',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FilledButton.icon(
                  onPressed: busy || picking
                      ? null
                      : () {
                          Navigator.pop(context);
                          newChat();
                        },
                  icon: const Icon(Icons.add),
                  label: const Text('新建对话'),
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: ListView(
                  children: conversations
                      .map(
                        (c) => ListTile(
                          selected: current == c,
                          title: Text(
                            c.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${c.messages.length} 条消息'),
                          enabled: !busy && !picking,
                          onTap: () {
                            setState(() {
                              current = c;
                              pending = [];
                              input.clear();
                              error = null;
                            });
                            Navigator.pop(context);
                          },
                          trailing: IconButton(
                            tooltip: '删除对话',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: busy || picking
                                ? null
                                : () => deleteChat(c),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '对话保存在此设备\n发送内容将交给你配置的 API',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    children: [
                      Material(
                        color: colors.surfaceContainerLow,
                        child: InkWell(
                          onTap: busy ? null : chooseModel,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.auto_awesome_outlined,
                                  size: 20,
                                  color: colors.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    model,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const Icon(Icons.expand_more),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Tooltip(
                            message: '调整思考强度',
                            child: TextButton.icon(
                              onPressed: busy ? null : chooseReasoningEffort,
                              icon: const Icon(Icons.psychology_outlined),
                              label: Text(
                                '思考：${reasoningEfforts[reasoningEffort]}',
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                busy && webSearch
                                    ? (creatingDocument
                                          ? '正在生成文件内容…'
                                          : webStatus)
                                    : '联网搜索 · 可读取公开网页',
                              ),
                            ),
                            Semantics(
                              label: '联网搜索',
                              child: Switch(
                                value: webSearch,
                                onChanged: busy
                                    ? null
                                    : (value) async {
                                        setState(() => webSearch = value);
                                        try {
                                          final prefs =
                                              await SharedPreferences.getInstance();
                                          if (!await prefs.setBool(
                                            'web_search',
                                            value,
                                          )) {
                                            throw Exception();
                                          }
                                        } catch (_) {
                                          notice('联网开关已切换，但保存失败。');
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: current.messages.isEmpty
                            ? emptyState(colors)
                            : ListView.builder(
                                controller: scroll,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 20,
                                ),
                                itemCount: current.messages.length,
                                itemBuilder: (context, index) =>
                                    messageCard(current.messages[index], index),
                              ),
                      ),
                      if (error != null)
                        Container(
                          width: double.infinity,
                          color: colors.errorContainer,
                          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  error!,
                                  style: TextStyle(
                                    color: colors.onErrorContainer,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () {
                                        if (!historyLoaded) {
                                          load();
                                        } else if (current
                                            .messages
                                            .isNotEmpty) {
                                          if (documentRetryRequest != null) {
                                            createDocument();
                                          } else {
                                            send(retry: true);
                                          }
                                        } else {
                                          setState(() => error = null);
                                        }
                                      },
                                child: Text(
                                  !historyLoaded
                                      ? '重试读取'
                                      : current.messages.isEmpty
                                      ? '关闭'
                                      : '重试',
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (pending.isNotEmpty)
                        SizedBox(
                          height: 56,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            children: pending
                                .map(
                                  (a) => Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: InputChip(
                                      label: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 180,
                                        ),
                                        child: Text(
                                          a.name,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      avatar: Icon(
                                        a.image != null
                                            ? Icons.image_outlined
                                            : Icons.description_outlined,
                                        size: 18,
                                      ),
                                      onDeleted: busy || picking
                                          ? null
                                          : () {
                                              setState(() => pending.remove(a));
                                              unawaited(
                                                NativeServices.pruneIndexes(
                                                  retainedDocumentIds(),
                                                ),
                                              );
                                            },
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            IconButton(
                              tooltip: '添加文件',
                              onPressed: busy || picking ? null : attach,
                              icon: picking
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.add_circle_outline),
                            ),
                            IconButton(
                              tooltip: '创建文件',
                              onPressed: busy || picking || savingDocument
                                  ? null
                                  : createDocument,
                              icon: const Icon(Icons.file_present_outlined),
                            ),
                            Expanded(
                              child: TextField(
                                controller: input,
                                minLines: 1,
                                maxLines: 5,
                                enabled: !busy,
                                decoration: const InputDecoration(
                                  hintText: '输入消息…',
                                  contentPadding: EdgeInsets.all(14),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(24),
                                    ),
                                  ),
                                ),
                                textInputAction: TextInputAction.newline,
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton.filled(
                              tooltip: busy ? '停止生成' : '发送消息',
                              onPressed: picking
                                  ? null
                                  : busy
                                  ? stop
                                  : send,
                              icon: Icon(
                                busy ? Icons.stop_rounded : Icons.arrow_upward,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          busy
                              ? '正在生成 · 可随时停止'
                              : picking
                              ? '正在读取并索引文件，请稍候…'
                              : '支持 PDF、DOCX、PPTX、文本、图片 · 单文件 200 MB',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget emptyState(ColorScheme colors) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.forum_outlined, size: 48, color: colors.primary),
              const SizedBox(height: 24),
              const Text(
                '有什么想一起解决的？',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Text(
                '聊个想法，读份文档，或从一张图片开始。',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: ['帮我梳理一个想法', '解释一段代码', '总结这份文件']
                    .map(
                      (s) => ActionChip(
                        label: Text(s),
                        onPressed: () => input.text = s,
                      ),
                    )
                    .toList(),
              ),
              if (apiKey.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: TextButton.icon(
                    onPressed: settings,
                    icon: const Icon(Icons.key_outlined),
                    label: const Text('先连接你的 API'),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget messageCard(ChatMessage message, int index) {
    final colors = Theme.of(context).colorScheme;
    final user = message.role == 'user';
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: user
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              user ? '你' : 'EZ Aliya',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: user
                  ? colors.primaryContainer
                  : colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final a in message.attachments)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: a.image != null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.memory(
                                  base64Decode(a.image!),
                                  height: 150,
                                  fit: BoxFit.contain,
                                  semanticLabel: a.name,
                                ),
                              ),
                              Text(
                                a.name,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          )
                        : Text(
                            '附件：${a.name}${a.documentId != null ? '\n已本地索引，本轮仅发送相关片段' : ''}',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                  ),
                if (message.text.isEmpty)
                  const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (user)
                  SelectableText(message.text)
                else
                  FormattedMessage(
                    data: message.text,
                    onTapLink: (_, href, _) async {
                      if (href == null || !isWebLink(href)) {
                        notice('仅支持网页链接。');
                        return;
                      }
                      try {
                        await NativeServices.openUrl(href);
                      } catch (_) {
                        notice('无法打开链接，请检查是否安装浏览器。');
                      }
                    },
                  ),
              ],
            ),
          ),
          if (!user && message.document != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(
                onPressed: busy || savingDocument
                    ? null
                    : () => saveDocument(message.document!),
                icon: const Icon(Icons.save_alt),
                label: Text(
                  savingDocument
                      ? '正在生成或保存…'
                      : '生成并保存 ${(message.document!['format'] as String).toUpperCase()}',
                ),
              ),
            ),
          if (!user && message.text.isNotEmpty && !busy)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '复制回复',
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: message.text));
                    notice('回复已复制');
                  },
                ),
                if (index == current.messages.length - 1)
                  IconButton(
                    tooltip: '重新生成',
                    icon: const Icon(Icons.refresh, size: 20),
                    onPressed: () => send(retry: true),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class SettingsResult {
  final String endpoint, key, model;
  final List<String> models;
  SettingsResult(this.endpoint, this.key, this.model, this.models);
}

class SettingsPage extends StatefulWidget {
  final String endpoint, apiKey, model;
  const SettingsPage({
    super.key,
    required this.endpoint,
    required this.apiKey,
    required this.model,
  });
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final base = TextEditingController(text: widget.endpoint);
  late final key = TextEditingController(text: widget.apiKey);
  late final model = TextEditingController(text: widget.model);
  bool reveal = false, loading = false;
  List<String> models = [];
  String? status;
  bool failed = false;
  Future<void> testConnection() async {
    setState(() {
      loading = true;
      status = null;
    });
    ChatApi? api;
    try {
      if (key.text.trim().isEmpty) throw const FormatException('请先输入 API 密钥');
      api = ChatApi(base.text, key.text.trim(), model.text.trim());
      final found = await api.models();
      if (mounted) {
        setState(() {
          models = found;
          status = '连接成功，找到 ${found.length} 个模型';
          failed = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          failed = true;
          status = e is FormatException
              ? e.message
              : e.toString().startsWith('Exception: ')
              ? e.toString().substring(11)
              : '连接失败，请检查网络和接口地址。';
        });
      }
    } finally {
      api?.close();
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> persist() async {
    try {
      final normalized = normalizeEndpoint(base.text);
      if (key.text.trim().isEmpty || model.text.trim().isEmpty) {
        throw const FormatException('请填写密钥和模型名称');
      }
      setState(() => loading = true);
      await NativeServices.saveKey(key.text.trim());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('endpoint', normalized);
      await prefs.setString('model', model.text.trim());
      if (mounted) {
        Navigator.pop(
          context,
          SettingsResult(
            normalized,
            key.text.trim(),
            model.text.trim(),
            models,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          failed = true;
          status = e is FormatException ? e.message : '设置保存失败，请重试。';
        });
      }
    }
  }

  @override
  void dispose() {
    base.dispose();
    key.dispose();
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('连接设置')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Text(
                '连接你自己的 AI',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text('密钥由 Android Keystore 加密保存在本机。消息和附件仅发送至你填写的接口。'),
              const SizedBox(height: 28),
              TextField(
                controller: base,
                enabled: !loading,
                decoration: const InputDecoration(
                  labelText: 'API 地址',
                  helperText: 'OpenAI 兼容接口，通常以 /v1 结尾',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
              ),
              const SizedBox(height: 24),
              TextField(
                controller: key,
                enabled: !loading,
                obscureText: !reveal,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'API 密钥',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: reveal ? '隐藏密钥' : '显示密钥',
                    onPressed: () => setState(() => reveal = !reveal),
                    icon: Icon(
                      reveal
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              TextField(
                controller: model,
                enabled: !loading,
                decoration: const InputDecoration(
                  labelText: '模型名称',
                  helperText: '手动填写，或连接后从下方选择',
                  border: OutlineInputBorder(),
                ),
                autocorrect: false,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: loading ? null : testConnection,
                icon: loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.link),
                label: const Text('测试连接并获取模型'),
              ),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    status!,
                    style: TextStyle(
                      color: failed
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              if (models.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: models
                      .map(
                        (m) => ChoiceChip(
                          label: Text(m),
                          selected: model.text == m,
                          onSelected: loading
                              ? null
                              : (_) => setState(() => model.text = m),
                        ),
                      )
                      .toList(),
                ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: loading ? null : persist,
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('保存设置'),
                ),
              ),
              const SizedBox(height: 32),
              const Text('文件说明', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text(
                '单文件最大200 MB。PDF、DOCX、PPTX和文本在本机读取并索引；每轮发送相关片段，不能代表模型一次看完全文。图片压缩后交给视觉模型。扫描PDF需先OCR；旧DOC/PPT需另存新格式。可创建并保存PPTX、DOCX、PDF。',
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'EZ Aliya',
                  applicationVersion: '1.0.7',
                ),
                child: const Text('开源许可'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
