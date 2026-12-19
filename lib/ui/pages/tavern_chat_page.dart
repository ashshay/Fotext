import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/llm/llm_client.dart';
import '../../core/llm/provider_models.dart';
import '../../core/st/regex_pipeline.dart';
import '../../core/st/slash_commands.dart';
import '../../core/st/st_codecs.dart';
import '../../data/book_repo.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/st_models.dart';
import '../../data/tavern_repo.dart';
import '../chrome.dart';
import '../nav.dart';
import '../tavern_controller.dart';
import '../theme.dart';
import '../widgets/back_to_top_overlay.dart';
import '../widgets/common.dart';
import '../widgets/context_pill.dart';
import '../widgets/draft_binding.dart';
import '../widgets/glyphs.dart';
import '../widgets/model_switch_pill.dart';
import '../widgets/tavern_avatar.dart';
import '../widgets/tavern_message_body.dart';
import '../widgets/thinking_level_selector.dart';
import 'system_prompt_page.dart';
import 'tavern_assets_pages.dart';

enum _CopilotTab {
  inspect('检视'),
  memory('注释与记忆'),
  config('预设与设定');

  const _CopilotTab(this.label);
  final String label;
}

/// 酒馆聊天室：100% 纯 Flutter 渲染、流式气泡、Swipes、分支、群聊点名、
/// 快捷回复、斜杠指令、作者注释、滚动摘要、Prompt 检视与「转小说章节」。
class TavernChatPage extends StatefulWidget {
  const TavernChatPage({super.key, required this.chatId});

  final String chatId;

  @override
  State<TavernChatPage> createState() => _TavernChatPageState();
}

class _TavernChatPageState extends State<TavernChatPage> {
  late final TavernChatController _ctrl;
  final TextEditingController _input = TextEditingController();
  late final TextDraftBinding _inputDraft;
  late String _activeDraftChatId = widget.chatId;
  final ScrollController _scroll = ScrollController();
  bool _showSidePanel = false;
  _CopilotTab _copilotTab = _CopilotTab.inspect;
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    _inputDraft = TextDraftBinding(
      store: draftStoreOf(context),
      key: 'tavern_chat:${widget.chatId}',
      controller: _input,
      baseline: '',
    );
    _ctrl = TavernChatController(
      repo: context.read<TavernRepo>(),
      llm: context.read<LlmClient>(),
      settings: context.read<FotextSettings>(),
    )..addListener(_onTick);
    unawaited(_ctrl.loadChat(widget.chatId));
  }

  @override
  void dispose() {
    _inputDraft.dispose();
    _ctrl
      ..removeListener(_onTick)
      ..dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final loadedChatId = _ctrl.chat?.id;
    if (loadedChatId != null &&
        loadedChatId.isNotEmpty &&
        loadedChatId != _activeDraftChatId) {
      _activeDraftChatId = loadedChatId;
      _inputDraft.rebind('tavern_chat:$loadedChatId', baseline: '');
    }
    final toast = _ctrl.consumeToast();
    if (toast.isNotEmpty) {
      showFrostedToast(context, toast);
    }
    final count = _ctrl.messages.length;
    setState(() {});
    if (count > _lastMsgCount) {
      _lastMsgCount = count;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } else {
      _lastMsgCount = count;
    }
  }

  void _scrollToBottom() {
    if (!mounted || !_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _send([String? overrideText]) async {
    final text = (overrideText ?? _input.text).trim();
    if (text.isEmpty || _ctrl.busy) return;
    if (overrideText == null) {
      _input.clear();
      _inputDraft.resetBaseline('');
      setState(() {});
    }
    final filled = await _ctrl.sendUserMessage(text);
    if (filled != null && filled.isNotEmpty && mounted) {
      _input.text = filled;
      _input.selection = TextSelection.collapsed(offset: filled.length);
      setState(() {});
      await _openComposer();
    }
  }

  Future<void> _impersonate() async {
    if (_ctrl.busy) return;
    final filled = await _ctrl.impersonate(hint: _input.text.trim());
    if (filled != null && filled.isNotEmpty && mounted) {
      _input.text = filled;
      _input.selection = TextSelection.collapsed(offset: filled.length);
      setState(() {});
      await _openComposer();
    }
  }

  /// 弹出式输入窗：大面积多行输入 + 演绎快捷符号 + 内置代写，关闭自动保留草稿。
  Future<void> _openComposer() async {
    if (_ctrl.busy) return;
    final shouldSend = await showFormSheet<bool>(
      context: context,
      builder: (_) => _TavernComposerSheet(
        controller: _input,
        persona: _ctrl.persona,
        onImpersonate: () => _ctrl.impersonate(hint: _input.text.trim()),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (shouldSend == true && _input.text.trim().isNotEmpty) {
      await _send();
    }
  }

  Future<void> _quickActions() async {
    final picked = await showFrostedChoices<String>(
      context,
      title: '快捷动作',
      choices: const [
        FrostedChoice(
          value: 'continue',
          label: '续写上一条消息 (/continue)',
          leading: GlyphIcon(FotextGlyphs.write, size: 18),
        ),
        FrostedChoice(
          value: 'regen',
          label: '重新生成一条新候选 (Swipe)',
          leading: GlyphIcon(FrostedGlyphs.refresh, size: 18),
        ),
        FrostedChoice(
          value: 'sys',
          label: '插入旁白 / 系统事件 (/sys)',
          leading: GlyphIcon(FrostedGlyphs.info, size: 18),
        ),
        FrostedChoice(
          value: 'roll',
          label: '掷骰 1d20 (/roll 1d20)',
          leading: GlyphIcon(FotextGlyphs.spark, size: 18),
        ),
        FrostedChoice(
          value: 'export_jsonl',
          label: '导出 .jsonl 聊天记录',
          leading: GlyphIcon(FrostedGlyphs.share, size: 18),
        ),
        FrostedChoice(
          value: 'export_novel',
          label: '整段对话转为小说章节',
          leading: GlyphIcon(FotextGlyphs.quill, size: 18),
        ),
        FrostedChoice(
          value: 'help',
          label: '查看斜杠指令说明 (/help)',
          leading: GlyphIcon(FrostedGlyphs.rule, size: 18),
        ),
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'continue':
        await _ctrl.continueLast();
      case 'regen':
        await _ctrl.regenerateLast();
      case 'sys':
        final text = await showFrostedInputDialog(
          context,
          title: '插入旁白 / 场景事件',
          hint: '例如：窗外突然响起雷声，灯光闪了一下。',
          multiline: true,
          draftKey: 'tavern_sys:${_ctrl.chat?.id ?? widget.chatId}',
        );
        if (text != null && text.isNotEmpty) {
          await _ctrl.sendUserMessage('/sys $text');
        }
      case 'roll':
        await _ctrl.sendUserMessage('/roll 1d20');
      case 'export_jsonl':
        await _exportJsonl();
      case 'export_novel':
        await _exportToNovel(_ctrl.messages);
      case 'help':
        await _showHelpDialog();
    }
  }

  Future<void> _showHelpDialog() => showFloatingDialog<void>(
    context: context,
    child: AlertDialog(
      title: '斜杠指令帮助',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
      child: Text(
        SlashCommandParser.helpText,
        style: AppTextStyle.caption1.of(context).copyWith(height: 1.6),
      ),
    ),
  );

  Future<void> _exportJsonl() async {
    final chat = _ctrl.chat;
    if (chat == null) return;
    final raw = StCodecs.encodeChatJsonl(
      chat: chat,
      messages: _ctrl.messages,
      userName: _ctrl.persona.name,
      characterName: _ctrl.character?.name ?? _ctrl.group?.name ?? '角色',
    );
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出 SillyTavern .jsonl 对话记录',
      fileName: '${chat.title}.jsonl',
      bytes: Uint8List.fromList(utf8.encode(raw)),
    );
    if (!mounted) return;
    showFrostedToast(context, path == null ? '已取消' : '已导出：$path');
  }

  /// 酒馆对话 → Fotext 小说章节（支持直接整理或 AI 按作品文风改写）。
  Future<void> _exportToNovel(List<StMessage> slice) async {
    final visible = slice.where((m) => !m.isHidden).toList(growable: false);
    if (visible.isEmpty) {
      showFrostedToast(context, '没有可导出的可见对话楼层');
      return;
    }
    final bookRepo = context.read<BookRepo>();
    final books = await bookRepo.books();
    if (!mounted) return;
    if (books.isEmpty) {
      showFrostedToast(context, '书架里还没有作品，请先到「书架」新建一本书');
      return;
    }
    final bookId = await showFrostedChoices<String>(
      context,
      title: '导入到哪一部小说？',
      choices: [
        for (final b in books) FrostedChoice(value: b.id, label: b.title),
      ],
    );
    if (bookId == null || !mounted) return;
    var workspace = await bookRepo.workspace(bookId);
    if (workspace == null || !mounted) return;
    if (workspace.volumes.isEmpty) {
      await bookRepo.createVolume(bookId, title: '第一卷');
      workspace = await bookRepo.workspace(bookId);
      if (workspace == null || workspace.volumes.isEmpty || !mounted) return;
    }
    final targetBook = workspace.book;
    final mode = await showFormSheet<String>(
      context: context,
      builder: (_) => _TavernExportNovelSheet(
        bookTitle: targetBook.title,
        messageCount: visible.length,
      ),
    );
    if (mode == null || !mounted) return;

    var content = TavernRepo.formatMessagesAsNovelDraft(visible);
    if (mode == 'rewrite') {
      final settings = context.read<FotextSettings>();
      final route = settings.modelRoute.effectiveFor(ModelRouteSlot.polish);
      if (route.isEmpty) {
        showFrostedToast(context, '请先配置润色改写或正文模型后再使用 AI 改写');
        return;
      }
      showFrostedToast(context, '正在按《${targetBook.title}》文风改写章节…');
      final llm = context.read<LlmClient>();
      final buf = StringBuffer();
      try {
        final cancel = LlmCancelToken();
        var timedOut = false;
        final stream = watchStreamIdleTimeout(
          llm.streamRoute(
            route,
            (provider, model) => LlmRequest(
              provider: provider,
              model: model,
              system:
                  '请将下面的角色扮演对话记录改写为一部长篇中文小说《${targetBook.title}》的正式章节正文。\n'
                  '${targetBook.styleNote.isNotEmpty ? '文风基调：${targetBook.styleNote}\n' : ''}'
                  '${targetBook.povNote.isNotEmpty ? '叙事视角：${targetBook.povNote}\n' : ''}'
                  '要求：忠实保留剧情与人物互动，去掉系统状态栏/OOC 痕迹，不要写章节标题，段落间空一行。',
              messages: [LlmMessage(LlmRole.user, content)],
              maxTokens: 6000,
              temperature: 0.75,
              thinkingLevel: settings.thinkingLevel,
              stream: !settings.aiNonStreaming,
            ),
            cancelToken: cancel,
          ),
          timeout: defaultLlmIdleTimeout,
          cancelToken: cancel,
          onTimeout: () => timedOut = true,
        );
        await for (final chunk in stream) {
          if (cancel.isCancelled && !timedOut) break;
          if (chunk.error != null) {
            if (mounted) {
              showFrostedToast(
                context,
                '改写失败：${chunk.error}',
                level: BannerLevel.error,
              );
            }
            return;
          }
          if (chunk.delta.isNotEmpty) buf.write(chunk.delta);
        }
      } on Object catch (err) {
        if (mounted) {
          showFrostedToast(context, cleanError(err), level: BannerLevel.error);
        }
        return;
      }
      final rewritten = RegexPipeline.extractThinkingTags(
        buf.toString(),
        streaming: false,
      ).body.trim();
      if (rewritten.isNotEmpty) content = rewritten;
    }

    if (!mounted) return;
    final chapter = await bookRepo.createChapter(
      bookId: workspace.book.id,
      volumeId: workspace.volumes.last.id,
      title: '${_ctrl.chat?.title ?? '酒馆剧场'} · 整理稿',
      content: content,
    );
    await bookRepo.recomputeBookWords(workspace.book.id);
    if (!mounted) return;
    context.read<ChromeController>().requestShelfRefresh();
    showFrostedToast(
      context,
      '已导入《${workspace.book.title}》「${chapter.title}」（${chapter.wordCount} 字）',
    );
  }

  Future<void> _messageMenu(StMessage msg, int index) async {
    final action = await showFrostedChoices<String>(
      context,
      title:
          '第 ${index + 1} 楼 · ${msg.speakerName.isEmpty ? msg.role.name : msg.speakerName}',
      choices: [
        const FrostedChoice(
          value: 'edit',
          label: '编辑正文',
          leading: GlyphIcon(FrostedGlyphs.edit, size: 18),
        ),
        if (msg.role == LlmRole.assistant && index == _ctrl.messages.length - 1)
          const FrostedChoice(
            value: 'regen',
            label: '重新生成新候选 (Swipe)',
            leading: GlyphIcon(FrostedGlyphs.refresh, size: 18),
          ),
        if (index == _ctrl.messages.length - 1)
          const FrostedChoice(
            value: 'continue',
            label: '续写本条消息',
            leading: GlyphIcon(FotextGlyphs.write, size: 18),
          ),
        const FrostedChoice(
          value: 'fork',
          label: '从此楼创建新分支',
          leading: GlyphIcon(FotextGlyphs.branch, size: 18),
        ),
        FrostedChoice(
          value: 'hide',
          label: msg.isHidden ? '取消隐藏（恢复对 AI 可见）' : '隐藏此楼（不发给 AI）',
          leading: const GlyphIcon(FrostedGlyphs.shield, size: 18),
        ),
        const FrostedChoice(
          value: 'copy',
          label: '复制原文',
          leading: GlyphIcon(FrostedGlyphs.copy, size: 18),
        ),
        const FrostedChoice(
          value: 'novel',
          label: '从此楼到末尾 → 转为小说章节',
          leading: GlyphIcon(FotextGlyphs.quill, size: 18),
        ),
        const FrostedChoice(
          value: 'delete',
          label: '仅删除此楼',
          destructive: true,
          leading: GlyphIcon(FrostedGlyphs.delete, size: 18),
        ),
        const FrostedChoice(
          value: 'truncate',
          label: '删除此楼及之后全部楼层',
          destructive: true,
          leading: GlyphIcon(FrostedGlyphs.delete, size: 18),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'edit':
        final edited = await showFrostedInputDialog(
          context,
          title: '编辑第 ${index + 1} 楼',
          initial: msg.activeText,
          multiline: true,
          confirmText: '保存',
          draftKey: 'tavern_msg_edit:${msg.id}',
        );
        if (edited != null) await _ctrl.editMessage(msg, edited);
      case 'regen':
        await _ctrl.regenerateLast();
      case 'continue':
        await _ctrl.continueLast();
      case 'fork':
        final title = await showFrostedInputDialog(
          context,
          title: '新建分支名称',
          initial: '${_ctrl.chat?.title ?? ''} · 分支#${index + 1}',
          confirmText: '分叉',
          draftKey: 'tavern_fork:${msg.id}',
        );
        if (title != null) await _ctrl.forkFrom(msg, title: title);
      case 'hide':
        await _ctrl.toggleHideMessage(msg);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: msg.activeText));
        if (mounted) showFrostedToast(context, '已复制原文');
      case 'novel':
        await _exportToNovel(_ctrl.messages.sublist(index));
      case 'delete':
        await _ctrl.deleteMessage(msg);
      case 'truncate':
        final ok = await showFrostedConfirm(
          context,
          title: '删除第 ${index + 1} 楼及之后共 ${_ctrl.messages.length - index} 条消息？',
          destructive: true,
          confirmText: '删除',
        );
        if (ok == true) await _ctrl.truncateFrom(msg);
    }
  }

  Future<void> _openQuickSystemPrompt() async {
    final chat = _ctrl.chat;
    if (chat == null) return;
    final next = await showQuickSystemPromptSheet(
      context,
      title: '本对话系统提示词',
      subtitle: '当前生效：${_ctrl.activeSystemPromptSource}',
      initialText: chat.systemPromptOverride,
      hint: '留空沿用预设/角色卡；可直接贴入 Chatbox 系统提示词，或用 {{original}} 追加在原提示词之后。',
      mode: SystemPromptMode.tavern,
      draftKey: 'quick_sys:chat:${chat.id}',
      quickMacros: const [
        '{{original}}',
        '{{char}}',
        '{{user}}',
        '{{persona}}',
        '{{scenario}}',
      ],
    );
    if (next == null || !mounted) return;
    await _ctrl.updateChatSystemPrompt(next);
    if (mounted) {
      showFrostedToast(
        context,
        next.isEmpty ? '已恢复沿用预设/角色卡系统提示词' : '已保存本对话专属系统提示词',
      );
    }
  }

  Future<void> _openCopilotSheet() async {
    if (context.canShowTwoPane) {
      setState(() => _showSidePanel = !_showSidePanel);
      return;
    }
    await showFloatingDialog<void>(
      context: context,
      child: _CopilotDialog(
        ctrl: _ctrl,
        initialTab: _copilotTab,
        onTabChanged: (t) => _copilotTab = t,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    final chat = _ctrl.chat;
    final title = _ctrl.isGroup
        ? (_ctrl.group?.name ?? chat?.title ?? '群聊')
        : (_ctrl.character?.name ?? chat?.title ?? '酒馆');
    final avatarPath = _ctrl.isGroup
        ? (_ctrl.group?.avatarPath ?? '')
        : (_ctrl.character?.avatarPath ?? '');
    final bgPath = (chat?.backgroundPath.isNotEmpty ?? false)
        ? chat!.backgroundPath
        : settings.tavernDefaultBgPath;
    final hasBg = bgPath.isNotEmpty && File(bgPath).existsSync();
    final canSplit = context.canShowTwoPane;

    final chatBody = Column(
      children: [
        if (_ctrl.isGroup && _ctrl.groupMembers.isNotEmpty)
          _GroupSpeakerBar(
            group: _ctrl.group!,
            members: _ctrl.groupMembers,
            busy: _ctrl.busy,
            onTrigger: (char) => _ctrl.triggerReply(forcedCharId: char.id),
            onToggleMute: (char) async {
              final g = _ctrl.group!;
              final muted = List<String>.of(g.disabledMemberIds);
              if (muted.contains(char.id)) {
                muted.remove(char.id);
              } else {
                muted.add(char.id);
              }
              await context.read<TavernRepo>().saveGroup(
                g.copyWith(disabledMemberIds: muted),
              );
              await _ctrl.refreshMeta();
            },
          ),
        if (_ctrl.activeExpressionPath.isNotEmpty &&
            File(_ctrl.activeExpressionPath).existsSync())
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.file(
                  File(_ctrl.activeExpressionPath),
                  height: 120,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        if (_ctrl.error.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.pageHorizontalPadding,
              6,
              context.pageHorizontalPadding,
              2,
            ),
            child: FrostedCard(
              fill: context.scheme.error.withValues(alpha: 0.14),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                _ctrl.error,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: context.scheme.error),
              ),
            ),
          ),
        Expanded(
          child: _ctrl.loading
              ? const FrostedLoading()
              : _ctrl.messages.isEmpty
              ? FrostedEmpty(
                  title: '对话尚未开始',
                  message: '发一句开场，或点击下方「续写 / 帮我写」让角色先开口。',
                  icon: FotextGlyphs.tavern,
                  action: FilledButton(
                    onPressed: _ctrl.busy ? null : () => _ctrl.triggerReply(),
                    child: const Text('让角色先说'),
                  ),
                )
              : ScrollBackToTopOverlay(
                  controller: _scroll,
                  child: ListView.builder(
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(
                      context.pageHorizontalPadding,
                      pageTopInset(context),
                      context.pageHorizontalPadding,
                      16,
                    ),
                    itemCount: _ctrl.messages.length,
                    itemBuilder: (context, index) {
                      final msg = _ctrl.messages[index];
                      final isStreaming =
                          _ctrl.busy && _ctrl.streamingMessageId == msg.id;
                      final rendered = isStreaming
                          ? msg.activeText
                          : _ctrl.renderForDisplay(msg, index);
                      final speakerAvatar = _avatarForMessage(msg);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _MessageBubble(
                          message: msg,
                          index: index,
                          isLast: index == _ctrl.messages.length - 1,
                          renderedText: rendered,
                          avatarPath: speakerAvatar,
                          streaming: isStreaming,
                          busy: _ctrl.busy,
                          onSwipe: (target) => _ctrl.swipeMessage(msg, target),
                          onMenu: () => _messageMenu(msg, index),
                        ),
                      );
                    },
                  ),
                ),
        ),
        if (_ctrl.pendingCheckpoint case final ckpt?)
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.pageHorizontalPadding,
              2,
              context.pageHorizontalPadding,
              4,
            ),
            child: FrostedCard(
              fill: context.accent.withValues(alpha: 0.1),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '发现上次未完成的回复草稿（${countWords(ckpt.text)} 字）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: context.accent),
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_ctrl.restoreCheckpoint()),
                    child: const Text('恢复'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_ctrl.discardCheckpoint()),
                    child: const Text('丢弃'),
                  ),
                ],
              ),
            ),
          ),
        _QuickRepliesBar(
          items: settings.tavernShowQuickReplies
              ? _ctrl.quickReplies
              : const [],
          busy: _ctrl.busy,
          onTap: (qr) {
            if (qr.autoSend) {
              _send(qr.message);
            } else {
              _input.text = _input.text.isEmpty
                  ? qr.message
                  : '${_input.text}\n${qr.message}';
              _input.selection = TextSelection.collapsed(
                offset: _input.text.length,
              );
              setState(() {});
              unawaited(_openComposer());
            }
          },
          onAdd: () async {
            final repo = context.read<TavernRepo>();
            final label = await showFrostedInputDialog(
              context,
              title: '新建快捷回复按钮',
              hint: '按钮名，例如：查看状态栏',
              draftKey: 'tavern_qr:new_label',
            );
            if (label == null || label.isEmpty || !context.mounted) return;
            final msg = await showFrostedInputDialog(
              context,
              title: '快捷回复内容（支持斜杠指令）',
              hint: '点击按钮发送的文字',
              multiline: true,
              draftKey: 'tavern_qr:new_msg',
            );
            if (msg == null || msg.isEmpty || !context.mounted) return;
            await repo.saveQuickReply(
              StQuickReply(
                id: newId('qr'),
                label: label,
                message: msg,
                autoSend: true,
                sortIndex: _ctrl.quickReplies.length,
              ),
            );
            await _ctrl.refreshMeta();
          },
        ),
        _InputTriggerBar(
          draft: _input.text.trim(),
          busy: _ctrl.busy,
          onOpenComposer: _openComposer,
          onSendDraft: () => _send(),
          onStop: _ctrl.stop,
          onImpersonate: _impersonate,
          onQuickActions: _quickActions,
        ),
      ],
    );

    final mainWithBg = Stack(
      fit: StackFit.expand,
      children: [
        if (hasBg) ...[
          Image.file(File(bgPath), fit: BoxFit.cover),
          if (settings.tavernBgBlur > 0.5)
            BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: settings.tavernBgBlur,
                sigmaY: settings.tavernBgBlur,
              ),
              child: const SizedBox.expand(),
            ),
          ColoredBox(
            color: context.pageFill.withValues(alpha: settings.tavernBgDim),
          ),
        ],
        chatBody,
      ],
    );

    return FrostedPage(
      title: title,
      titleWidget: Row(
        children: [
          TavernAvatar(
            name: title,
            imagePath: avatarPath,
            size: 30,
            radius: AppCorner.sm,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                Text(
                  '${_ctrl.persona.name} · ${_ctrl.preset.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkTertiary),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          icon: GlyphIcon(
            FotextGlyphs.ai,
            size: 19,
            color: (chat?.systemPromptOverride.trim().isNotEmpty ?? false)
                ? context.accent
                : context.inkSecondary,
          ),
          onPressed: _openQuickSystemPrompt,
          tooltip: '系统提示词',
        ),
        IconButton(
          icon: const GlyphIcon(FrostedGlyphs.rule, size: 20),
          onPressed: _openCopilotSheet,
          tooltip: 'Prompt 检视 / 作者注释 / 预设',
        ),
      ],
      body: canSplit && _showSidePanel
          ? Row(
              children: [
                Expanded(child: mainWithBg),
                Container(
                  width: 0.5,
                  color: context.scheme.outlineVariant.withValues(alpha: 0.5),
                ),
                SizedBox(
                  width: 340,
                  child: _TavernCopilotPane(
                    ctrl: _ctrl,
                    tab: _copilotTab,
                    onTabChanged: (t) => setState(() => _copilotTab = t),
                  ),
                ),
              ],
            )
          : mainWithBg,
    );
  }

  String _avatarForMessage(StMessage msg) {
    if (msg.role == LlmRole.user) return _ctrl.persona.avatarPath;
    if (msg.speakerCharId.isNotEmpty) {
      for (final m in _ctrl.groupMembers) {
        if (m.id == msg.speakerCharId) return m.avatarPath;
      }
      if (_ctrl.character?.id == msg.speakerCharId) {
        return _ctrl.character!.avatarPath;
      }
    }
    return _ctrl.character?.avatarPath ?? '';
  }
}

// ------------------------------------------------------------------- 聊天楼层气泡

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.index,
    required this.isLast,
    required this.renderedText,
    required this.avatarPath,
    required this.streaming,
    required this.busy,
    required this.onSwipe,
    required this.onMenu,
  });

  final StMessage message;
  final int index;
  final bool isLast;
  final String renderedText;
  final String avatarPath;
  final bool streaming;
  final bool busy;
  final ValueChanged<int> onSwipe;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == LlmRole.user;
    final isSys = message.role == LlmRole.system;
    final fill = isSys
        ? context.scheme.surfaceContainerHighest.withValues(alpha: 0.45)
        : isUser
        ? context.accent.withValues(alpha: 0.13)
        : context.cardFill.withValues(alpha: 0.92);

    final showSwipeBar =
        !isUser && !isSys && !streaming && (message.swipeCount > 1 || isLast);

    return Opacity(
      opacity: message.isHidden ? 0.52 : 1.0,
      child: FrostedCard(
        fill: fill,
        onLongPress: onMenu,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (!isSys) ...[
                  TavernAvatar(
                    name: message.speakerName.isEmpty
                        ? (isUser ? '你' : '角色')
                        : message.speakerName,
                    imagePath: avatarPath,
                    size: 28,
                    radius: AppCorner.sm,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          message.speakerName.isEmpty
                              ? (isUser
                                    ? '你'
                                    : isSys
                                    ? '旁白'
                                    : '角色')
                              : message.speakerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                fontWeight: FontWeight.w600,
                                color: isUser ? context.accent : context.ink,
                              ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '#${index + 1}',
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                      if (message.tokenCount > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '${message.tokenCount}t',
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        ),
                      ],
                      if (message.isHidden) ...[
                        const SizedBox(width: 6),
                        FrostedTag(label: '已隐藏', color: context.inkTertiary),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  icon: GlyphIcon(
                    FrostedGlyphs.more,
                    size: 16,
                    color: context.inkTertiary,
                  ),
                  onPressed: onMenu,
                  tooltip: '楼层操作',
                ),
              ],
            ),
            const SizedBox(height: 6),
            TavernMessageBody(
              text: renderedText,
              reasoning: message.activeReasoning,
              streaming: streaming,
            ),
            if (showSwipeBar) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FrostedTapSurface(
                    pill: true,
                    fill: context.scheme.surfaceContainerHighest.withValues(
                      alpha: 0.55,
                    ),
                    onPressed: busy || message.safeSwipeIndex <= 0
                        ? null
                        : () => onSwipe(message.safeSwipeIndex - 1),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: GlyphIcon(Glyphs.chevronBack, size: 13),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '${message.safeSwipeIndex + 1} / ${message.swipeCount}',
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: context.inkSecondary),
                    ),
                  ),
                  FrostedTapSurface(
                    pill: true,
                    fill: context.scheme.surfaceContainerHighest.withValues(
                      alpha: 0.55,
                    ),
                    onPressed:
                        busy ||
                            (!isLast &&
                                message.safeSwipeIndex >=
                                    message.swipeCount - 1)
                        ? null
                        : () => onSwipe(message.safeSwipeIndex + 1),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isLast &&
                              message.safeSwipeIndex >= message.swipeCount - 1)
                            Text(
                              '新候选 ',
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(color: context.accent),
                            ),
                          const GlyphIcon(Glyphs.chevronForward, size: 13),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- 群聊点名栏

class _GroupSpeakerBar extends StatelessWidget {
  const _GroupSpeakerBar({
    required this.group,
    required this.members,
    required this.busy,
    required this.onTrigger,
    required this.onToggleMute,
  });

  final StGroup group;
  final List<StCharacter> members;
  final bool busy;
  final ValueChanged<StCharacter> onTrigger;
  final ValueChanged<StCharacter> onToggleMute;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: pageTopInset(context)),
      child: SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(
            horizontal: context.pageHorizontalPadding,
          ),
          itemCount: members.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final m = members[index];
            final muted = group.disabledMemberIds.contains(m.id);
            return Opacity(
              opacity: muted ? 0.45 : 1.0,
              child: FrostedTapSurface(
                pill: true,
                fill: context.cardFill,
                onPressed: busy || muted ? null : () => onTrigger(m),
                onLongPress: () => onToggleMute(m),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TavernAvatar(
                        name: m.name,
                        imagePath: m.avatarPath,
                        size: 26,
                        radius: AppCorner.full,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        muted ? '${m.name} (静音)' : m.name,
                        style: AppTextStyle.caption1.of(context),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- 快捷回复条

class _QuickRepliesBar extends StatelessWidget {
  const _QuickRepliesBar({
    required this.items,
    required this.busy,
    required this.onTap,
    required this.onAdd,
  });

  final List<StQuickReply> items;
  final bool busy;
  final ValueChanged<StQuickReply> onTap;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: context.pageHorizontalPadding,
        ),
        children: [
          const Padding(
            padding: EdgeInsets.only(right: 6, top: 4, bottom: 4),
            child: Center(child: ModelSwitchPill(slot: ModelRouteSlot.tavern)),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 6, top: 4, bottom: 4),
            child: Center(child: ThinkingLevelPill()),
          ),
          for (final qr in items)
            Padding(
              padding: const EdgeInsets.only(right: 6, top: 4, bottom: 4),
              child: FrostedTapSurface(
                pill: true,
                fill: context.scheme.surfaceContainerHighest.withValues(
                  alpha: 0.65,
                ),
                onPressed: busy ? null : () => onTap(qr),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Text(
                    qr.label,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: FrostedTapSurface(
              pill: true,
              fill: context.accent.withValues(alpha: 0.14),
              onPressed: onAdd,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: Text(
                  '+ 快捷',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.accent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------- 底部触发条与弹出式输入窗

/// 收起态底部玻璃触发条：极致省空间，点中间胶囊弹出多行输入窗；已有草稿时显示预览与一键发送。
class _InputTriggerBar extends StatelessWidget {
  const _InputTriggerBar({
    required this.draft,
    required this.busy,
    required this.onOpenComposer,
    required this.onSendDraft,
    required this.onStop,
    required this.onImpersonate,
    required this.onQuickActions,
  });

  final String draft;
  final bool busy;
  final VoidCallback onOpenComposer;
  final VoidCallback onSendDraft;
  final VoidCallback onStop;
  final VoidCallback onImpersonate;
  final VoidCallback onQuickActions;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final hasDraft = draft.isNotEmpty;
    return FrostedBlurBar(
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 6, 8, 6 + bottom),
        child: Row(
          children: [
            IconButton(
              icon: const GlyphIcon(FrostedGlyphs.add, size: 20),
              onPressed: onQuickActions,
              tooltip: '快捷指令与导出',
            ),
            Expanded(
              child: FrostedTapSurface(
                pill: true,
                fill: context.cardFill.withValues(alpha: 0.9),
                onPressed: busy ? null : onOpenComposer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      GlyphIcon(
                        FrostedGlyphs.edit,
                        size: 15,
                        color: hasDraft ? context.accent : context.inkTertiary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          busy
                              ? '角色正在回复中…'
                              : hasDraft
                              ? '草稿：$draft'
                              : '点击输入对话或 / 指令…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.subheadline
                              .of(context)
                              .copyWith(
                                color: hasDraft
                                    ? context.ink
                                    : context.inkTertiary,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (busy)
              FrostedTapSurface(
                pill: true,
                fill: context.scheme.error.withValues(alpha: 0.16),
                onPressed: onStop,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Text(
                    '停止',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: context.scheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              )
            else if (hasDraft)
              IconButton(
                icon: GlyphIcon(
                  FrostedGlyphs.send,
                  size: 20,
                  color: context.accent,
                ),
                onPressed: onSendDraft,
                tooltip: '发送草稿',
              )
            else
              IconButton(
                icon: GlyphIcon(
                  FotextGlyphs.spark,
                  size: 19,
                  color: context.accent,
                ),
                onPressed: onImpersonate,
                tooltip: '帮我写 (Impersonate)',
              ),
          ],
        ),
      ),
    );
  }
}

/// 弹出式沉浸输入面板（原生 `showFormSheet`）：支持大面积多行输入、演绎快捷符号与内置代写。
class _TavernComposerSheet extends StatefulWidget {
  const _TavernComposerSheet({
    required this.controller,
    required this.persona,
    required this.onImpersonate,
  });

  final TextEditingController controller;
  final StPersona persona;
  final Future<String?> Function() onImpersonate;

  @override
  State<_TavernComposerSheet> createState() => _TavernComposerSheetState();
}

class _TavernComposerSheetState extends State<_TavernComposerSheet> {
  bool _impersonating = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _wrapOrInsert(String left, String right) {
    final c = widget.controller;
    final text = c.text;
    final sel = c.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final selected = text.substring(start, end);
    final inserted = '$left$selected$right';
    final next = text.replaceRange(start, end, inserted);
    final cursor = selected.isEmpty
        ? start + left.length
        : start + inserted.length;
    c.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }

  Future<void> _runImpersonate() async {
    if (_impersonating) return;
    setState(() => _impersonating = true);
    try {
      final res = await widget.onImpersonate();
      if (!mounted) return;
      if (res != null && res.isNotEmpty) {
        widget.controller.value = TextEditingValue(
          text: res,
          selection: TextSelection.collapsed(offset: res.length),
        );
      } else {
        showFrostedToast(context, '未生成代写内容，请检查模型配置');
      }
    } finally {
      if (mounted) setState(() => _impersonating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;
    final canSend = text.trim().isNotEmpty && !_impersonating;
    final words = countWords(text);
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                TavernAvatar(
                  name: widget.persona.name,
                  imagePath: widget.persona.avatarPath,
                  size: 26,
                  radius: AppCorner.sm,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '以「${widget.persona.name}」回复',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                if (text.isNotEmpty)
                  TextButton(
                    onPressed: () => widget.controller.clear(),
                    child: const Text('清空'),
                  ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: canSend
                      ? () => Navigator.of(context).pop(true)
                      : null,
                  child: const Text('发送'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            AiQuickConfigBar(
              slot: ModelRouteSlot.tavern,
              inlineThinking: false,
              enabled: !_impersonating,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: widget.controller,
              autofocus: true,
              minLines: 4,
              maxLines: 9,
              style: ParagraphStyleScope.of(context).bodyStyle(context),
              decoration: const InputDecoration(
                hintText: '写下你的台词、动作描写，或 /sys /roll /note 指令…',
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _toolChip(context, '「」', () => _wrapOrInsert('「', '」')),
                        _toolChip(
                          context,
                          '*动作*',
                          () => _wrapOrInsert('*', '*'),
                        ),
                        _toolChip(context, '（）', () => _wrapOrInsert('（', '）')),
                        _toolChip(
                          context,
                          '/sys',
                          () => _wrapOrInsert('/sys ', ''),
                        ),
                        _toolChip(
                          context,
                          _impersonating ? '代写中…' : '帮我写',
                          _impersonating ? null : _runImpersonate,
                          accent: true,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$words 字',
                  style: AppTextStyle.caption2
                      .of(context)
                      .copyWith(color: context.inkTertiary),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolChip(
    BuildContext context,
    String label,
    VoidCallback? onTap, {
    bool accent = false,
  }) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: FrostedTapSurface(
      pill: true,
      fill: accent
          ? context.accent.withValues(alpha: 0.14)
          : context.scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          label,
          style: AppTextStyle.caption1
              .of(context)
              .copyWith(
                color: accent ? context.accent : context.inkSecondary,
                fontWeight: accent ? FontWeight.w600 : FontWeight.w400,
              ),
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------ 酒馆副驾驶面板

class _CopilotDialog extends StatefulWidget {
  const _CopilotDialog({
    required this.ctrl,
    required this.initialTab,
    required this.onTabChanged,
  });

  final TavernChatController ctrl;
  final _CopilotTab initialTab;
  final ValueChanged<_CopilotTab> onTabChanged;

  @override
  State<_CopilotDialog> createState() => _CopilotDialogState();
}

class _CopilotDialogState extends State<_CopilotDialog> {
  late _CopilotTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: '酒馆控制台',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
      child: SizedBox(
        height: 460,
        width: 380,
        child: _TavernCopilotPane(
          ctrl: widget.ctrl,
          tab: _tab,
          onTabChanged: (t) {
            setState(() => _tab = t);
            widget.onTabChanged(t);
          },
        ),
      ),
    );
  }
}

class _TavernCopilotPane extends StatefulWidget {
  const _TavernCopilotPane({
    required this.ctrl,
    required this.tab,
    required this.onTabChanged,
  });

  final TavernChatController ctrl;
  final _CopilotTab tab;
  final ValueChanged<_CopilotTab> onTabChanged;

  @override
  State<_TavernCopilotPane> createState() => _TavernCopilotPaneState();
}

class _TavernCopilotPaneState extends State<_TavernCopilotPane> {
  List<StPersona> _personas = const [];
  List<StPreset> _presets = const [];
  List<StLorebook> _lorebooks = const [];

  @override
  void initState() {
    super.initState();
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    final repo = context.read<TavernRepo>();
    final personas = await repo.personas();
    final presets = await repo.presets();
    final lorebooks = await repo.lorebooks();
    if (!mounted) return;
    setState(() {
      _personas = personas;
      _presets = presets;
      _lorebooks = lorebooks;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.ctrl,
      builder: (context, _) {
        return Column(
          children: [
            FrostedCard(
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  for (final t in _CopilotTab.values)
                    Expanded(
                      child: FrostedTapSurface(
                        radius: AppCorner.sm,
                        fill: t == widget.tab
                            ? context.accent.withValues(alpha: 0.14)
                            : const Color(0x00000000),
                        onPressed: () => widget.onTabChanged(t),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Text(
                            t.label,
                            textAlign: TextAlign.center,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(
                                  color: t == widget.tab
                                      ? context.accent
                                      : context.inkSecondary,
                                  fontWeight: t == widget.tab
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: switch (widget.tab) {
                _CopilotTab.inspect => _buildInspect(context),
                _CopilotTab.memory => _buildMemory(context),
                _CopilotTab.config => _buildConfig(context),
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildInspect(BuildContext context) {
    final prompt = widget.ctrl.lastPrompt;
    if (prompt == null) {
      return const FrostedEmpty(
        title: '还没有发送记录',
        message: '发送一轮消息后，这里会完整展示实际发往模型的每一块 Prompt、Token 消耗与命中的世界书。',
        icon: FotextGlyphs.ai,
      );
    }
    final usage = widget.ctrl.lastUsage;
    final usageText = usage.hasUsage
        ? formatTokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            cachedTokens: usage.cachedTokens,
          )
        : '';
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      children: [
        FrostedCard(
          padding: const EdgeInsets.all(10),
          child: Text(
            '估算 ${prompt.estimatedTokens} / ${prompt.budgetTokens} tok · '
            '命中世界书 ${prompt.worldInfo.activated.length} 条'
            '${prompt.truncatedMessages > 0 ? ' · 已裁剪最旧 ${prompt.truncatedMessages} 楼' : ''}'
            '${usageText.isNotEmpty ? '\n实测：$usageText' : ''}',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary),
          ),
        ),
        if (prompt.worldInfo.activated.isNotEmpty) ...[
          const FrostedSectionTitle('命中世界书'),
          for (final item in prompt.worldInfo.activated)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: FrostedCard(
                padding: const EdgeInsets.all(9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.entry.name.isEmpty
                                ? '条目 #${item.entry.uid}'
                                : item.entry.name,
                            style: AppTextStyle.caption1.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                        FrostedTag(label: item.triggerReason),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.renderedContent,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: context.inkSecondary),
                    ),
                  ],
                ),
              ),
            ),
        ],
        const FrostedSectionTitle('最终发送消息栈'),
        for (final b in prompt.inspectBlocks)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: FrostedCard(
              padding: const EdgeInsets.all(9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      FrostedTag(
                        label: b.role.name,
                        color: b.cacheable
                            ? context.accent
                            : context.inkSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          b.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                      ),
                      Text(
                        '${b.tokens}t',
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    b.content,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMemory(BuildContext context) {
    final chat = widget.ctrl.chat;
    if (chat == null) return const SizedBox.shrink();
    final note = chat.authorsNote;
    final hasChatSys = chat.systemPromptOverride.trim().isNotEmpty;
    final previewSys = hasChatSys
        ? chat.systemPromptOverride.trim()
        : widget.ctrl.presetMainPrompt.trim();
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      children: [
        FrostedSectionTitle(
          '系统提示词',
          trailing: FrostedTag(
            label: widget.ctrl.activeSystemPromptSource,
            color: context.accent,
          ),
        ),
        FrostedCard(
          onPressed: () async {
            final text = await showFrostedInputDialog(
              context,
              title: '本对话专属系统提示词',
              initial: chat.systemPromptOverride,
              hint: '留空则沿用预设/角色卡；支持 {{original}} 在原系统提示后追加',
              multiline: true,
              confirmText: '保存',
              draftKey: 'quick_sys:chat:${chat.id}',
            );
            if (text == null) return;
            await widget.ctrl.updateChatSystemPrompt(text);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                previewSys.isEmpty ? '点此设置本对话专属系统提示词…' : previewSys,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: hasChatSys ? context.ink : context.inkSecondary,
                      height: 1.45,
                    ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hasChatSys ? '已启用本对话覆写（点此改或清空）' : '点此覆写本对话 · 留空跟预设',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: context.inkTertiary),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FrostedTapSurface(
                    pill: true,
                    fill: context.accent.withValues(alpha: 0.14),
                    onPressed: () async {
                      await pushPage(
                        context,
                        const SystemPromptPage(
                          initialMode: SystemPromptMode.tavern,
                        ),
                      );
                      await widget.ctrl.refreshMeta();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        '管理中心',
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(
                              color: context.accent,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const FrostedSectionTitle('作者注释 (Author\'s Note)'),
        FrostedCard(
          onPressed: () async {
            final text = await showFrostedInputDialog(
              context,
              title: '编辑作者注释',
              initial: note.content,
              hint: '导演指令、场景氛围或剧情提醒（会按深度持续注入）',
              multiline: true,
              draftKey: 'tavern_an:${chat.id}',
            );
            if (text == null) return;
            await widget.ctrl.updateAuthorsNote(note.copyWith(content: text));
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                note.content.isEmpty ? '点此填写作者注释…' : note.content,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: note.content.isEmpty
                          ? context.inkTertiary
                          : context.ink,
                    ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FrostedTag(label: '深度 @D${note.depth}'),
                  FrostedTag(label: '角色 ${note.role.name}'),
                  FrostedTapSurface(
                    pill: true,
                    fill: context.cardFill,
                    onPressed: () async {
                      final d = await showFrostedInputDialog(
                        context,
                        title: '作者注释注入深度',
                        initial: '${note.depth}',
                        draftKey: 'tavern_an_depth:${chat.id}',
                      );
                      final parsed = int.tryParse(d ?? '');
                      if (parsed != null) {
                        await widget.ctrl.updateAuthorsNote(
                          note.copyWith(depth: parsed.clamp(0, 99)),
                        );
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        '改深度',
                        style: AppTextStyle.caption2.of(context),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const FrostedSectionTitle('长对话滚动摘要'),
        FrostedCard(
          onPressed: () async {
            final text = await showFrostedInputDialog(
              context,
              title: '编辑前情摘要',
              initial: chat.summary,
              multiline: true,
              draftKey: 'tavern_summary:${chat.id}',
            );
            if (text != null) await widget.ctrl.updateSummaryManual(text);
          },
          child: Text(
            chat.summary.isEmpty
                ? '还没有摘要。长对话超过上下文窗口时，摘要能守住远期剧情记忆。'
                : chat.summary,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(
                  color: chat.summary.isEmpty
                      ? context.inkTertiary
                      : context.ink,
                ),
          ),
        ),
        const SizedBox(height: 8),
        AiQuickConfigBar(
          slot: ModelRouteSlot.tavernSummary,
          inlineThinking: false,
          enabled: !widget.ctrl.busy,
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: () => widget.ctrl.summarizeChat(),
          child: const Text('AI 一键提炼前情摘要'),
        ),
        if (chat.variables.isNotEmpty) ...[
          const SizedBox(height: 12),
          const FrostedSectionTitle('当前会话变量'),
          FrostedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in chat.variables.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${e.key} = ${e.value}',
                      style: AppTextStyle.caption1.of(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildConfig(BuildContext context) {
    final chat = widget.ctrl.chat;
    final settings = context.watch<FotextSettings>();
    if (chat == null) return const SizedBox.shrink();
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: AiQuickConfigBar(slot: ModelRouteSlot.tavern),
        ),
        FrostedListRow(
          title: const Text('用户人设'),
          subtitle: Text(widget.ctrl.persona.name),
          trailing: const GlyphIcon(Glyphs.chevronForward, size: 15),
          onPressed: () async {
            final picked = await showFrostedChoices<String>(
              context,
              title: '切换本对话人设',
              choices: [
                for (final p in _personas)
                  FrostedChoice(
                    value: p.id,
                    label: p.name,
                    selected: p.id == widget.ctrl.persona.id,
                  ),
              ],
            );
            if (picked != null) await widget.ctrl.switchPersona(picked);
          },
        ),
        FrostedListRow(
          title: const Text('对话预设'),
          subtitle: Text(widget.ctrl.preset.name),
          trailing: const GlyphIcon(Glyphs.chevronForward, size: 15),
          onPressed: () async {
            final picked = await showFrostedChoices<String>(
              context,
              title: '切换本对话预设',
              choices: [
                for (final p in _presets)
                  FrostedChoice(
                    value: p.id,
                    label: p.name,
                    selected: p.id == widget.ctrl.preset.id,
                  ),
              ],
            );
            if (picked != null) await widget.ctrl.switchPreset(picked);
          },
        ),
        FrostedListRow(
          title: const Text('自定义聊天背景'),
          subtitle: Text(chat.backgroundPath.isEmpty ? '跟随默认' : '已设置自定义背景'),
          trailing: const GlyphIcon(FrostedGlyphs.image, size: 17),
          onPressed: () async {
            final picked = await FilePicker.platform.pickFiles(
              type: FileType.image,
              withData: true,
            );
            final file = picked?.files.firstOrNull;
            if (file == null || !context.mounted) return;
            var bytes = file.bytes;
            if (bytes == null && file.path != null) {
              bytes = await File(file.path!).readAsBytes();
            }
            if (bytes == null || !context.mounted) return;
            final path = await context.read<TavernRepo>().saveAssetBytes(
              bytes,
              subDir: 'backgrounds',
              fileName: 'bg-${chat.id}.png',
            );
            if (path.isNotEmpty) await widget.ctrl.setChatBackground(path);
          },
        ),
        if (chat.backgroundPath.isNotEmpty)
          FrostedListRow(
            title: const Text('清除本对话背景'),
            onPressed: () => widget.ctrl.setChatBackground(''),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '背景模糊：${settings.tavernBgBlur.toStringAsFixed(0)} · '
                '压暗：${(settings.tavernBgDim * 100).round()}%',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.inkSecondary),
              ),
              Slider(
                value: settings.tavernBgBlur,
                min: 0,
                max: 24,
                onChanged: settings.setTavernBgBlur,
              ),
              Slider(
                value: settings.tavernBgDim,
                min: 0,
                max: 0.85,
                onChanged: settings.setTavernBgDim,
              ),
            ],
          ),
        ),
        if (_lorebooks.isNotEmpty) ...[
          const FrostedSectionTitle('本对话额外挂载世界书'),
          for (final b in _lorebooks)
            FrostedListRow(
              title: Text(b.name),
              subtitle: Text(b.globalEnabled ? '全局已启用' : b.scope.label),
              trailing: Switch(
                value: b.globalEnabled || chat.linkedLorebookIds.contains(b.id),
                onChanged: b.globalEnabled
                    ? null
                    : (_) => widget.ctrl.toggleLinkedLorebook(b.id),
              ),
            ),
        ],
        const SizedBox(height: 8),
        FrostedListRow(
          title: const Text('管理全部预设 / 世界书 / 正则'),
          trailing: const GlyphIcon(Glyphs.chevronForward, size: 15),
          onPressed: () => pushPage(context, const TavernPresetsPage()),
        ),
      ],
    );
  }
}

/// 酒馆对话转小说章节的方式选择窗：在发起 AI 改写前支持直接切换模型与思考强度。
class _TavernExportNovelSheet extends StatelessWidget {
  const _TavernExportNovelSheet({
    required this.bookTitle,
    required this.messageCount,
  });

  final String bookTitle;
  final int messageCount;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(FotextGlyphs.quill, size: 18, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '导出方式（共 $messageCount 楼）',
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        '目标作品：《$bookTitle》',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: context.inkTertiary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const GlyphIcon(Glyphs.close, size: 19),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: '关闭',
                ),
              ],
            ),
            const SizedBox(height: 12),
            FrostedCard(
              onPressed: () => Navigator.of(context).pop('raw'),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '直接整理为章节草稿',
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '保留原对话正文，速度最快，不调用 AI',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            FrostedCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              fill: context.accent.withValues(alpha: 0.08),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'AI 按作品文风改写落章',
                    style: AppTextStyle.subheadline
                        .of(context, emphasized: true)
                        .copyWith(color: context.accent),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '参照目标作品的文风基调与叙事视角润色成小说章节',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.inkSecondary),
                  ),
                  const SizedBox(height: 8),
                  const AiQuickConfigBar(slot: ModelRouteSlot.polish),
                  const SizedBox(height: 10),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop('rewrite'),
                    child: const Text('开始 AI 改写并落章'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
