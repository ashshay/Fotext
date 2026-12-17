<div align="center">

# Fotext

**纯本地、双端形态的长篇 AI 写作与 SillyTavern 酒馆客户端**

Android 手机 / 平板双端 · 液态玻璃（`prism_ui`）设计语言 · 100% 本地存储书稿与 API 凭据

[![Release](https://img.shields.io/github/v/release/ashshay/Fotext?style=flat-square&label=Release)](https://github.com/ashshay/Fotext/releases/latest)
[![Platform](https://img.shields.io/badge/Platform-Android%20(Phone%20%2F%20Tablet)-6C5CE7?style=flat-square)](#双端形态与外观)
[![Flutter](https://img.shields.io/badge/Flutter-100%25%20Native%20UI-02569B?style=flat-square)](#目录结构)
[![Tests](https://img.shields.io/badge/Tests-190%20Passed-2EA043?style=flat-square)](#开发与测试)

[下载最新 APK](https://github.com/ashshay/Fotext/releases/latest) · [提交反馈](https://github.com/ashshay/Fotext/issues)

</div>

> **Frosted + Focus + Text**。所有书稿、设定、对话记录与 API Key 均 100% 存储在设备本地（SQLite + SharedPreferences），没有任何后端服务器——只有你主动发起 AI 请求时，才会直连你填写的模型服务商。
>
> 首次安装打开即可在书架看到内置的 **《Fotext · 使用说明书》**（随时可在「我的 → 使用说明书」重新打开或重建），支持边看边向 AI 提问软件用法。

---

## 界面一览

### 书架、工作台与批量整理

| 书架首页与今日码字打卡 | 作品工作台与章节梗概 | 章节批量管理与排序 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/bookshelf.png" width="240" alt="书架首页" /> | <img src="docs/screenshots/book_studio.png" width="240" alt="作品工作台" /> | <img src="docs/screenshots/batch_manage.png" width="240" alt="章节批量管理" /> |

### 写作现场、跟书 AI 共创与全书搜索

| 写作现场与快捷模型切换 | 跟书走的侧边多轮 AI 共创 | 全书关键词搜索 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/editor.png" width="240" alt="写作现场" /> | <img src="docs/screenshots/co_chat.png" width="240" alt="侧边 AI 共创对话" /> | <img src="docs/screenshots/book_search.png" width="240" alt="全书搜索" /> |

### 8 路模型分选、酒馆剧场与码字统计

| 8 路模型分选与稳定性设置 | 原生酒馆角色库 | 码字热力图与设置 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/model_routing.png" width="240" alt="8路模型分选" /> | <img src="docs/screenshots/tavern.png" width="240" alt="酒馆模式" /> | <img src="docs/screenshots/mine.png" width="240" alt="我的与热力图" /> |

---

## 核心特性

### 1. 长篇创作与书稿管理

- **书架与作品结构**：支持「作品 → 分卷 → 章节」三级结构、渐变封面网格/列表切换、置顶、日更目标打卡（`今日字数 / 目标`）与写作热力图。
- **分卷与章节批量管理**：
  - 删除分卷时可选择把章节安全移至其他分卷。
  - 批量管理模式支持多选、全选、上下调序、批量移卷、批量合并（合并前自动留快照）、一键重排序号（保留副标题）与批量删除。
- **全书检索与章内查找替换**：全书搜索走 SQLite FTS5 trigram（老设备自动退回 `LIKE`）并可点击直达章节位置；编辑器内置查找替换栏，支持上下跳转、命中计数、单处替换与全部替换。
- **导入与多格式导出**：
  - 从 TXT / Markdown 智能分章导入（识别 `第X章`、`第X回`、`# 标题`、`Chapter N`）。
  - 支持导出整本 TXT、Markdown、分卷打包 TXT/Markdown ZIP、一键复制全文，以及全量 ZIP v2 数据备份与恢复（兼容 v1）。

### 2. 写作现场（文本态 ⇄ 阅读态）

- **文本态**：中文稿纸排版、快捷标点顶托栏（成对引号 / 破折号 / 省略号 / 首行缩进规整 / 撤销 / 重做）、**全局文本框自动保存与恢复**（含写作要求、设定编辑等输入框，搜索框与 API Key 除外）、定时历史快照。
- **阅读态**：锁定软键盘、沉浸式隐藏顶底栏、跨章连读，长按段落可直接「在此处编辑 / 记一枚伏笔 / 标记待改 / AI 润色此段」。两态共享同一段落锚点。
- **内联 Diff 审阅卡**：所有 AI 改写、扩写、润色与整章生成均以字词级 Myers diff 审阅卡呈现，支持「采纳替换 / 插入后方 / 换一版 / 继续补完 / 放弃」，整章替换前自动拍照存快照，永不盲目覆盖原稿。

### 3. 跟书走的侧边 AI 共创对话

- 每本书拥有持久化多轮共创对话（SQLite v4），按章节自动分组折叠（过往章节默认收起、当前章默认展开）。
- 仅将当前生效候选（Swipe）带入后续上下文，不会因重试或废弃候选膨胀 Token；支持重新生成（失败保留旧候选）、编辑重发（自动截断后续楼层）、一键「写入正文」（非空先确认并拍快照 + 自动缩进）、一键「写入梗概」与「下一章 →」。

### 4. 8 路模型分选、思考强度与生成稳定性

- **三协议原生流式**：OpenAI SSE / Anthropic Messages SSE / Gemini stream，内置 **24 家**服务商预设（OpenAI、Claude、Gemini、xAI、DeepSeek、通义、豆包、Kimi、GLM、MiniMax、硅基流动、OpenRouter、Command Code、OpenCode Zen、Ollama、LM Studio 等），支持 `/models` 拉取并勾选启用清单与测速（TTFT + tok/s）。
- **8 路独立任务分选**：
  - `正文模型` · `润色改写模型` · `推理模型` · `共创对话模型` · `章节梗概模型` · `章节标题模型` · `酒馆模型` · `酒馆摘要模型`
  - 留空自动沿回退链跟随，支持随时「恢复跟随」；写作页底栏、对话面板、标题/梗概弹窗、酒馆页均可**就地秒切模型与思考强度**。
- **统一思考强度档位**：支持「自动 / 关闭 / 低 / 中 / 高」，自动换算为 OpenAI 方言（`reasoning_effort` / `enable_thinking` / `thinking`）、Claude thinking budget 与 Gemini `thinkingConfig`。
- **流式稳定性与抗截断**：
  - **0.5 秒本地检查点**：生成过程每约 0.5 秒本地落盘，断流、手动停止、超时或杀进程后重进，无需重调大模型即可直接恢复已生成片段。
  - **3 分钟无有效输出空闲超时**：仅在收到非空正文或思维链时刷新计时，纯保活心跳不续命，超时自动中止并保留已生成内容。
  - **非流式接收 & 自动抗截断续写**：可按需开启非流式 JSON 请求（适配不稳定中转）以及达长度上限/异常断流后自动无缝续写（最多 2 轮）。
- **三级提交日志与缓存命中率**：在审阅卡、共创气泡与酒馆检视面板展示 `缓存 XX%` 与可折叠「提交日志」（1. 预设与系统提示词 / 2. 上下文明细 / 3. 本轮提交提示词）。
- **长篇记忆链与写前静默梗概**：五层上下文按预算裁剪（作品总设定 → 关键词命中设定卡 → 滚动梗概 → 尾部衔接锚点 → 当前写作焦点）；支持开启「尾部衔接锚点放入当轮消息」（不污染稳定系统前缀，提高 Prompt Cache 命中率）与「写前静默生成本章梗概」（失败弹出重试 / 使用已有继续 / 取消三选一）。

### 5. 原生酒馆模式（SillyTavern 生态）

主壳四栏之一（`书架 / 酒馆 / 工坊 / 我的`），纯 Flutter 原生渲染，零 WebView、零 Node.js 后端：

- **角色卡兼容（V1 / V2 / V3 / CHARX）**：纯 Dart 读写 PNG `ccv3` / `chara` 与 `.charx`，自动解出多开场白、嵌入式世界书、角色正则与 V3 表情立绘。
- **World Info 世界书**：蓝灯常驻、绿灯主/次关键词逻辑门、多轮递归扫描、概率/黏性/冷却/延迟、6 种注入位置（含 `@D` 深度注入）与 Token 预算裁剪；支持同步增强长篇小说。
- **Prompt Manager、宏引擎与 Regex**：导入/导出社区 Preset JSON、内置 3 套中文预设，支持 `{{char}}` / `{{user}}` / `{{roll:1d20}}` / `{{setvar}}` 等宏与作用域正则过滤。
- **完整剧场体验**：Swipes 多候选切换、Continue / Impersonate、任意楼层分叉、Author's Note、长对话记忆总结、`.jsonl` 存档导入导出、多角色群聊剧场（4 种调度策略），以及**与长篇小说双向打通**（小说角色一键去酒馆试戏，酒馆对话一键整理/AI 改写为小说章节）。

### 6. 双端形态与外观

- **手机**：悬浮液态玻璃胶囊底栏 + 单栏，四面板（AI 共创 / 细纲记忆 / 设定集 / 快照批注）从底部弹层唤出。
- **平板**：可折叠侧栏 + `TwoPaneScaffold` 双栏，写作现场左稿纸右面板可拖拽宽窄；支持在「设置 → 液态玻璃与配色 → 平板模式」手动切换「跟随屏幕 / 总是平板 / 总是手机」。
- **Monet 动态取色 & 应用内更新**：Android 12+ 支持跟随系统壁纸取色，内置多套预设强调色；支持自动/手动检查 GitHub Releases 更新。

---

## 目录结构

```text
Fotext/
├── docs/screenshots/                   # README 展示截图
├── packages/{prism_ui,dynamic_color}   # 液态玻璃 UI 底座与动态取色
├── lib/
│   ├── main.dart                       # 入口：Prefs + SQLite + ManualSeeder + ProviderVault
│   ├── core/
│   │   ├── llm/                        # 三协议适配器、24 家预设、空闲超时、路由门面、测速
│   │   ├── st/                         # SillyTavern 编解码、宏引擎、世界书、正则、Preset
│   │   ├── chapter_ai_helper.dart      # 章节标题与梗概提炼助手
│   │   ├── context_packer.dart         # 五层上下文拼装与预算裁剪
│   │   ├── text_diff.dart              # 字词级 Myers diff（审阅卡驱动）
│   │   ├── novel_format.dart           # 中文排版、标点配对、TXT/MD 分章导入
│   │   └── book_export.dart            # TXT / Markdown / 分卷 ZIP 导出
│   ├── data/                           # models / store (SQLite v4 + Memory) / repo / draft_store / settings
│   └── ui/                             # controllers / theme / shell / 页面 / 组件
└── test/                               # 16 组单测与 Widget 测试（190 条全绿）
```

---

## 开发与测试

```powershell
cd Fotext
flutter analyze              # 0 error / 0 warning / 0 info
flutter test --timeout 30s   # 190 条全绿
flutter build apk --release
```

<details>
<summary>查看全部 16 组测试覆盖清单（点击展开）</summary>

| 测试文件 | 覆盖范围 |
| --- | --- |
| `test/ai_switcher_test.dart` | 8 路模型分选与回退链、各入口模型与思考强度快捷切换 |
| `test/llm_stability_test.dart` | 0.5s 本地检查点、3 分钟空闲超时、非流式 JSON 解析、自动抗截断续写 |
| `test/high_priority_features_test.dart` | 侧边共创对话、章节合并/移卷/重排序号、全书搜索、查找替换、写前静默梗概、三级提交日志 |
| `test/draft_autosave_test.dart` | 文本框自动保存、防抖落盘、应用后台刷盘与基线恢复 |
| `test/volume_delete_and_export_test.dart` | 分卷删除（含移走章节）、书籍多格式导出与 ZIP 打包 |
| `test/tablet_layout_test.dart` | 断点几何、手机模式不变量、平板双栏、三态开关、写作现场锚点 |
| `test/llm_adapters_test.dart` | SSE 半行拼接、三协议解析、请求体组装、目录与门面 |
| `test/thinking_level_test.dart` | 思考强度档位换算（OpenAI 方言 / Claude / Gemini）与持久化 |
| `test/chapter_ai_helper_test.dart` | 章节标题清洗、编号保留与梗概请求拼装 |
| `test/context_packer_test.dart` | Token 估算、关键词命中、五层上下文、预算裁剪与尾部锚点 |
| `test/text_diff_test.dart` | 中文 diff、两侧还原、合并与超长退化 |
| `test/novel_format_test.dart` | 五种分章识别、往返导出、缩进幂等与标点配对 |
| `test/st_codec_test.dart` | PNG `chara`/`ccv3`、V2/V3/CHARX 角色卡、世界书、预设、正则、`.jsonl` 往返 |
| `test/st_engines_test.dart` | 宏引擎、World Info、Prompt Manager、Regex、斜杠指令与群聊调度 |
| `test/ui_polish_test.dart` | 计数板热力图窄屏对齐、分段胶囊圆角、Monet 强调色切换 |
| `test/updater_test.dart` | GitHub Releases 解析、版本比较、更新检查节流与错误处理 |

</details>

### 设备测试说明

- 如在雷电等本地模拟器调试，请遵守仓库规则：不要用 `adb shell wm size / wm density` 修改分辨率或 DPI，需要换屏形态请使用模拟器旋转或应用内「平板模式」开关。
- 鉴于部分旧显卡驱动在 `debug` 模式下使用 Impeller 存在渲染兼容问题，项目配置为 `debug` 走 Skia、`release` 走 Impeller（见 `android/app/build.gradle.kts`）。

---

## 待推进事项

- WebDAV 增量云同步（数据层已预留接口）
- 整书级「查吃书」一致性比对报告
