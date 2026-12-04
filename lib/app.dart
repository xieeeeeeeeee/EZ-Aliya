import 'dart:async';
import 'dart:convert';
import 'app_theme.dart';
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
    theme: aliyaTheme(Brightness.light),
    darkTheme: aliyaTheme(Brightness.dark),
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
  String conversationQuery = '';
  bool followLatest = true;
  final scaffoldKey = GlobalKey<ScaffoldState>();
  ChatApi? activeApi;
  int generation = 0;
  Future<void> saveQueue = Future.value();
  @override
  void initState() {
    super.initState();
    scroll.addListener(trackScroll);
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
    if (mounted && current.messages.isNotEmpty) bottom(force: true);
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

  void trackScroll() {
    if (!scroll.hasClients) return;
    final nearBottom = scroll.position.extentAfter < 120;
    if (followLatest != nearBottom) setState(() => followLatest = nearBottom);
  }

  void bottom({bool force = false}) {
    if (!force && !followLatest) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients && (force || followLatest)) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  void newChat() {
    if (busy || picking) return;
    setState(() {
      followLatest = true;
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

  Future<void> createDocument({String? preferredFormat}) async {
    if (busy || picking || savingDocument || !historyLoaded) return;
    if (apiKey.isEmpty) {
      notice('请先在设置中填写 API 密钥。');
      await settings();
      return;
    }
    final requestController = TextEditingController(
      text: input.text.isNotEmpty ? input.text : documentRetryRequest ?? '',
    );
    var format = preferredFormat ?? documentRetryFormat ?? 'pptx';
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

  Future<void> toggleWeb(bool value) async {
    setState(() => webSearch = value);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool('web_search', value)) throw Exception();
    } catch (_) {
      notice('联网开关已切换，但保存失败。');
    }
  }

  Future<void> showTools() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  '添加到对话',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              ),
              for (final item in [
                (
                  'upload',
                  Icons.upload_file_outlined,
                  '上传附件',
                  'PDF、DOCX、PPTX、文本或图片',
                ),
                ('pptx', Icons.slideshow_outlined, '创建 PPTX', '把想法整理为演示文稿'),
                ('docx', Icons.article_outlined, '创建 DOCX', '起草一份可编辑的文档'),
                ('pdf', Icons.picture_as_pdf_outlined, '创建 PDF', '生成便于分享的文件'),
              ])
                ListTile(
                  minVerticalPadding: 12,
                  leading: Icon(
                    item.$2,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: Text(item.$3),
                  subtitle: Text(item.$4),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: () => Navigator.pop(context, item.$1),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text(
                  '单文件最大 200 MB · 每条消息最多 4 个附件',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'upload') {
      await attach();
    } else {
      await createDocument(preferredFormat: action);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      key: scaffoldKey,
      appBar: AppBar(
        toolbarHeight: 64,
        leading: IconButton(
          tooltip: '打开会话',
          onPressed: () => scaffoldKey.currentState?.openDrawer(),
          icon: const Icon(Icons.menu_rounded),
        ),
        title: Tooltip(
          message: '选择模型',
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: busy ? null : chooseModel,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'EZ Aliya',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                          ),
                        ),
                        Text(
                          model,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                ],
              ),
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: '新建对话',
            onPressed: busy || picking ? null : newChat,
            icon: const Icon(Icons.edit_square, size: 22),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: busy ? null : settings,
            icon: const Icon(Icons.tune_rounded, size: 22),
          ),
        ],
      ),
      drawer: conversationDrawer(colors),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: current.messages.isEmpty
                                  ? emptyState(colors)
                                  : ListView.builder(
                                      controller: scroll,
                                      keyboardDismissBehavior:
                                          ScrollViewKeyboardDismissBehavior
                                              .onDrag,
                                      padding: const EdgeInsets.fromLTRB(
                                        20,
                                        24,
                                        20,
                                        24,
                                      ),
                                      itemCount: current.messages.length,
                                      itemBuilder: (context, index) =>
                                          messageCard(
                                            current.messages[index],
                                            index,
                                          ),
                                    ),
                            ),
                            if (!followLatest && current.messages.isNotEmpty)
                              Positioned(
                                right: 16,
                                bottom: 12,
                                child: Material(
                                  color: colors.surface,
                                  elevation: 3,
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    tooltip: '回到最新消息',
                                    onPressed: () {
                                      setState(() => followLatest = true);
                                      bottom(force: true);
                                    },
                                    icon: const Icon(
                                      Icons.arrow_downward_rounded,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (error != null)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * .22,
                          ),
                          child: SingleChildScrollView(
                            child: Container(
                              margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                              padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                              decoration: BoxDecoration(
                                color: colors.errorContainer,
                                borderRadius: BorderRadius.circular(16),
                              ),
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
                                              if (documentRetryRequest !=
                                                  null) {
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
                          ),
                        ),
                      composer(colors),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget conversationDrawer(ColorScheme colors) => Drawer(
    child: SafeArea(
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.primary,
                  size: 24,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    '你的对话',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '关闭会话',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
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
              icon: const Icon(Icons.add_rounded),
              label: const Text('新建对话'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              decoration: const InputDecoration(
                hintText: '搜索对话',
                prefixIcon: Icon(Icons.search_rounded),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
              onChanged: (value) => setState(() => conversationQuery = value),
            ),
          ),
          SizedBox(
            child: ListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final c in conversations.where(
                  (c) => c.title.toLowerCase().contains(
                    conversationQuery.trim().toLowerCase(),
                  ),
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      selected: current == c,
                      selectedTileColor: colors.primaryContainer,
                      selectedColor: colors.onPrimaryContainer,
                      title: Text(
                        c.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${c.messages.length} 条消息',
                        style: const TextStyle(fontSize: 12),
                      ),
                      enabled: !busy && !picking,
                      onTap: () {
                        setState(() {
                          current = c;
                          pending = [];
                          input.clear();
                          error = null;
                          followLatest = true;
                        });
                        Navigator.pop(context);
                        bottom(force: true);
                      },
                      trailing: IconButton(
                        tooltip: '删除对话',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                        ),
                        onPressed: busy || picking ? null : () => deleteChat(c),
                      ),
                    ),
                  ),
                if (conversations.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '从一个想法开始，你的对话会保存在这里',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(indent: 24, endIndent: 24),
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('连接设置'),
            onTap: busy
                ? null
                : () {
                    Navigator.pop(context);
                    settings();
                  },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
            child: Text(
              '对话保存在此设备 · 发送内容将交给你配置的 API',
              style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
            ),
          ),
        ],
      ),
    ),
  );

  Widget composer(ColorScheme colors) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .65)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pending.isNotEmpty)
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                children: pending
                    .map(
                      (a) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InputChip(
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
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
          TextField(
            controller: input,
            minLines: 1,
            maxLines: MediaQuery.sizeOf(context).height < 450 ? 2 : 5,
            enabled: !busy,
            style: const TextStyle(fontSize: 16, height: 1.5),
            decoration: const InputDecoration(
              hintText: '输入消息…',
              filled: false,
              contentPadding: EdgeInsets.fromLTRB(18, 16, 18, 12),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            textInputAction: TextInputAction.newline,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 8, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: '添加文件',
                  onPressed: busy || picking ? null : showTools,
                  icon: picking
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_rounded, size: 26),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Tooltip(
                          message: '调整思考强度',
                          child: TextButton.icon(
                            onPressed: busy ? null : chooseReasoningEffort,
                            style: TextButton.styleFrom(
                              foregroundColor: reasoningEffort.isEmpty
                                  ? colors.onSurfaceVariant
                                  : colors.primary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            icon: const Icon(
                              Icons.psychology_outlined,
                              size: 18,
                            ),
                            label: Text(
                              '思考：${reasoningEfforts[reasoningEffort]}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                        Tooltip(
                          message: '联网搜索',
                          child: FilterChip(
                            key: const ValueKey('web-search-toggle'),
                            selected: webSearch,
                            showCheckmark: false,
                            avatar: Icon(
                              Icons.language_rounded,
                              size: 17,
                              color: webSearch
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                            label: const Text(
                              '联网',
                              style: TextStyle(fontSize: 12),
                            ),
                            onSelected: busy ? null : toggleWeb,
                            materialTapTargetSize: MaterialTapTargetSize.padded,
                          ),
                        ),
                        IconButton(
                          tooltip: '创建文件',
                          onPressed: busy || picking || savingDocument
                              ? null
                              : createDocument,
                          icon: const Icon(Icons.note_add_outlined, size: 21),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton.filled(
                  tooltip: busy ? '停止生成' : '发送消息',
                  onPressed: picking
                      ? null
                      : busy
                      ? stop
                      : () {
                          followLatest = true;
                          send();
                        },
                  icon: Icon(
                    busy ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                  ),
                ),
              ],
            ),
          ),
          if (busy || picking)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  const SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      picking
                          ? '正在读取并索引文件，请稍候…'
                          : creatingDocument
                          ? '正在生成文件内容…'
                          : webSearch
                          ? webStatus
                          : '正在生成 · 可随时停止',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  Widget emptyState(ColorScheme colors) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(23),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 32,
                  color: colors.primary,
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                '有什么想一起解决的？',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 25,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.7,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '把复杂的事，慢慢聊清楚。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 28),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  children: [
                    for (final item in [
                      (Icons.lightbulb_outline_rounded, '梳理一个想法', '帮我梳理一个想法'),
                      (Icons.code_rounded, '解释一段代码', '解释一段代码'),
                      (Icons.description_outlined, '总结这份文件', '总结这份文件'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => input.text = item.$3,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    item.$1,
                                    size: 20,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.$2,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                  Icon(
                                    Icons.north_west_rounded,
                                    size: 16,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (apiKey.isEmpty)
                TextButton.icon(
                  onPressed: settings,
                  icon: const Icon(Icons.key_outlined, size: 18),
                  label: const Text('先连接你的 API'),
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
            padding: user
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
                : EdgeInsets.zero,
            decoration: BoxDecoration(
              color: user ? colors.primaryContainer : Colors.transparent,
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
                        : Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              border: Border.all(color: colors.outlineVariant),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: colors.primaryContainer,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    Icons.description_outlined,
                                    color: colors.primary,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        a.name,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        a.documentId != null
                                            ? '已本地索引 · 按需发送相关片段'
                                            : '对话附件',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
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
                  SelectableText(
                    message.text,
                    style: const TextStyle(fontSize: 16, height: 1.6),
                  )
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
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.article_outlined, color: colors.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            message.document!['title'] as String? ?? '生成的文件',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        '内容已就绪 · 另存到手机后即可使用',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy || savingDocument
                          ? null
                          : () => saveDocument(message.document!),
                      icon: const Icon(Icons.save_alt_rounded, size: 20),
                      label: Text(
                        savingDocument
                            ? '正在生成或保存…'
                            : '生成并保存 ${(message.document!['format'] as String).toUpperCase()}',
                      ),
                    ),
                  ],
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
                  applicationVersion: '1.0.8',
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
