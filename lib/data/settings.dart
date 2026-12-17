import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/llm/provider_models.dart';
import 'draft_store.dart';

/// 特殊强调色值：跟随色相缓慢循环（TiebaFrosted 同款）。
const int accentHueCycle = -1;

/// 液态玻璃档位（关 / 标准 / 超高）。
enum LiquidGlassLevel { off, standard, ultra }

/// 平板模式：跟随屏幕 / 总是平板 / 总是手机。
enum TabletLayout {
  auto('跟随屏幕'),
  tablet('总是平板'),
  phone('总是手机');

  const TabletLayout(this.label);

  final String label;
}

/// 手机底栏外观：悬浮药丸，或贴底通栏。
enum DockLayout {
  floating('悬浮式'),
  fixed('固定式');

  const DockLayout(this.label);

  final String label;
}

/// 正文排版里可单独微调的那几类文字。
enum TypeCategory {
  heading('卷章大标题'),
  body('正文段落'),
  dialogue('人物对话'),
  aiCard('AI 批注与 Diff'),
  lore('设定集卡片');

  const TypeCategory(this.label);

  final String label;
}

/// 稿纸的衬线/无衬线偏好。
enum BodyFont {
  sans('无衬线'),
  serif('衬线（宋/楷）');

  const BodyFont(this.label);

  final String label;
}

/// Fotext 的全部设置（SharedPreferences + ChangeNotifier）。
///
/// 只有「会改变树形态或主题身份」的字段才值得进 [Selector] 的切片；字号、行高、
/// 段距这类每帧都要读的排版参数走单独的 [ParagraphStyleScope]，拖动滑块不重建
/// 整棵树，也不触发主题过渡截屏。
class FotextSettings extends ChangeNotifier {
  FotextSettings(this._prefs) {
    _load();
    drafts = TextDraftStore(_prefs, enabled: autoSaveDrafts);
  }

  final SharedPreferences _prefs;

  /// 全局文本框输入草稿仓库：保护未保存的表单、弹层与聊天输入框内容。
  late final TextDraftStore drafts;

  static const _p = 'fotext.';

  // ------------------------------------------------------------------ 外观
  int darkMode = 0; // 0 跟随系统 / 1 浅色 / 2 深色
  int accentColor = 0; // 0 跟随壁纸 Monet / ARGB / -1 色相循环
  ColorStyle colorStyle = ColorStyle.soft;
  LiquidGlassLevel liquidGlass = LiquidGlassLevel.standard;
  DockGlassPreset dockGlassStyle = DockGlassPreset.prism;
  double dockFrostAmount = 0.0;
  double dockRefractionAmount = 1.0;
  DockLayout dockLayout = DockLayout.floating;
  TabletLayout tabletLayout = TabletLayout.auto;
  bool blurEffects = true;
  bool topBarGlassEdge = false;
  bool reduceMotion = false;
  double cornerScale = 1.0;

  // ------------------------------------------------------------------ 排版
  /// 全局字号倍率（PrismApp.textScale），与主题缓存无关。
  double fontScale = 1.0;

  /// 全局字重偏移（步数，1 步 = 100）。
  int fontWeightDelta = 0;

  /// 正文行高倍率，1.4–2.2。
  double lineHeight = 1.75;

  /// 段间距（dp），0–24。
  double paragraphSpacing = 10;

  /// 段首缩进两个全角字符。
  bool firstLineIndent = true;

  /// 正文衬线体（宋/楷）。
  BodyFont bodyFont = BodyFont.sans;

  /// 人物对话用另一种颜色/缩进区分。
  bool dialogueStyled = true;

  /// 分类倍率：以正文为 1.0 的额外微调。
  Map<TypeCategory, double> typeScale = {
    for (final c in TypeCategory.values) c: 1.0,
  };

  // ------------------------------------------------------------------ 写作
  /// 防抖落盘间隔（毫秒）。
  int autoSaveMs = 1200;

  /// 自动保存各类文本框中尚未提交的输入草稿（弹层误关 / 切后台后自动恢复）。
  bool autoSaveDrafts = true;

  /// 自动快照间隔（分钟），0 = 关闭。
  int snapshotMinutes = 5;

  /// 新建作品的默认日更目标。
  int defaultDailyGoal = 2000;

  /// 快捷标点顶托栏。
  bool quickPunctBar = true;

  /// 顶栏随滚动自动收起。
  bool autoHideBars = true;

  /// 阅读模式默认隐藏顶底栏。
  bool readModeImmersive = true;

  /// 编辑器打字时保持屏幕常亮。
  bool keepScreenOn = true;

  // -------------------------------------------------------------------- AI
  /// 四路任务分工。
  ModelRoute modelRoute = const ModelRoute();
  double temperature = 0.9;

  /// 硬性回复 token 上限；`0` 表示不限（对齐 Chatbox，不发 max_tokens，避免推理模型思考吃光配额截断）。
  int maxTokens = 0;

  /// 一次性拼进请求的上下文预算（token）。
  int contextBudget = 32000;

  /// 动态触发设定卡时扫描的正文字数。
  int loreScanWindow = 2000;

  /// 续写时带上的上一章末尾字数（衔接锚点）。
  int anchorChars = 800;

  /// 生成完成后自动提炼本章摘要。
  bool autoSummary = false;

  /// 发往模型时的思考强度：自动沿用任务 / 预设默认，其余档位显式覆盖。
  ThinkingLevel thinkingLevel = ThinkingLevel.auto;

  /// 非流式接收：等待模型返回完整 JSON 响应后再显示（适合不稳定代理/中转）。
  bool aiNonStreaming = false;

  /// 自动抗截断：生成被长度截断或异常断流时，自动有限续写（最多 2 轮）。
  bool aiAutoContinue = false;

  /// 生成正文前先静默生成并写入本章梗概（失败时弹三选一：重试 / 用已有 / 取消）。
  bool autoSummaryBeforeWrite = false;

  /// 写作时携带上一章末尾若干自然段作为当轮衔接参考（不写入稳定系统前缀）。
  bool useTailAnchor = true;

  /// 尾部衔接带上的上一章末尾自然段数（1–20）。
  int tailAnchorParagraphs = 2;

  /// 已初始化的内置《使用说明书》版本号。
  int manualRevision = 0;

  /// 长篇小说写作的自定义全局系统提示词（留空则使用内置默认创作守则）。
  String writingSystemPrompt = '';

  // ------------------------------------------------------------- 备份与同步
  int lastBackupAt = 0;
  String webdavUrl = '';
  String webdavUser = '';
  String webdavPassword = '';

  // --------------------------------------------------------------- 酒馆设置
  /// 当前全局激活的酒馆预设 id（空则用内置第一套）。
  String tavernPresetId = '';

  /// 当前全局激活的用户人设 id。
  String tavernPersonaId = '';

  /// 酒馆全局变量（`{{setglobalvar}}` / `{{getglobalvar}}`）。
  Map<String, String> tavernGlobalVars = const {};

  /// 聊天背景压暗程度（0.0–0.85）。
  double tavernBgDim = 0.35;

  /// 聊天背景高斯模糊（0–24）。
  double tavernBgBlur = 8.0;

  /// 全局默认聊天背景路径。
  String tavernDefaultBgPath = '';

  /// 每隔 N 条消息自动触发一次滚动摘要（0 = 仅手动）。
  int tavernAutoSummaryEvery = 0;

  /// 聊天输入框上方是否显示快捷回复胶囊条。
  bool tavernShowQuickReplies = true;

  // ---------------------------------------------------------------- 读取

  void _load() {
    final prefs = _prefs;
    darkMode = prefs.getInt('${_p}darkMode') ?? 0;
    accentColor = prefs.getInt('${_p}accentColor') ?? 0;
    colorStyle = _enumOf(
      ColorStyle.values,
      prefs.getInt('${_p}colorStyle'),
      ColorStyle.soft,
    );
    liquidGlass = _enumOf(
      LiquidGlassLevel.values,
      prefs.getInt('${_p}liquidGlass'),
      LiquidGlassLevel.standard,
    );
    dockGlassStyle = _enumOf(
      DockGlassPreset.values,
      prefs.getInt('${_p}dockGlassStyle'),
      DockGlassPreset.prism,
    );
    dockFrostAmount = (prefs.getDouble('${_p}dockFrost') ?? 0).clamp(0.0, 1.0);
    dockRefractionAmount = (prefs.getDouble('${_p}dockRefraction') ?? 1).clamp(
      0.0,
      1.0,
    );
    dockLayout = _enumOf(
      DockLayout.values,
      prefs.getInt('${_p}dockLayout'),
      DockLayout.floating,
    );
    tabletLayout = _enumOf(
      TabletLayout.values,
      prefs.getInt('${_p}tabletLayout'),
      TabletLayout.auto,
    );
    blurEffects = prefs.getBool('${_p}blurEffects') ?? true;
    topBarGlassEdge = prefs.getBool('${_p}topBarGlassEdge') ?? false;
    reduceMotion = prefs.getBool('${_p}reduceMotion') ?? false;
    cornerScale = (prefs.getDouble('${_p}cornerScale') ?? 1.0).clamp(0.0, 1.5);

    fontScale = (prefs.getDouble('${_p}fontScale') ?? 1.0).clamp(0.85, 1.35);
    fontWeightDelta = (prefs.getInt('${_p}fontWeightDelta') ?? 0).clamp(-2, 2);
    lineHeight = (prefs.getDouble('${_p}lineHeight') ?? 1.75).clamp(1.4, 2.2);
    paragraphSpacing = (prefs.getDouble('${_p}paragraphSpacing') ?? 10).clamp(
      0.0,
      24.0,
    );
    firstLineIndent = prefs.getBool('${_p}firstLineIndent') ?? true;
    bodyFont = _enumOf(
      BodyFont.values,
      prefs.getInt('${_p}bodyFont'),
      BodyFont.sans,
    );
    dialogueStyled = prefs.getBool('${_p}dialogueStyled') ?? true;
    final rawScales = prefs.getString('${_p}typeScale');
    if (rawScales != null && rawScales.isNotEmpty) {
      try {
        final map = jsonDecode(rawScales) as Map;
        typeScale = {
          for (final c in TypeCategory.values)
            c: ((map[c.name] as num?)?.toDouble() ?? 1.0).clamp(0.8, 1.6),
        };
      } on Object {
        // 解析失败就保持默认倍率。
      }
    }

    autoSaveMs = (prefs.getInt('${_p}autoSaveMs') ?? 1200).clamp(400, 5000);
    autoSaveDrafts = prefs.getBool('${_p}autoSaveDrafts') ?? true;
    snapshotMinutes = (prefs.getInt('${_p}snapshotMinutes') ?? 5).clamp(0, 60);
    defaultDailyGoal = (prefs.getInt('${_p}defaultDailyGoal') ?? 2000).clamp(
      100,
      50000,
    );
    quickPunctBar = prefs.getBool('${_p}quickPunctBar') ?? true;
    autoHideBars = prefs.getBool('${_p}autoHideBars') ?? true;
    readModeImmersive = prefs.getBool('${_p}readModeImmersive') ?? true;
    keepScreenOn = prefs.getBool('${_p}keepScreenOn') ?? true;

    final rawRoute = prefs.getString('${_p}modelRoute');
    if (rawRoute != null && rawRoute.isNotEmpty) {
      try {
        modelRoute = ModelRoute.fromJson(
          (jsonDecode(rawRoute) as Map).cast<String, Object?>(),
        );
      } on Object {
        // 坏数据退回空路由。
      }
    }
    temperature = (prefs.getDouble('${_p}temperature') ?? 0.9).clamp(0.0, 2.0);
    // 兼容旧版本默认值 2048：未显式打开硬性上限开关时一律走 0（不限），防思考模型截断。
    final explicitLimit = prefs.getBool('${_p}explicitMaxTokens') ?? false;
    final savedMax = prefs.getInt('${_p}maxTokens') ?? 0;
    maxTokens = explicitLimit ? savedMax.clamp(0, 65536) : 0;
    final savedBudget = prefs.getInt('${_p}contextBudget') ?? 32000;
    contextBudget = (savedBudget == 6000 ? 32000 : savedBudget).clamp(
      2000,
      200000,
    );
    loreScanWindow = (prefs.getInt('${_p}loreScanWindow') ?? 2000).clamp(
      400,
      8000,
    );
    anchorChars = (prefs.getInt('${_p}anchorChars') ?? 800).clamp(0, 4000);
    autoSummary = prefs.getBool('${_p}autoSummary') ?? false;
    thinkingLevel = ThinkingLevel.parse(prefs.getString('${_p}thinkingLevel'));
    aiNonStreaming = prefs.getBool('${_p}aiNonStreaming') ?? false;
    aiAutoContinue = prefs.getBool('${_p}aiAutoContinue') ?? false;
    autoSummaryBeforeWrite =
        prefs.getBool('${_p}autoSummaryBeforeWrite') ?? false;
    useTailAnchor = prefs.getBool('${_p}useTailAnchor') ?? true;
    tailAnchorParagraphs = (prefs.getInt('${_p}tailAnchorParagraphs') ?? 2)
        .clamp(1, 20);
    manualRevision = prefs.getInt('${_p}manualRevision') ?? 0;
    writingSystemPrompt = prefs.getString('${_p}writingSystemPrompt') ?? '';

    lastBackupAt = prefs.getInt('${_p}lastBackupAt') ?? 0;
    webdavUrl = prefs.getString('${_p}webdavUrl') ?? '';
    webdavUser = prefs.getString('${_p}webdavUser') ?? '';
    webdavPassword = prefs.getString('${_p}webdavPassword') ?? '';

    tavernPresetId = prefs.getString('${_p}tavernPresetId') ?? '';
    tavernPersonaId = prefs.getString('${_p}tavernPersonaId') ?? '';
    final rawGvars = prefs.getString('${_p}tavernGlobalVars');
    if (rawGvars != null && rawGvars.isNotEmpty) {
      try {
        final map = jsonDecode(rawGvars) as Map;
        tavernGlobalVars = {
          for (final e in map.entries) '${e.key}': '${e.value}',
        };
      } on Object {
        tavernGlobalVars = const {};
      }
    }
    tavernBgDim = (prefs.getDouble('${_p}tavernBgDim') ?? 0.35).clamp(
      0.0,
      0.85,
    );
    tavernBgBlur = (prefs.getDouble('${_p}tavernBgBlur') ?? 8.0).clamp(
      0.0,
      24.0,
    );
    tavernDefaultBgPath = prefs.getString('${_p}tavernDefaultBgPath') ?? '';
    tavernAutoSummaryEvery = (prefs.getInt('${_p}tavernAutoSummaryEvery') ?? 0)
        .clamp(0, 100);
    tavernShowQuickReplies =
        prefs.getBool('${_p}tavernShowQuickReplies') ?? true;
  }

  T _enumOf<T>(List<T> values, int? index, T fallback) {
    if (index == null || index < 0 || index >= values.length) return fallback;
    return values[index];
  }

  // ---------------------------------------------------------------- 写入

  void setDarkMode(int value) => _update(
    () => darkMode = value,
    () => _prefs.setInt('${_p}darkMode', value),
  );

  void setAccentColor(int argb) => _update(
    () => accentColor = argb,
    () => _prefs.setInt('${_p}accentColor', argb),
  );

  void setColorStyle(ColorStyle style) => _update(
    () => colorStyle = style,
    () => _prefs.setInt('${_p}colorStyle', style.index),
  );

  void setLiquidGlass(LiquidGlassLevel level) => _update(
    () => liquidGlass = level,
    () => _prefs.setInt('${_p}liquidGlass', level.index),
  );

  void setDockGlassStyle(DockGlassPreset style) => _update(
    () => dockGlassStyle = style,
    () => _prefs.setInt('${_p}dockGlassStyle', style.index),
  );

  void setDockFrost(double value) {
    final v = value.clamp(0.0, 1.0);
    _update(
      () => dockFrostAmount = v,
      () => _prefs.setDouble('${_p}dockFrost', v),
    );
  }

  void setDockRefraction(double value) {
    final v = value.clamp(0.0, 1.0);
    _update(
      () => dockRefractionAmount = v,
      () => _prefs.setDouble('${_p}dockRefraction', v),
    );
  }

  void setDockLayout(DockLayout layout) => _update(
    () => dockLayout = layout,
    () => _prefs.setInt('${_p}dockLayout', layout.index),
  );

  void setTabletLayout(TabletLayout layout) => _update(
    () => tabletLayout = layout,
    () => _prefs.setInt('${_p}tabletLayout', layout.index),
  );

  void setBlurEffects(bool value) => _update(
    () => blurEffects = value,
    () => _prefs.setBool('${_p}blurEffects', value),
  );

  void setTopBarGlassEdge(bool value) => _update(
    () => topBarGlassEdge = value,
    () => _prefs.setBool('${_p}topBarGlassEdge', value),
  );

  void setReduceMotion(bool value) => _update(
    () => reduceMotion = value,
    () => _prefs.setBool('${_p}reduceMotion', value),
  );

  void setCornerScale(double value) {
    final v = value.clamp(0.0, 1.5);
    _update(
      () => cornerScale = v,
      () => _prefs.setDouble('${_p}cornerScale', v),
    );
  }

  void setFontScale(double value) {
    final v = value.clamp(0.85, 1.35);
    _update(() => fontScale = v, () => _prefs.setDouble('${_p}fontScale', v));
  }

  void setFontWeightDelta(int value) {
    final v = value.clamp(-2, 2);
    _update(
      () => fontWeightDelta = v,
      () => _prefs.setInt('${_p}fontWeightDelta', v),
    );
  }

  void setLineHeight(double value) {
    final v = value.clamp(1.4, 2.2);
    _update(() => lineHeight = v, () => _prefs.setDouble('${_p}lineHeight', v));
  }

  void setParagraphSpacing(double value) {
    final v = value.clamp(0.0, 24.0);
    _update(
      () => paragraphSpacing = v,
      () => _prefs.setDouble('${_p}paragraphSpacing', v),
    );
  }

  void setFirstLineIndent(bool value) => _update(
    () => firstLineIndent = value,
    () => _prefs.setBool('${_p}firstLineIndent', value),
  );

  void setBodyFont(BodyFont font) => _update(
    () => bodyFont = font,
    () => _prefs.setInt('${_p}bodyFont', font.index),
  );

  void setDialogueStyled(bool value) => _update(
    () => dialogueStyled = value,
    () => _prefs.setBool('${_p}dialogueStyled', value),
  );

  void setTypeScale(TypeCategory category, double value) {
    final v = value.clamp(0.8, 1.6);
    _update(
      () => typeScale = {...typeScale, category: v},
      () => _prefs.setString(
        '${_p}typeScale',
        jsonEncode({for (final e in typeScale.entries) e.key.name: e.value}),
      ),
    );
  }

  void setAutoSaveMs(int value) {
    final v = value.clamp(400, 5000);
    _update(() => autoSaveMs = v, () => _prefs.setInt('${_p}autoSaveMs', v));
  }

  void setAutoSaveDrafts(bool value) => _update(() {
    autoSaveDrafts = value;
    drafts.enabled = value;
  }, () => _prefs.setBool('${_p}autoSaveDrafts', value));

  void setSnapshotMinutes(int value) {
    final v = value.clamp(0, 60);
    _update(
      () => snapshotMinutes = v,
      () => _prefs.setInt('${_p}snapshotMinutes', v),
    );
  }

  void setDefaultDailyGoal(int value) {
    final v = value.clamp(100, 50000);
    _update(
      () => defaultDailyGoal = v,
      () => _prefs.setInt('${_p}defaultDailyGoal', v),
    );
  }

  void setQuickPunctBar(bool value) => _update(
    () => quickPunctBar = value,
    () => _prefs.setBool('${_p}quickPunctBar', value),
  );

  void setAutoHideBars(bool value) => _update(
    () => autoHideBars = value,
    () => _prefs.setBool('${_p}autoHideBars', value),
  );

  void setReadModeImmersive(bool value) => _update(
    () => readModeImmersive = value,
    () => _prefs.setBool('${_p}readModeImmersive', value),
  );

  void setKeepScreenOn(bool value) => _update(
    () => keepScreenOn = value,
    () => _prefs.setBool('${_p}keepScreenOn', value),
  );

  void setModelRoute(ModelRoute route) => _update(
    () => modelRoute = route,
    () => _prefs.setString('${_p}modelRoute', jsonEncode(route.toJson())),
  );

  void setTemperature(double value) {
    final v = value.clamp(0.0, 2.0);
    _update(
      () => temperature = v,
      () => _prefs.setDouble('${_p}temperature', v),
    );
  }

  void setMaxTokens(int value) {
    final v = value <= 0 ? 0 : value.clamp(256, 65536);
    _update(() => maxTokens = v, () async {
      await _prefs.setBool('${_p}explicitMaxTokens', v > 0);
      await _prefs.setInt('${_p}maxTokens', v);
    });
  }

  void setContextBudget(int value) {
    final v = value.clamp(2000, 200000);
    _update(
      () => contextBudget = v,
      () => _prefs.setInt('${_p}contextBudget', v),
    );
  }

  void setLoreScanWindow(int value) {
    final v = value.clamp(400, 8000);
    _update(
      () => loreScanWindow = v,
      () => _prefs.setInt('${_p}loreScanWindow', v),
    );
  }

  void setAnchorChars(int value) {
    final v = value.clamp(0, 4000);
    _update(() => anchorChars = v, () => _prefs.setInt('${_p}anchorChars', v));
  }

  void setAutoSummary(bool value) => _update(
    () => autoSummary = value,
    () => _prefs.setBool('${_p}autoSummary', value),
  );

  void setThinkingLevel(ThinkingLevel value) => _update(
    () => thinkingLevel = value,
    () => _prefs.setString('${_p}thinkingLevel', value.name),
  );

  void setAiNonStreaming(bool value) => _update(
    () => aiNonStreaming = value,
    () => _prefs.setBool('${_p}aiNonStreaming', value),
  );

  void setAiAutoContinue(bool value) => _update(
    () => aiAutoContinue = value,
    () => _prefs.setBool('${_p}aiAutoContinue', value),
  );

  void setAutoSummaryBeforeWrite(bool value) => _update(
    () => autoSummaryBeforeWrite = value,
    () => _prefs.setBool('${_p}autoSummaryBeforeWrite', value),
  );

  void setUseTailAnchor(bool value) => _update(
    () => useTailAnchor = value,
    () => _prefs.setBool('${_p}useTailAnchor', value),
  );

  void setTailAnchorParagraphs(int value) {
    final v = value.clamp(1, 20);
    _update(
      () => tailAnchorParagraphs = v,
      () => _prefs.setInt('${_p}tailAnchorParagraphs', v),
    );
  }

  void setManualRevision(int value) => _update(
    () => manualRevision = value,
    () => _prefs.setInt('${_p}manualRevision', value),
  );

  void setWritingSystemPrompt(String value) => _update(
    () => writingSystemPrompt = value,
    () => _prefs.setString('${_p}writingSystemPrompt', value),
  );

  void setWebdav({
    required String url,
    required String user,
    required String password,
  }) => _update(
    () {
      webdavUrl = url;
      webdavUser = user;
      webdavPassword = password;
    },
    () async {
      await _prefs.setString('${_p}webdavUrl', url);
      await _prefs.setString('${_p}webdavUser', user);
      await _prefs.setString('${_p}webdavPassword', password);
    },
  );

  void markBackupNow(int at) => _update(
    () => lastBackupAt = at,
    () => _prefs.setInt('${_p}lastBackupAt', at),
  );

  void setTavernPresetId(String id) => _update(
    () => tavernPresetId = id,
    () => _prefs.setString('${_p}tavernPresetId', id),
  );

  void setTavernPersonaId(String id) => _update(
    () => tavernPersonaId = id,
    () => _prefs.setString('${_p}tavernPersonaId', id),
  );

  void setTavernGlobalVar(String key, String value) {
    final next = Map<String, String>.of(tavernGlobalVars)..[key] = value;
    _update(
      () => tavernGlobalVars = next,
      () => _prefs.setString('${_p}tavernGlobalVars', jsonEncode(next)),
    );
  }

  void setTavernGlobalVars(Map<String, String> vars) {
    final next = Map<String, String>.of(vars);
    _update(
      () => tavernGlobalVars = next,
      () => _prefs.setString('${_p}tavernGlobalVars', jsonEncode(next)),
    );
  }

  void setTavernBgDim(double value) {
    final v = value.clamp(0.0, 0.85);
    _update(
      () => tavernBgDim = v,
      () => _prefs.setDouble('${_p}tavernBgDim', v),
    );
  }

  void setTavernBgBlur(double value) {
    final v = value.clamp(0.0, 24.0);
    _update(
      () => tavernBgBlur = v,
      () => _prefs.setDouble('${_p}tavernBgBlur', v),
    );
  }

  void setTavernDefaultBgPath(String path) => _update(
    () => tavernDefaultBgPath = path,
    () => _prefs.setString('${_p}tavernDefaultBgPath', path),
  );

  void setTavernAutoSummaryEvery(int value) {
    final v = value.clamp(0, 100);
    _update(
      () => tavernAutoSummaryEvery = v,
      () => _prefs.setInt('${_p}tavernAutoSummaryEvery', v),
    );
  }

  void setTavernShowQuickReplies(bool value) => _update(
    () => tavernShowQuickReplies = value,
    () => _prefs.setBool('${_p}tavernShowQuickReplies', value),
  );

  void _update(VoidCallback assign, Future<void> Function() persist) {
    assign();
    notifyListeners();
    persist();
  }
}
