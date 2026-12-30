import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;
import 'app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'formatted_message.dart';
import 'flagship_ui.dart';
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
    theme: aliyaTheme(),
    themeMode: ThemeMode.dark,
    home: const ChatPage(),
  );
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, this.clientFactory});
  final http.Client Function()? clientFactory;
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final input = TextEditingController();
  final scroll = ScrollController(keepScrollOffset: false);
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
  bool drawerOpen = false;
  bool followLatest = true;
  final scaffoldKey = GlobalKey<ScaffoldState>();
  ChatApi? activeApi;
  int generation = 0;
  bool queuePaused = true;
  ChatMessage? activeAssistant;
  Future<void> saveQueue = Future.value();
  String? backgroundReplyId;
  Timer? backgroundCheckpoint;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeServices.backgroundEvents.setMethodCallHandler((call) async {
      if (call.method != 'interrupted' || !mounted || !busy) return;
      final args = call.arguments as Map;
      if (args['id'] != backgroundReplyId) return;
      stop();
      if (args['reason'] == 'timeout') {
        notice('后台运行已到系统或单次时限，已停止并保存当前内容。');
      }
    });
    scroll.addListener(trackScroll);
    load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (busy && state != AppLifecycleState.resumed) save();
  }

  Future<void> beginBackground(int token) async {
    final id = '$token:${DateTime.now().microsecondsSinceEpoch}';
    backgroundReplyId = id;
    final protected = await NativeServices.beginBackgroundReply(id);
    if (mounted && token == generation) {
      if (!protected) notice('系统未允许后台保护，切换应用可能中断回复。');
      backgroundCheckpoint?.cancel();
      backgroundCheckpoint = Timer.periodic(const Duration(seconds: 3), (_) {
        if (busy &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          save();
        }
      });
    }
  }

  void backgroundStage(String stage) {
    final id = backgroundReplyId;
    if (id != null) unawaited(NativeServices.updateBackgroundReply(id, stage));
  }

  Future<void> endBackground(String status) async {
    backgroundCheckpoint?.cancel();
    backgroundCheckpoint = null;
    final id = backgroundReplyId;
    backgroundReplyId = null;
    if (id != null) await NativeServices.endBackgroundReply(id, status);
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
      for (final m in [...c.messages, ...c.queuedMessages])
        for (final a in m.attachments)
          if (a.documentId != null) a.documentId!,
    for (final m in [...current.messages, ...current.queuedMessages])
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
    final nearBottom = scroll.position.extentBefore < 120;
    if (followLatest != nearBottom) setState(() => followLatest = nearBottom);
  }

  void bottom({bool force = false}) {
    if (!force && !followLatest) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients && (force || followLatest)) {
        scroll.jumpTo(scroll.position.minScrollExtent);
      }
    });
  }

  void newChat() {
    if (busy || picking) return;
    setState(() {
      followLatest = true;
      current = Conversation();
      queuePaused = true;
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
    activeAssistant?.run?.finish(status: 'stopped');
    if (activeAssistant?.text.isEmpty ?? false) {
      activeAssistant!.text = '已停止生成。';
    }
    activeAssistant = null;
    setState(() {
      busy = false;
      creatingDocument = false;
      queuePaused = true;
    });
    save();
    unawaited(endBackground('stopped'));
  }

  void enqueueDraft() {
    if (picking || !historyLoaded) return;
    if (input.text.trim().isEmpty && pending.isEmpty) return;
    if (current.queuedMessages.length >= 10) {
      notice('最多排队 10 条消息，请先移除或发送。');
      return;
    }
    setState(() {
      current.queuedMessages.add(
        ChatMessage.user(
          input.text.trim().isEmpty ? '请分析这些附件。' : input.text.trim(),
          attachments: List.of(pending),
        ),
      );
      if (!conversations.contains(current)) conversations.insert(0, current);
      input.clear();
      pending.clear();
    });
    save();
  }

  Future<void> dispatchQueued(
    ChatMessage message, {
    bool interrupt = false,
  }) async {
    if (!current.queuedMessages.contains(message) || picking) return;
    if (busy && !interrupt) return;
    if (busy) stop();
    await send(queued: message);
  }

  Future<void> send({bool retry = false, ChatMessage? queued}) async {
    if (busy) {
      if (!retry && queued == null) enqueueDraft();
      return;
    }
    if (picking) return;
    if (!historyLoaded) {
      notice('请先重试读取历史记录，避免覆盖旧数据。');
      return;
    }
    if (apiKey.isEmpty) {
      notice('请先在设置中填入 API 密钥。');
      await settings();
      return;
    }
    if (queued != null && !current.queuedMessages.contains(queued)) return;
    if (!retry &&
        queued == null &&
        input.text.trim().isEmpty &&
        pending.isEmpty) {
      return;
    }
    documentRetryRequest = null;
    documentRetryFormat = null;
    if (!retry) {
      final message =
          queued ??
          ChatMessage.user(
            input.text.trim().isEmpty ? '请分析这些附件。' : input.text.trim(),
            attachments: List.of(pending),
          );
      if (queued != null) {
        current.queuedMessages.remove(queued);
        queuePaused = false;
      } else {
        if (current.queuedMessages.isEmpty) queuePaused = false;
        pending.clear();
        input.clear();
      }
      current.messages.add(message);
      if (!conversations.contains(current)) conversations.insert(0, current);
      if (current.messages.length == 1) {
        current.title = message.text.length > 22
            ? message.text.substring(0, 22)
            : message.text;
      }
    } else {
      if (current.messages.isEmpty) return;
      if (current.messages.last.role == 'assistant') {
        current.messages.removeLast();
      }
    }
    final token = ++generation;
    final contextMessages = List<ChatMessage>.of(current.messages);
    final run = RunLog()..stage('准备对话');
    final assistant = ChatMessage('assistant', '')..run = run;
    current.messages.add(assistant);
    activeAssistant = assistant;
    setState(() {
      busy = true;
      error = null;
    });
    save();
    bottom();
    await beginBackground(token);
    await saveQueue;
    if (!mounted || token != generation) return;
    ChatApi? api;
    var completed = false;
    try {
      api = ChatApi(
        endpoint,
        apiKey,
        model,
        client: widget.clientFactory?.call(),
        reasoningEffort: reasoningEffort,
        webSearch: webSearch,
        onTool: (label) {
          if (mounted && token == generation) {
            setState(
              () => run.addTool(switch (label) {
                'search' || 'web_search' => '网页搜索',
                'open_page' => '读取网页',
                'find' => '页内查找',
                _ => label,
              }),
            );
          }
        },
        onWebStatus: (status) {
          if (mounted && token == generation && webStatus != status) {
            setState(() {
              webStatus = status;
              run.stage(status);
              backgroundStage(status);
            });
          }
        },
      );
      activeApi = api;
      run.stage('读取对话与附件');
      final query = contextMessages.lastWhere((m) => m.role == 'user').text;
      final resolved = await NativeServices.resolveAttachments(
        contextMessages,
        query,
      );
      if (!mounted || token != generation) return;
      setState(() => run.stage('连接模型服务'));
      backgroundStage('正在思考，可切换应用或锁屏');
      var outputStarted = false;
      await for (final chunk in api.reply(resolved)) {
        if (!mounted || token != generation) return;
        setState(() {
          if (!outputStarted) {
            run.stage('接收回复');
            outputStarted = true;
            backgroundStage('正在接收回复');
          }
          assistant.text += chunk;
        });
        bottom();
      }
      completed = true;
      run.finish();
    } catch (e) {
      if (mounted && token == generation) {
        run.finish(status: 'failed');
        if (assistant.text.isEmpty) assistant.text = '回复未完成。';
        setState(() {
          queuePaused = true;
          error = e is TimeoutException
              ? '连接超时，请重试。'
              : e.toString().startsWith('Exception: ')
              ? e.toString().substring(11)
              : '连接失败，请检查网络或 API 地址。';
        });
      }
    } finally {
      api?.close();
      if (mounted && token == generation) {
        setState(() => busy = false);
        activeApi = null;
        activeAssistant = null;
        save();
        if (completed && !queuePaused && current.queuedMessages.isNotEmpty) {
          unawaited(dispatchQueued(current.queuedMessages.first));
        } else {
          await saveQueue;
          if (mounted && token == generation) await endBackground(run.status);
        }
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
    final dialogRoute = DialogRoute<bool>(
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
    final accepted = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(dialogRoute);
    final request = requestController.text.trim();
    unawaited(dialogRoute.completed.then((_) => requestController.dispose()));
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
    final contextMessages = List<ChatMessage>.of(current.messages);
    final run = RunLog()..stage('准备文件生成');
    final assistant = ChatMessage('assistant', '')..run = run;
    activeAssistant = assistant;
    current.messages.add(assistant);
    if (current.queuedMessages.isEmpty) queuePaused = false;
    setState(() {
      busy = true;
      creatingDocument = true;
      error = null;
    });
    save();
    await beginBackground(token);
    await saveQueue;
    if (!mounted || token != generation) return;
    ChatApi? api;
    try {
      api = ChatApi(
        endpoint,
        apiKey,
        model,
        reasoningEffort: reasoningEffort,
        client: widget.clientFactory?.call(),
        onTool: (label) {
          if (mounted && token == generation) {
            setState(
              () => run.addTool(switch (label) {
                'search' || 'web_search' => '网页搜索',
                'open_page' => '读取网页',
                'find' => '页内查找',
                _ => label,
              }),
            );
          }
        },
      );
      activeApi = api;
      run.stage('读取文件资料');
      final resolved = await NativeServices.resolveAttachments(
        contextMessages,
        request,
      );
      if (!mounted || token != generation) return;
      setState(() => run.stage('连接模型生成文件内容'));
      backgroundStage('正在生成文件内容，可切换应用或锁屏');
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
      run.stage('校验文件内容');
      final spec = parseDocumentSpec(buffer.toString(), format);
      if (!mounted || token != generation) return;
      setState(() {
        run.finish();
        assistant.document = spec;
        assistant.text =
            '已准备《${spec['title']}》的 ${format.toUpperCase()} 文件内容。点击下方按钮生成并保存。';
      });
      bottom();
    } catch (e) {
      if (mounted && token == generation) {
        run.finish(status: 'failed');
        assistant.text = '文件内容生成未完成。';
        queuePaused = true;
        documentRetryRequest = request;
        documentRetryFormat = format;
        setState(
          () => error = e is FormatException
              ? e.message.toString()
              : '文件内容生成失败，请检查网络、模型和额度后重试。',
        );
      }
    } finally {
      api?.close();
      if (mounted && token == generation) {
        setState(() {
          busy = false;
          creatingDocument = false;
        });
        activeApi = null;
        activeAssistant = null;
        save();
        if (run.status == 'completed' &&
            !queuePaused &&
            current.queuedMessages.isNotEmpty) {
          unawaited(dispatchQueued(current.queuedMessages.first));
        } else {
          await saveQueue;
          if (mounted && token == generation) await endBackground(run.status);
        }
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
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: AnimationStyle(
        duration: uiMotion(context),
        reverseDuration: uiMotion(context),
      ),
      builder: (context) => GlassSurface(
        child: SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('选择模型')),
              ...models.map(
                (m) => ListTile(
                  title: Text(m, style: mono.copyWith(fontSize: 13)),
                  trailing: m == model
                      ? const LineIcon('check', size: 17, color: ink)
                      : null,
                  onTap: () => Navigator.pop(context, m),
                ),
              ),
            ],
          ),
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
          followLatest = true;
        }
      });
      save();
    }
  }

  @override
  void dispose() {
    generation++;
    activeApi?.close();
    WidgetsBinding.instance.removeObserver(this);
    NativeServices.backgroundEvents.setMethodCallHandler(null);
    unawaited(endBackground('stopped'));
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
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !busy) return;
        if (scaffoldKey.currentState?.isDrawerOpen ?? false) {
          scaffoldKey.currentState?.closeDrawer();
        } else {
          unawaited(NativeServices.moveToBackground());
        }
      },
      child: Scaffold(
        key: scaffoldKey,
        extendBodyBehindAppBar: true,
        drawerScrimColor: const Color(0x8C000000),
        onDrawerChanged: (open) {
          if (drawerOpen != open) setState(() => drawerOpen = open);
        },
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          flexibleSpace: ClipRect(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, .60, 1],
                    colors: [obsidian, obsidian, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          toolbarHeight: 52,
          leadingWidth: 54,
          leading: ChromeButton(
            tooltip: '打开会话',
            icon: 'menu',
            onPressed: () => scaffoldKey.currentState?.openDrawer(),
          ),
          title: PressScale(
            enabled: !busy,
            child: Tooltip(
              message: '选择模型',
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: busy ? null : chooseModel,
                child: SizedBox(
                  height: 44,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'EZ Aliya',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -.3,
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 7),
                        child: Text(
                          '/',
                          style: TextStyle(color: mutedInk, fontSize: 12),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          model,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mono.copyWith(
                            color: secondaryInk,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      const LineIcon('chevron-down', size: 13),
                    ],
                  ),
                ),
              ),
            ),
          ),
          actions: [
            ChromeButton(
              tooltip: '新建对话',
              icon: 'square-pen',
              onPressed: busy || picking ? null : newChat,
            ),
            ChromeButton(
              tooltip: '设置',
              icon: 'sliders-horizontal',
              onPressed: busy ? null : settings,
            ),
            const SizedBox(width: 4),
          ],
        ),
        drawer: conversationDrawer(),
        body: !ready
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                top: false,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 800),
                        child: LayoutBuilder(
                          builder: (context, viewport) => Column(
                            children: [
                              Expanded(
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: current.messages.isEmpty
                                          ? Padding(
                                              padding: EdgeInsets.only(
                                                top: MediaQuery.paddingOf(
                                                  context,
                                                ).top,
                                              ),
                                              child: emptyState(colors),
                                            )
                                          : ListView.builder(
                                              key: ValueKey(current.id),
                                              controller: scroll,
                                              reverse: true,
                                              keyboardDismissBehavior:
                                                  ScrollViewKeyboardDismissBehavior
                                                      .onDrag,
                                              padding: EdgeInsets.fromLTRB(
                                                18,
                                                MediaQuery.paddingOf(
                                                      context,
                                                    ).top +
                                                    14,
                                                18,
                                                10,
                                              ),
                                              itemCount:
                                                  current.messages.length,
                                              findChildIndexCallback: (key) {
                                                final messageIndex = current
                                                    .messages
                                                    .indexOf(
                                                      (key as ObjectKey).value
                                                          as ChatMessage,
                                                    );
                                                return messageIndex < 0
                                                    ? null
                                                    : current.messages.length -
                                                          1 -
                                                          messageIndex;
                                              },
                                              itemBuilder: (context, index) {
                                                final messageIndex =
                                                    current.messages.length -
                                                    1 -
                                                    index;
                                                final message = current
                                                    .messages[messageIndex];
                                                return KeyedSubtree(
                                                  key: ObjectKey(message),
                                                  child: messageCard(
                                                    message,
                                                    messageIndex,
                                                  ),
                                                );
                                              },
                                            ),
                                    ),
                                    if (current.messages.isNotEmpty)
                                      const Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        height: 18,
                                        child: IgnorePointer(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Color(0x0009090B),
                                                  obsidian,
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (!followLatest &&
                                        current.messages.isNotEmpty)
                                      Positioned(
                                        right: 16,
                                        bottom: 12,
                                        child: GlassSurface(
                                          radius: 999,
                                          shadow: true,
                                          child: ChromeButton(
                                            tooltip: '回到最新消息',
                                            icon: 'arrow-down',
                                            onPressed: () {
                                              setState(
                                                () => followLatest = true,
                                              );
                                              bottom(force: true);
                                            },
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: viewport.maxHeight * .75,
                                ),
                                child: SingleChildScrollView(
                                  reverse: true,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (error != null)
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxHeight:
                                                MediaQuery.sizeOf(
                                                  context,
                                                ).height *
                                                .22,
                                          ),
                                          child: SingleChildScrollView(
                                            child: Container(
                                              margin: const EdgeInsets.fromLTRB(
                                                12,
                                                0,
                                                12,
                                                8,
                                              ),
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    14,
                                                    4,
                                                    4,
                                                    4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: colors.errorContainer,
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                              ),
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      error!,
                                                      style: TextStyle(
                                                        color: colors
                                                            .onErrorContainer,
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
                                                                send(
                                                                  retry: true,
                                                                );
                                                              }
                                                            } else {
                                                              setState(
                                                                () => error =
                                                                    null,
                                                              );
                                                            }
                                                          },
                                                    child: Text(
                                                      !historyLoaded
                                                          ? '重试读取'
                                                          : current
                                                                .messages
                                                                .isEmpty
                                                          ? '关闭'
                                                          : '重试',
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (current.queuedMessages.isNotEmpty)
                                        queueCard(colors),
                                      composer(colors),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IgnorePointer(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: drawerOpen ? 6 : 0),
                        duration: uiMotion(context),
                        curve: flagshipCurve,
                        builder: (context, sigma, _) => sigma == 0
                            ? const SizedBox.shrink()
                            : ClipRect(
                                child: BackdropFilter(
                                  filter: ui.ImageFilter.blur(
                                    sigmaX: sigma,
                                    sigmaY: sigma,
                                  ),
                                  child: const SizedBox.expand(),
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  String conversationPeriod(Conversation conversation) {
    if (conversation.pinned) return '已置顶';
    final micros = int.tryParse(conversation.id);
    if (micros == null || micros < 0 || micros > 8640000000000000000) {
      return '更早';
    }
    final created = DateTime.fromMicrosecondsSinceEpoch(micros);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (!created.isBefore(today)) return '今天';
    return created.isBefore(DateTime(now.year, now.month, now.day - 6))
        ? '更早'
        : '近 7 天';
  }

  Widget conversationDrawer() {
    final search = conversationQuery.trim().toLowerCase();
    final groups = <String, List<Conversation>>{
      '已置顶': [],
      '今天': [],
      '近 7 天': [],
      '更早': [],
    };
    for (final conversation in conversations) {
      if (conversation.title.toLowerCase().contains(search)) {
        groups[conversationPeriod(conversation)]!.add(conversation);
      }
    }
    return Drawer(
      width: (MediaQuery.sizeOf(context).width * .86)
          .clamp(220, 360)
          .toDouble(),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: GlassSurface(
        radius: 0,
        outline: false,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: const BoxDecoration(
            border: Border(right: BorderSide(color: Color(0x14FFFFFF))),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, viewport) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 38,
                            child: TextField(
                              onChanged: (value) =>
                                  setState(() => conversationQuery = value),
                              style: const TextStyle(fontSize: 13, height: 1.2),
                              textAlignVertical: TextAlignVertical.center,
                              decoration: InputDecoration(
                                hintText: '搜索对话',
                                isDense: true,
                                contentPadding: const EdgeInsets.only(
                                  right: 12,
                                ),
                                prefixIcon: const Center(
                                  widthFactor: 1,
                                  child: LineIcon('search', size: 14),
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 32,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: const BorderSide(color: fineLine),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: const BorderSide(color: fineLine),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: const BorderSide(
                                    color: Color(0x36FFFFFF),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        ChromeButton(
                          tooltip: '新建对话',
                          icon: 'square-pen',
                          face: cleanWhite,
                          color: obsidian,
                          faceSize: 38,
                          faceRadius: 10,
                          onPressed: busy || picking
                              ? null
                              : () {
                                  Navigator.pop(context);
                                  newChat();
                                },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      children: [
                        for (final group in groups.entries)
                          if (group.value.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 13, 8, 6),
                              child: Text(
                                group.key,
                                style: const TextStyle(
                                  color: mutedInk,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: .55,
                                ),
                              ),
                            ),
                            for (final c in group.value) drawerConversation(c),
                          ],
                        if (groups.values.every((items) => items.isEmpty))
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              search.isEmpty ? '还没有对话' : '未找到对话',
                              style: const TextStyle(
                                color: secondaryInk,
                                fontSize: 13,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (viewport.maxHeight > 155) ...[
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      child: PressScale(
                        enabled: !busy,
                        child: Material(
                          color: surfaceOne,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: fineLine),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: busy
                                ? null
                                : () {
                                    Navigator.pop(context);
                                    settings();
                                  },
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  StatusDot(
                                    apiKey.isNotEmpty
                                        ? const Color(0xFF72AE92)
                                        : mutedInk,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          '连接设置',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          apiKey.isEmpty
                                              ? '等待配置'
                                              : Uri.tryParse(endpoint)?.host ??
                                                    '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: mono.copyWith(
                                            fontSize: 10,
                                            color: secondaryInk,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const LineIcon(
                                    'sliders-horizontal',
                                    size: 17,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: Text(
                        '本地加密存储 · 直连自定义 API',
                        style: TextStyle(fontSize: 11, color: mutedInk),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget drawerConversation(Conversation c) => Padding(
    key: ValueKey(c.id),
    padding: const EdgeInsets.only(bottom: 3),
    child: AnimatedContainer(
      duration: uiMotion(context),
      curve: flagshipCurve,
      decoration: BoxDecoration(
        color: current == c ? selectedSurface : Colors.transparent,
        gradient: current == c
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF2B2B33), selectedSurface],
              )
            : null,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: current == c ? fineLine : Colors.transparent),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          dense: true,
          minTileHeight: 46,
          contentPadding: const EdgeInsets.only(left: 10, right: 1),
          horizontalTitleGap: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          selected: current == c,
          selectedColor: ink,
          title: Text(
            c.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${c.messages.length}',
                style: mono.copyWith(fontSize: 10, color: mutedInk),
              ),
              conversationMenu(c),
            ],
          ),
          enabled: !busy && !picking,
          onTap: () {
            setState(() {
              current = c;
              queuePaused = true;
              pending = [];
              input.clear();
              error = null;
              followLatest = true;
            });
            Navigator.pop(context);
            bottom(force: true);
          },
        ),
      ),
    ),
  );

  Widget conversationMenu(Conversation conversation) => PopupMenuButton<String>(
    tooltip: '会话操作',
    icon: const LineIcon('ellipsis', size: 17, color: secondaryInk),
    enabled: !busy && !picking,
    onSelected: (action) async {
      if (action == 'delete') {
        await deleteChat(conversation);
      } else if (action == 'pin') {
        setState(() => conversation.pinned = !conversation.pinned);
        save();
      } else if (action == 'rename') {
        final controller = TextEditingController(text: conversation.title);
        final title = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('重命名对话'),
            content: TextField(
              controller: controller,
              autofocus: true,
              maxLength: 80,
              decoration: const InputDecoration(labelText: '对话名称'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, controller.text.trim()),
                child: const Text('保存'),
              ),
            ],
          ),
        );
        // Dispose after the closing route has finished using its text field.
        Future<void>.delayed(
          const Duration(milliseconds: 400),
          controller.dispose,
        );
        if (mounted && title != null && title.isNotEmpty) {
          setState(() => conversation.title = title);
          save();
        }
      } else {
        try {
          final result = await NativeServices.exportConversation(
            conversation,
            share: action == 'share',
          );
          if (result != null) {
            notice(action == 'share' ? '已打开分享面板' : 'Markdown 已保存');
          }
        } catch (_) {
          notice('导出失败，请重试。');
        }
      }
    },
    itemBuilder: (_) => [
      PopupMenuItem(
        value: 'pin',
        child: Text(conversation.pinned ? '取消置顶' : '置顶对话'),
      ),
      const PopupMenuItem(value: 'rename', child: Text('重命名')),
      const PopupMenuItem(value: 'export', child: Text('导出 Markdown')),
      const PopupMenuItem(value: 'share', child: Text('分享对话')),
      const PopupMenuDivider(),
      const PopupMenuItem(value: 'delete', child: Text('删除对话')),
    ],
  );

  Widget queueCard(ColorScheme colors) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    decoration: BoxDecoration(
      color: colors.surfaceContainerLow,
      border: Border.all(color: colors.outlineVariant),
      borderRadius: BorderRadius.circular(16),
    ),
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height < 450 ? 100 : 170,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 14, right: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '待发送 · ${current.queuedMessages.length}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (queuePaused && !busy)
                TextButton(
                  onPressed: () => dispatchQueued(current.queuedMessages.first),
                  child: const Text('继续队列'),
                ),
              if (!queuePaused || busy)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    queuePaused ? '已暂停' : '完成后依次发送',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: [
              for (final message in current.queuedMessages)
                Padding(
                  padding: const EdgeInsets.only(left: 14, right: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          message.attachments.isEmpty
                              ? message.text
                              : '${message.text} · ${message.attachments.length} 个附件',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            dispatchQueued(message, interrupt: true),
                        child: const Text('立即发送'),
                      ),
                      IconButton(
                        tooltip: '移除待发送消息',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          setState(
                            () => current.queuedMessages.remove(message),
                          );
                          save();
                        },
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget composer(ColorScheme colors) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
    child: GlassSurface(
      shadow: true,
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
            style: const TextStyle(fontSize: 15.5, height: 1.55),
            decoration: const InputDecoration(
              hintText: '输入消息…',
              filled: false,
              contentPadding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            textInputAction: TextInputAction.newline,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 5, 4),
            child: Row(
              children: [
                ChromeButton(
                  tooltip: '添加文件',
                  icon: 'plus',
                  onPressed: busy || picking ? null : showTools,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Tooltip(
                          message: '调整思考强度',
                          child: PressScale(
                            enabled: !busy,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: busy ? null : chooseReasoningEffort,
                              child: SizedBox(
                                height: 44,
                                child: Center(
                                  child: AnimatedContainer(
                                    height: 28,
                                    duration: uiMotion(context),
                                    curve: flagshipCurve,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: reasoningEffort.isEmpty
                                            ? Colors.transparent
                                            : fineLine,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        LineIcon(
                                          'brain',
                                          size: 15,
                                          color: reasoningEffort.isEmpty
                                              ? secondaryInk
                                              : ice,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '思考：${reasoningEfforts[reasoningEffort]}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: reasoningEffort.isEmpty
                                                ? secondaryInk
                                                : ink,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 3),
                        Tooltip(
                          message: '联网搜索',
                          child: PressScale(
                            enabled: !busy,
                            child: FilterChip(
                              key: const ValueKey('web-search-toggle'),
                              selected: webSearch,
                              showCheckmark: false,
                              label: Text(
                                '联网',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: webSearch ? ink : secondaryInk,
                                ),
                              ),
                              avatar: LineIcon(
                                'globe',
                                size: 15,
                                color: webSearch ? ice : secondaryInk,
                              ),
                              onSelected: busy ? null : toggleWeb,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              visualDensity: const VisualDensity(
                                vertical: -1,
                                horizontal: -2,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              labelPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              side: BorderSide(
                                color: webSearch
                                    ? fineLine
                                    : Colors.transparent,
                              ),
                              backgroundColor: Colors.transparent,
                              selectedColor: Colors.transparent,
                              disabledColor: Colors.transparent,
                              surfaceTintColor: Colors.transparent,
                            ),
                          ),
                        ),
                        ChromeButton(
                          tooltip: '创建文件',
                          icon: 'file-plus',
                          size: 17,
                          onPressed: busy || picking || savingDocument
                              ? null
                              : createDocument,
                        ),
                      ],
                    ),
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: input,
                  builder: (context, value, _) {
                    final hasDraft =
                        value.text.trim().isNotEmpty || pending.isNotEmpty;
                    void submit() {
                      followLatest = true;
                      send();
                    }

                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (busy)
                          ChromeButton(
                            tooltip: '加入队列',
                            icon: 'list-plus',
                            size: 17,
                            color: hasDraft ? ink : secondaryInk,
                            onPressed: picking ? null : submit,
                          ),
                        ChromeButton(
                          tooltip: busy ? '停止生成' : '发送消息',
                          icon: busy ? 'square' : 'arrow-up',
                          size: busy ? 14 : 19,
                          face: busy || hasDraft
                              ? cleanWhite
                              : const Color(0xFF27272F),
                          color: busy || hasDraft ? obsidian : secondaryInk,
                          onPressed: busy
                              ? stop
                              : picking
                              ? null
                              : submit,
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          if (busy || picking)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 9),
              child: Row(
                children: [
                  const StatusDot(ice),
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
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: secondaryInk),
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
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Center(
                  child: LineIcon('command', size: 26, color: ink),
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
                '提问，或添加文件开始对话。',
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
          if (!user && message.run != null)
            ExecutionTrace(
              key: ValueKey(message.run!.status),
              run: message.run!,
            ),
          Container(
            padding: user
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
                : EdgeInsets.zero,
            decoration: BoxDecoration(
              color: user ? colors.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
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
                                borderRadius: BorderRadius.circular(10),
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
                              borderRadius: BorderRadius.circular(16),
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
                if (message.text.isEmpty && message.run?.status == 'stopped')
                  const Text('已停止生成。')
                else if (message.text.isEmpty &&
                    message.run?.status == 'failed')
                  const Text('回复未完成。')
                else if (message.text.isEmpty)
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
                  borderRadius: BorderRadius.circular(16),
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
          if (!user && message.text.isNotEmpty && !busy) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ChromeButton(
                  tooltip: '复制回复',
                  icon: 'copy',
                  color: const Color(0x73FFFFFF),
                  size: 15,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: message.text));
                    notice('回复已复制');
                  },
                ),
                if (index == current.messages.length - 1)
                  ChromeButton(
                    tooltip: '重新生成',
                    icon: 'rotate-ccw',
                    color: const Color(0x73FFFFFF),
                    size: 15,
                    onPressed: () => send(retry: true),
                  ),
              ],
            ),
          ],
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
              const Text('后台思考', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text(
                '发送后可切换应用或锁屏，通知栏可停止，完成后通知提醒。请允许通知；如系统限制后台运行，可在手机电池设置中允许本应用后台活动。清理任务、强行停止或断网仍可能中断；单次后台保护最长30分钟。文件内容准备好后，回到应用选择保存位置。',
              ),
              const SizedBox(height: 24),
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
                  applicationVersion: '1.0.12',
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
