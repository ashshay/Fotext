import 'book_repo.dart';
import 'models.dart';
import 'settings.dart';

/// 首次启动时自动写入书架的《Fotext · 使用说明书》。
///
/// 它本身就是一本普通作品：既可以直接进入阅读态浏览，也可以在写作页侧边
/// 「AI 共创对话」里直接向 AI 提问软件用法；随 [manualRevision] 升级自动刷新
/// （若用户在当前版本手动删除了它，不会每次启动重复重建，可从「我的 → 使用说明书」随时恢复）。
abstract final class ManualSeeder {
  static const String manualBookId = 'builtin-fotext-manual';
  static const int manualRevision = 1;

  static Future<Book?> ensureSeeded({
    required BookRepo repo,
    required FotextSettings settings,
    bool force = false,
  }) async {
    final existing = await repo.book(manualBookId);
    final isFirstInstall = settings.manualRevision == 0;
    final needsUpgrade =
        settings.manualRevision > 0 &&
        settings.manualRevision < manualRevision &&
        existing != null;
    if (!force && !isFirstInstall && !needsUpgrade) {
      if (settings.manualRevision < manualRevision) {
        settings.setManualRevision(manualRevision);
      }
      return existing;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final book = Book(
      id: manualBookId,
      title: 'Fotext · 使用说明书',
      author: 'Fotext 内置指南',
      genre: '使用指南',
      synopsis: '覆盖书架管理、分卷与批量管理、AI 多模型分选与思考强度、侧边共创对话、自动保存、断流恢复与酒馆模式。可直接阅读，也可打开侧边 AI 直接提问用法。',
      accentArgb: existing?.accentArgb ?? 0xFF4E9EF5,
      pinned: existing?.pinned ?? false,
      dailyGoal: existing?.dailyGoal ?? settings.defaultDailyGoal,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    await repo.store.saveBook(book);

    // 清理旧版内置说明书的分卷与章节后按当前版本重建。
    final oldVolumes = await repo.store.volumes(manualBookId);
    for (final v in oldVolumes) {
      await repo.store.deleteVolume(v.id);
    }

    var volIndex = 0;
    var chIndex = 0;
    for (final section in _sections) {
      final volume = Volume(
        id: 'builtin-manual-vol-${volIndex + 1}',
        bookId: manualBookId,
        title: section.volumeTitle,
        sortIndex: volIndex++,
      );
      await repo.store.saveVolume(volume);
      for (final chapter in section.chapters) {
        final content = chapter.content.trim();
        await repo.store.saveChapter(
          Chapter(
            id: 'builtin-manual-ch-${chIndex + 1}',
            bookId: manualBookId,
            volumeId: volume.id,
            title: chapter.title,
            content: content,
            summary: chapter.summary,
            sortIndex: chIndex++,
            wordCount: countWords(content),
            status: 1,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    }
    await repo.recomputeBookWords(manualBookId);
    settings.setManualRevision(manualRevision);
    return (await repo.book(manualBookId)) ?? book;
  }

  static const List<
    ({
      String volumeTitle,
      List<({String title, String summary, String content})> chapters,
    })
  >
  _sections = [
    (
      volumeTitle: '第一卷 · 快速上手',
      chapters: [
        (
          title: '第一章 欢迎与核心理念',
          summary: '介绍 Fotext 的纯本地隐私存储、双核（长篇写作 + 酒馆）与双端形态。',
          content: '''欢迎使用 Fotext。所有书稿、设定、对话记录与 API 密钥均 100% 存储在你的设备本地，应用不依赖任何云端服务器，只有你主动发起 AI 请求时才会直连你填写的模型服务商。

本书本身就是一部普通作品：你可以点右上角「阅读」沉浸式翻看，也可以在写作页打开「AI 共创对话」直接向 AI 提问软件用法；如果误删，随时可在「我的 → 使用说明书」重新生成。

主界面底部（平板为左侧栏）分为四个区域：
1. 书架：管理全部作品、今日码字打卡、新建与导出书籍。
2. 酒馆：原生 SillyTavern 角色扮演剧场，支持 V1/V2/V3/CHARX 角色卡、世界书、预设、正则与群聊，并可一键将人物或对话与长篇小说双向打通。
3. 工坊：管理跨书复用的系统提示词、技能卡、文风样章与酒馆资产。
4. 我的：码字热力图、AI 服务商与模型分选、数据导入导出与外观排版。''',
        ),
        (
          title: '第二章 书架、分卷与批量管理',
          summary: '说明新建作品、导入导出、分卷删除（可移走章节）、全书搜索与章节批量管理。',
          content: '''【书架操作】
点击右上角「＋」新建作品；长按任意封面或列表行可置顶、导出书籍、重命名或删除。

【分卷管理】
进入作品工作台后，每个分卷右侧提供「＋（新增章节）」与「…（分卷操作）」菜单，支持重命名、导出这一卷与删除这一卷。删除非空分卷且本书存在其他分卷时，可选择「仅删分卷，将章节移至其他分卷」保留正文，或「一并删除分卷及章节（二次确认）」。

【章节批量管理与全书搜索】
点击顶栏搜索图标可按标题与正文全文检索并高亮片段，点击结果直接跳转定位。
在作品设定菜单或章节长按菜单中进入「批量管理」后，可多选章节进行批量移动分卷、批量合并（合并前自动为首章拍快照）、一键重排章节序号（保留副标题）以及批量删除，也可直接上下微调顺序。

【书籍导出】
在书架长按菜单、作品工作台顶栏/设定/分卷菜单、章节页顶栏菜单或「我的 → 数据与备份」中均可打开导出面板，支持合集 TXT、单文件 Markdown、分章 TXT ZIP、分章 Markdown ZIP 与一键复制全文，并可按整书或单卷导出、过滤空章节、控制首行缩进与书名简介。''',
        ),
        (
          title: '第三章 写作现场与自动保存',
          summary: '介绍写作态/阅读态切换、查找替换、文本框自动保存与草稿恢复。',
          content: '''【写作态与阅读态】
点击顶栏「写作 / 阅读」胶囊即可互切，两态共享同一段落锚点。写作态底部常驻 AI 创作栏；阅读态支持左右屏边缘点击翻页、进度滑块、跨章连读与长按段落记伏笔/待改/AI 润色。

【本章查找与替换】
点击写作页顶栏章节标题，在下拉菜单中选择「查找与替换」，即可展开紧凑工具条，支持逐个跳转命中位置、替换当前或全部替换，并支持撤销。

【全面自动保存】
章节正文、世界观设定、系统提示词与章节梗概均会在停止输入后自动落盘，并在切后台或退出前立即冲刷。
此外，AI 写作要求弹窗、酒馆聊天输入框、侧边 AI 对话输入框、人物卡、设定卡与各类编辑弹窗均支持未提交草稿自动暂存：误触弹窗外部关闭或系统回收后再次打开，会自动恢复上次内容并给出「还原」按钮；点击提交、保存或显式「取消」后会清理草稿。搜索框与 API Key 不会写入草稿。可在「我的 → 稿纸与排版」开关「自动保存输入草稿」，或在「我的 → 数据与备份」一键清空暂存草稿。''',
        ),
      ],
    ),
    (
      volumeTitle: '第二卷 · AI 协作与进阶',
      chapters: [
        (
          title: '第四章 模型分选与思考强度',
          summary: '说明 8 路任务模型独立分选、默认回退链以及全入口思考强度切换。',
          content: '''前往「我的 → AI 服务商与模型」，选择任意服务商填写 API Key（本地 Ollama / LM Studio 无需 Key），点击「从 /models 拉取」勾选常用型号。

【按任务分选模型】
只需配置「正文模型」即可全站使用；其余槽位均可按需单独指定，留空时自动沿回退链跟随，也可在切换弹层随时点「恢复跟随」：
• 正文模型：写全章 / 续写 / 自由写作（默认兜底）
• 润色改写模型：润色 / 扩写 / 精简 / 润色对白 / 酒馆改写落章
• 推理模型：给走向 / 整章审稿
• 共创对话模型：编辑器侧边跟书 AI 多轮对话
• 章节梗概模型：章节梗概总结与写前静默梗概
• 章节标题模型：AI 生成章节候选标题（留空先跟随梗概模型，再跟随正文模型）
• 酒馆模型：酒馆角色扮演回复 / 续写 / 代写
• 酒馆摘要模型：酒馆长对话滚动摘要（留空先跟随梗概模型，再跟随酒馆模型）

【便捷切换与思考强度】
所有调用 AI 的地方（写作底栏、写作要求窗、AI 审阅卡、AI 标题窗、章节梗概窗、侧边共创对话、快捷系统提示词窗、酒馆快捷栏/输入窗/控制台/转小说窗）都内置了模型与思考强度（自动 / 关闭 / 低 / 中 / 高）快捷切换入口，点开模型胶囊还能搜索型号并同窗调节思考强度。''',
        ),
        (
          title: '第五章 断流恢复、提交日志与侧边对话',
          summary: '介绍非流式、自动抗截断、0.5s 检查点、提交日志、写前静默梗概与跟书多轮对话。',
          content: '''【生成稳定性与断流恢复】
流式生成期间每约 0.5 秒自动保存本地检查点；主动停止、断网、报错或应用意外退出后，重新打开对应章节或对话可恢复「未完成草稿」，无需重调模型，也不会覆盖原有成功内容。
若服务端连续 3 分钟未返回任何有效正文或思维链（纯保活心跳包不计），应用会自动中止并保留已生成片段。
在「AI 服务商与模型 → 生成方式与稳定性」（或 AI 面板扳手按钮）中，还可开启：
• 非流式接收：等待完整 JSON 响应后显示，适合不稳定代理。
• 自动抗截断续写：达长度上限或断流时自动无缝续接（最多 2 轮）。
• 生成正文前静默生成梗概：先用章节梗概模型总结，失败时弹窗三选一（重试 / 使用已有继续 / 取消）。
• 尾部衔接上一章：可调上一章末尾 1–20 个自然段，仅作为当轮前情参考注入用户消息，不污染稳定系统前缀。

【缓存命中率与提交日志】
AI 审阅卡与共创对话气泡会显示真实输入/输出 Token 与服务端缓存命中率；点击胶囊可打开三级可折叠「提交日志（预设与系统提示词 / 上下文明细 / 本轮提交提示词）」，清楚核对本次究竟喂给了模型什么。

【跟书走的侧边 AI 多轮对话】
平板端直接位于写作页右栏，手机端可点写作页顶栏对话图标或章节菜单「打开 AI 面板」呼出。对话持久化绑定整本书，按章节断点自动折叠（默认展开当前章、收起历史章）；支持多候选重写与编辑重发（仅当前生效版本计入后续上下文，避免 Token 膨胀），AI 回复可一键写入当前章节正文（非空时先确认并自动留快照）或写入本章梗概。''',
        ),
        (
          title: '第六章 酒馆模式与长篇互通',
          summary: '简述酒馆角色扮演功能以及与小说人物卡/章节的双向联动。',
          content: '''酒馆模式内置纯 Flutter 渲染引擎，无需 WebView 或外部后端：
• 支持导入/导出 PNG（ccv3 / chara 双块）、V3 JSON 与 CHARX 角色卡。
• 支持世界书（常驻蓝灯、主/次关键词逻辑门、正则与递归扫描）、Prompt Manager 预设排序、宏引擎与多作用域正则管道。
• 在小说「人物设定」页可一键点击「试戏」把人物卡带入酒馆开聊；在酒馆聊天室「＋ → 整段对话转为小说章节」或单条楼层菜单中，可将精彩戏份直接整理或交由 AI 按作品文风改写落章。''',
        ),
      ],
    ),
  ];
}
