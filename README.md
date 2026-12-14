# Fotext

长篇 AI 写作与阅读客户端。Android 手机 / 平板双端，液态玻璃（`prism_ui`）设计语言，
所有书稿与 API 凭据 100% 存在本机。

项目主页：<https://github.com/ashshay/Fotext>（源码、Issue 与 Releases 更新日志）

> Frosted + Focus + Text。它与 `TiebaFrosted` 共用同一套 UI 底座
> （`packages/prism_ui`、`packages/dynamic_color` 内联），但没有一条网络请求
> 会把你的稿子发到任何「我们的服务器」——只有你自己填的模型服务商。

## 现在能做什么

### 书架与数据

- 新建作品、渐变封面网格 / 列表两种视图、置顶、重命名、删除
- 今日码字打卡（`今日 +1,200 字 / 目标 2,000`）与进度条
- SQLite v2 存储：`books / volumes / chapters / snapshots / lore_cards /
  annotations / sparks / prompt_cards / providers / writing_days`，外加完整
  SillyTavern 酒馆表群（`st_characters / st_personas / st_lorebooks /
  st_lore_entries / st_presets / st_regex_scripts / st_groups / st_chats /
  st_messages / st_quick_replies`）
- 全书检索走 FTS5 trigram，设备 SQLite 太老时自动退回 `LIKE`
- 从 TXT / Markdown 分章导入（识别 `第X章`、`第X回`、`# 标题`、`Chapter N`）
- 分章 Markdown / 合集 TXT 导出，全量 ZIP v2 备份与恢复（含酒馆数据与图片资产，兼容 v1 备份）

### 作品工作台

- 作品 → 分卷 → 章节三级结构，新建分卷 / 章节、重命名、定稿标记、删除
- 概览卡：字数、卷数、章数、日更目标

### 写作现场（文本态 ⇄ 阅读态）

- **文本态**：中文稿纸、快捷标点顶托栏（成对引号 / 破折号 / 省略号 / 段首缩进规整 /
  撤销 / 重做）、防抖自动落盘、定时历史快照、右下角字数胶囊（含本次净增）
- **阅读态**：锁定软键盘、沉浸式隐藏顶底栏、跨章连读（滚到底自动接下一章）、
  长按任意段落呼出玻璃浮层：在此处编辑 / 记一枚伏笔 / 标记待改 / AI 润色此段
- 两态共享同一段落锚点：切回写作时光标精确落在刚才读的那一段末尾
- 伏笔与待改标签在阅读态直接挂在段落下方，也能在右栏汇总成清单

### AI 协作

- 三种底层流式协议原生实现：OpenAI SSE / Anthropic Messages SSE / Gemini stream
- **24 家**开箱即用服务商预设（OpenAI、Claude、Gemini、xAI、Mistral、DeepSeek、
  通义、豆包、Kimi、GLM、MiniMax、阶跃、混元、千帆、零一、百川、硅基流动、
  OpenRouter、Groq、Together、**Command Code**、**OpenCode Zen**、Ollama、LM Studio）
  - Command Code：一个 Bearer key 直连 Anthropic / OpenAI / Gemini / DeepSeek /
    Kimi / GLM / MiniMax / Qwen，按 API 原价计费；OpenAI 路由在 `/provider/v1`，要
    Anthropic 原生格式就把 Base URL 改成 `https://api.commandcode.ai/provider`。
    型号带组织前缀（`moonshotai/Kimi-K3`、`zai-org/GLM-5.4`）
  - OpenCode Zen：`https://opencode.ai/zen/v1`，OpenAI 兼容，适配器会自动补
    `x-opencode-session`（缺了会被判 `MissingSessionID`）
- 四路任务分工：正文续写 / 剧情推演 / 后台摘要 / 酒馆角色扮演各挑一个 `providerId::model`；
  只列**真能用**的（没填 Key 的云端服务商不进列表）
- 支持 SillyTavern 完整采样参数（`top_p / top_k / min_p / frequency_penalty /
  presence_penalty / repetition_penalty / stop / seed / reasoning_effort /
  Gemini safetySettings`）、Assistant Prefill、Prompt 后处理（Merge / Semi-Strict /
  Strict / Single-User）与多断点提示缓存
- **写作页直接切模型**：标点栏上那个模型胶囊就是当前正文模型，点一下弹出全量清单，
  长名字自动压成短名（`deepseek/deepseek-v4.1-flash` → `deepseek-v4.1-flash`），
  切完下一次生成就生效，不用退出这一页
- Anthropic `cache_control` 断点、Gemini `thinkingConfig`、DeepSeek 缓存命中 token
  都能透出来；首字延迟与吐字速度可测
- **模型思考强度**：设置 → AI 服务商与模型（或系统提示词页）可选
  自动 / 关闭 / 低 / 中 / 高。三家协议自动换算成原生参数：OpenAI 兼容渠道走
  `reasoning_effort`（OpenRouter、通义、智谱、Kimi、火山另按各家参数名），
  Claude 走 thinking budget，Gemini 走 `thinkingConfig`（Gemini 3 用 `thinkingLevel`）。
  「自动」不改变原有行为并尊重酒馆预设的 `reasoning_effort`，显式档位优先；
  支持关闭的模型才真正关闭，强制思考的模型退到最低档
- 划词后点底部 AI 键 → 指令舱：润色 / 扩写 / 精简 / 润色对白 / 顺接续写 /
  卡文给 3 个走向 / 整章审稿 / 提炼摘要
- **纯 AI 模式（按梗概写全章）**：给三五行梗概，AI 从零写完整章（1500–3000 字）。
  梗概会存进「本章细纲」下次还能用；生成时不把现有正文当焦点（否则它会去改写旧稿
  而不是重写），采纳时先自动拍一张「AI 整章替换前」快照，点错了能从时光机翻回来
- 生成结果以**内联 Diff 审阅卡**排在稿纸末尾：字词级增删高亮 +
  采纳替换 / 插入后方 / 换一版 / 放弃，永不直接覆盖原稿
- 推理模型的思维链折叠块

### 模型清单：拉取 + 勾选

配置页每家都有「从 `/models` 拉取」。拉回来的是**候选**，随后弹一个带搜索框的
复选框列表：勾中的才进「使用列表」（`ProviderConfig.models`），确认即落库。

这样一百多个型号不会全涌进三路分工的选择器。Command Code 与 OpenCode Zen 的
`/models` 都是公开可读的——**没填 Key 也能先看清单**。

### 世界观与人物

每本书自带两本设定书（在作品页概览卡下方）：

- **世界观**：时代背景 / 地理与场景 / 规则与力量体系 / 势力与人物关系 / 禁忌与规矩，
  外加文风基调与叙事视角。存在 `Book.worldNote` 里（固定小标题分段），
  每一轮生成都整段发给模型
- **人物**：每张卡有名字、一句话人设、关键词（正文提到就自动挂载）、
  身份 / 外貌 / 性格与口癖 / 目标与软肋 / 关系五格。列表里会标「登场 N 章」或
  「还没登场」，一眼看出哪张卡还没用上

### 长篇记忆链

- 五层上下文拼装：作品总设定 → 关键词触发的设定卡 → 滚动剧情摘要 →
  上一章末尾衔接锚点 → 当前写作焦点（细纲 + 光标前后正文 + 选中段）
- 预算裁剪：超预算时按「最远摘要 → 锚点 → 非常驻卡」的顺序逐块丢弃，
  第 1 层与第 5 层永不裁剪
- 上下文胶囊：点开能看到这次到底喂了什么、每块多少 token

### 酒馆模式（SillyTavern 开源生态原生实现）

主壳第二格（`书架 / 酒馆 / 工坊 / 我的`），100% 纯 Flutter + `prism_ui` 渲染，零 WebView、零 Node.js 后端：

- **角色卡兼容（V1 / V2 / V3 / CHARX）**：纯 Dart 读写 PNG `ccv3` / `chara` 文本块与 `.charx` 压缩包，导入自动解出头像、多开场白、嵌入式世界书、角色专属正则与 V3 表情立绘；支持双块 PNG / V3 JSON 导出
- **世界书（World Info）**：蓝灯常驻、绿灯主/次关键词（`AND ANY / AND ALL / NOT ANY / NOT ALL`）、正则匹配、多轮递归扫描（防环）、触发概率、黏性/冷却/延迟、6 种注入位置（含 `@D` 深度注入）与 Token 预算裁剪；开启全局开关后同步增强长篇小说上下文
- **Prompt Manager 与预设**：导入/导出社区 Chat Completion Preset JSON，可视化启停与排序提示词块、配置 `@D` 深度注入与完整采样参数，内置 3 套中文开箱预设
- **宏引擎与 Regex 正则管道**：支持 `{{char}}` / `{{user}}` / `{{original}}` / `{{random::}}` / `{{roll:1d20}}` / `{{setvar}}` / `{{getvar}}` 等核心宏，以及 `markdownOnly` / `promptOnly` / 落盘三种作用域正则与深度过滤
- **完整酒馆聊天体验**：流式回复、`<think>` 折叠、纯 Flutter Markdown/对白高亮/`<details>` 折叠/原生 `<status>` 状态卡片、**Swipes 多候选左右切换**、Continue 续写、Impersonate 代写、任意楼层分叉新分支、多人设、作者注释（Author's Note）、长对话滚动摘要、快捷回复条、基础斜杠指令（`/sys` `/roll` `/note` `/setvar` 等）、自定义毛玻璃背景、`.jsonl` 存档导入导出与多角色群聊剧场（4 种调度策略）
- **双核打通**：小说人物卡一键「去酒馆试戏」，酒馆角色卡一键收录为小说人物卡，酒馆对话一键整理或 AI 按作品文风改写为小说章节

### 双端形态

- 手机：悬浮液态玻璃胶囊底栏 + 单栏，四面板（AI 共创 / 细纲记忆 / 设定集 /
  快照批注）从底部弹层叫出
- 平板：可折叠侧栏 + `TwoPaneScaffold` 双栏；写作现场左稿纸右面板，可拖拽宽窄
- 设置 → 外观 → 平板模式三态：跟随屏幕 / 总是平板 / 总是手机
- 主题强调色支持跟随系统壁纸（Android 12+ Monet），也可选默认蓝 / 海蓝 / 翠绿 /
  琥珀 / 玫红 / 紫罗兰；回到前台会重新取色，取不到系统色时回退默认蓝
- **检查更新**：冷启动每 12 小时最多自动查询一次 GitHub Releases，也可在
  「我的 → 检查更新」手动查询；有新版时展示 Release 说明并跳转 APK / Release 下载。
  「我的 → GitHub 项目主页」用系统浏览器打开本仓库

## 目录

```text
Fotext/
├── packages/{prism_ui,dynamic_color}   # 与 TiebaFrosted 同源的 UI 底座
├── lib/
│   ├── main.dart                       # 入口：SharedPreferences + SQLite + ProviderVault
│   ├── core/
│   │   ├── llm/                        # 三协议适配器、24 家目录、调度门面、测速
│   │   ├── context_packer.dart         # 五层上下文与预算裁剪
│   │   ├── text_diff.dart              # 字词级 Myers diff（审阅卡驱动）
│   │   └── novel_format.dart           # 中文排版、标点配对、TXT/MD 分章导入导出
│   ├── data/                           # models / store（SQLite + 内存）/ repo /
│   │                                   # settings / provider_vault
│   └── ui/                             # theme / app_root / shell / 页面 / 组件
└── test/                               # 160 条单测（见下）
```

## 开发与验收

```powershell
cd D:\coding\Fotext
flutter analyze --no-fatal-infos         # 零 error / 零 warning
flutter test                            # 160 条全绿
flutter build apk --debug
```

测试清单：

| 文件 | 覆盖 |
| --- | --- |
| `test/tablet_layout_test.dart` | 断点几何、**手机模式不变量 4 条**、平板双栏、三态开关、写作现场锚点、酒馆双端与纯 Flutter 渲染 |
| `test/llm_adapters_test.dart` | SSE 半行拼接、三协议解析、请求体组装（含 `cache_control` / `thinkingConfig`）、目录与门面 |
| `test/thinking_level_test.dart` | 思考强度档位换算：OpenAI 方言 / Claude budget / Gemini thinking、设置持久化与请求透传 |
| `test/ui_polish_test.dart` | 我的页计数板热力图对齐与窄屏不溢出、分段胶囊圆角一致、Monet 强调色切换 |
| `test/updater_test.dart` | GitHub Releases 解析、版本比较、更新检查节流与错误处理 |
| `test/context_packer_test.dart` | token 估算、关键词命中、五层齐全、预算裁剪顺序、开关与越界 |
| `test/text_diff_test.dart` | 中文 diff、还原两侧文本、合并、超长退化 |
| `test/novel_format_test.dart` | 五种分章写法、往返导出、缩进幂等、标点配对 |
| `test/st_codec_test.dart` | PNG `chara`/`ccv3` 双块、V2/V3/CHARX 角色卡、世界书、预设、正则、`.jsonl` 往返编解码 |
| `test/st_engines_test.dart` | 宏引擎、World Info（递归/逻辑门/黏性）、Prompt Manager、Regex 深度过滤、斜杠指令、群聊调度、端到端聊天流 |

### 设备测试注意

按 `D:\coding\AGENTS.md`：

- **不要**用 `adb shell wm size / wm density` 改模拟器分辨率或 DPI
- 需要别的屏幕形态只用模拟器自带旋转，或应用内「设置 → 外观 → 平板模式」
- 平板形态一律靠 `flutter test test\tablet_layout_test.dart` 断言，不用改分辨率的办法「造」出来
- 雷电这类旧驱动在 Impeller 下会 `glGetError`（字形不上屏），所以 `debug` 走 Skia、
  `release` 走 Impeller；见 `android/app/build.gradle.kts` 的 `enableImpeller`

## 还没做

- WebDAV 增量同步（数据层已留接口，UI 里是明确提示而不是假开关）
- 平板右栏的「AI 自由问答」多轮对话（当前面板能列历史与展示结果，输入框给的是引导提示）
- 一致性「查吃书」的整书比对报告（上下文拼装与设定卡命中已就绪）
