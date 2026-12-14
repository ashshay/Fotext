import 'provider_models.dart';

/// 一条开箱即用的渠道预设：配置页拿它生成可编辑的 [ProviderConfig]。
class ProviderPreset {
  const ProviderPreset({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    required this.group,
    this.models = const [],
    this.defaultHeaders = const {},
    this.hint = '',
    this.needsKey = true,
  });

  final String id;
  final String name;
  final String hint;
  final LlmProtocol protocol;
  final String baseUrl;
  final ProviderGroup group;
  final List<String> models;
  final Map<String, String> defaultHeaders;
  final bool needsKey;

  /// 变成一条可编辑的 ProviderConfig（id 用 preset id，apiKey 留空）。
  ProviderConfig toConfig({int sortIndex = 0}) => ProviderConfig(
    id: id,
    name: name,
    protocol: protocol,
    baseUrl: baseUrl,
    apiKey: '',
    models: List<String>.of(models),
    headers: Map<String, String>.of(defaultHeaders),
    extraBody: const <String, Object?>{},
    group: group,
    presetId: id,
    enabled: true,
    sortIndex: sortIndex,
    updatedAt: 0,
  );
}

/// 内置渠道目录。全部走三家协议之一，用户不需要知道协议细节。
abstract final class ProviderCatalog {
  static const List<ProviderPreset> presets = <ProviderPreset>[
    // ── 国际旗舰 ────────────────────────────────────────────────
    ProviderPreset(
      id: 'openai',
      name: 'OpenAI',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.openai.com/v1',
      group: ProviderGroup.global,
      models: <String>['gpt-5.1', 'gpt-5-mini', 'gpt-4.1', 'o3'],
      hint: '官方直连，需要 OpenAI 平台签发的 sk- 密钥。',
    ),
    ProviderPreset(
      id: 'anthropic',
      name: 'Anthropic Claude',
      protocol: LlmProtocol.anthropic,
      baseUrl: 'https://api.anthropic.com',
      group: ProviderGroup.global,
      models: <String>[
        'claude-opus-4-5',
        'claude-sonnet-4-5',
        'claude-haiku-4-5',
      ],
      hint: '长文正文与设定集的首选；system 缓存能把固定设定集的费用打到一折。',
    ),
    ProviderPreset(
      id: 'gemini',
      name: 'Google Gemini',
      protocol: LlmProtocol.gemini,
      baseUrl: 'https://generativelanguage.googleapis.com',
      group: ProviderGroup.global,
      models: <String>[
        'gemini-3-pro-preview',
        'gemini-2.5-pro',
        'gemini-2.5-flash',
      ],
      hint: 'AI Studio 密钥即可，长上下文与便宜 Flash 档都好用。',
    ),
    ProviderPreset(
      id: 'xai',
      name: 'xAI Grok',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.x.ai/v1',
      group: ProviderGroup.global,
      models: <String>['grok-4', 'grok-4-fast', 'grok-3'],
      hint: 'OpenAI 兼容端点，支持流式思维链。',
    ),
    ProviderPreset(
      id: 'mistral',
      name: 'Mistral AI',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.mistral.ai/v1',
      group: ProviderGroup.global,
      models: <String>[
        'mistral-large-latest',
        'mistral-small-latest',
        'codestral-latest',
      ],
      hint: '欧洲区低延迟通道，OpenAI 兼容。',
    ),

    // ── 国内主力 ────────────────────────────────────────────────
    ProviderPreset(
      id: 'deepseek',
      name: 'DeepSeek',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.deepseek.com/v1',
      group: ProviderGroup.domestic,
      models: <String>['deepseek-chat', 'deepseek-reasoner'],
      hint: 'reasoner 的思维链从 delta.reasoning_content 回来；硬盘缓存命中会报在 usage 里。',
    ),
    ProviderPreset(
      id: 'dashscope',
      name: '阿里云百炼（通义千问）',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      group: ProviderGroup.domestic,
      models: <String>[
        'qwen3-max',
        'qwen-plus',
        'qwen3-coder-plus',
        'qwen-long',
      ],
      hint: '用「兼容模式」地址；qwen-long 适合超长设定集。',
    ),
    ProviderPreset(
      id: 'volcengine',
      name: '火山方舟（豆包）',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
      group: ProviderGroup.domestic,
      models: <String>[
        'doubao-seed-1-6-250615',
        'doubao-1-5-pro-32k-250115',
        'deepseek-r1-250528',
      ],
      hint: '模型一栏既可直接填 doubao-seed-1-6 这类模型名，也可填你自己创建的接入点 ep-xxxxxxxx。',
    ),
    ProviderPreset(
      id: 'moonshot',
      name: '月之暗面 Kimi',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.moonshot.cn/v1',
      group: ProviderGroup.domestic,
      models: <String>[
        'kimi-k2-0905-preview',
        'kimi-k2-turbo-preview',
        'moonshot-v1-128k',
      ],
      hint: '长上下文见长，128k 档适合整卷回顾。',
    ),
    ProviderPreset(
      id: 'zhipu',
      name: '智谱 GLM',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      group: ProviderGroup.domestic,
      models: <String>['glm-4.6', 'glm-4.5', 'glm-4.5-air'],
      hint: 'GLM-4.5 起思维链在 delta.reasoning_content 里。',
    ),
    ProviderPreset(
      id: 'minimax',
      name: 'MiniMax',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.minimax.chat/v1',
      group: ProviderGroup.domestic,
      models: <String>['MiniMax-M2', 'MiniMax-Text-01', 'abab6.5s-chat'],
      hint: '角色扮演与对话文风见长。',
    ),
    ProviderPreset(
      id: 'stepfun',
      name: '阶跃星辰 StepFun',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.stepfun.com/v1',
      group: ProviderGroup.domestic,
      models: <String>['step-3', 'step-2-16k', 'step-1v-8k'],
      hint: 'step-3 是当前主力，支持思维链。',
    ),
    ProviderPreset(
      id: 'hunyuan',
      name: '腾讯混元',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.hunyuan.cloud.tencent.com/v1',
      group: ProviderGroup.domestic,
      models: <String>[
        'hunyuan-turbos-latest',
        'hunyuan-t1-latest',
        'hunyuan-large',
      ],
      hint: '腾讯云控制台拿密钥，OpenAI 兼容端点。',
    ),
    ProviderPreset(
      id: 'qianfan',
      name: '百度千帆（文心）',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://qianfan.baidubce.com/v2',
      group: ProviderGroup.domestic,
      models: <String>[
        'ernie-4.5-turbo-128k',
        'ernie-4.5-8k-preview',
        'deepseek-v3',
      ],
      hint: 'v2 接口原生 OpenAI 兼容，直接填千帆的 API Key。',
    ),
    ProviderPreset(
      id: 'yi',
      name: '零一万物 Yi',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.lingyiwanwu.com/v1',
      group: ProviderGroup.domestic,
      models: <String>['yi-lightning', 'yi-large', 'yi-medium'],
      hint: 'yi-lightning 延迟低，适合边写边补。',
    ),
    ProviderPreset(
      id: 'baichuan',
      name: '百川智能',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.baichuan-ai.com/v1',
      group: ProviderGroup.domestic,
      models: <String>['Baichuan4-Air', 'Baichuan4'],
      hint: '中文长文续写的老牌选手。',
    ),

    // ── 聚合路由 ────────────────────────────────────────────────
    ProviderPreset(
      id: 'siliconflow',
      name: 'SiliconFlow 硅基流动',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.siliconflow.cn/v1',
      group: ProviderGroup.aggregator,
      models: <String>[
        'deepseek-ai/DeepSeek-V3',
        'Qwen/Qwen3-235B-A22B-Instruct-2507',
        'moonshotai/Kimi-K2-Instruct',
      ],
      hint: '一个 key 打通国内外开源模型，模型名带组织前缀。',
    ),
    ProviderPreset(
      id: 'openrouter',
      name: 'OpenRouter',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://openrouter.ai/api/v1',
      group: ProviderGroup.aggregator,
      models: <String>[
        'openai/gpt-5.1',
        'anthropic/claude-sonnet-4.5',
        'google/gemini-3-pro-preview',
        'deepseek/deepseek-chat',
      ],
      defaultHeaders: <String, String>{
        'HTTP-Referer': 'https://fotext.app',
        'X-Title': 'Fotext',
      },
      hint: '模型名形如 vendor/model；HTTP-Referer 与 X-Title 用来做来源统计。',
    ),
    ProviderPreset(
      id: 'groq',
      name: 'Groq',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.groq.com/openai/v1',
      group: ProviderGroup.aggregator,
      models: <String>[
        'llama-3.3-70b-versatile',
        'openai/gpt-oss-120b',
        'moonshotai/kimi-k2-instruct',
      ],
      hint: '速度极快，适合大纲与逐段打磨。',
    ),
    ProviderPreset(
      id: 'together',
      name: 'Together AI',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.together.xyz/v1',
      group: ProviderGroup.aggregator,
      models: <String>[
        'deepseek-ai/DeepSeek-V3',
        'meta-llama/Llama-3.3-70B-Instruct-Turbo',
        'Qwen/Qwen2.5-72B-Instruct-Turbo',
      ],
      hint: '开源模型托管，按 token 计价。',
    ),
    ProviderPreset(
      id: 'commandcode',
      name: 'Command Code',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://api.commandcode.ai/provider/v1',
      group: ProviderGroup.aggregator,
      // 这些是实拉 /provider/v1/models 得到的真实型号；这家迭代很快，
      // 配置页点一次「从 /models 拉取」就能换成当下全量清单。
      models: <String>[
        'claude-sonnet-5',
        'claude-opus-5',
        'gpt-5.4',
        'google/gemini-3.5-flash',
        'deepseek/deepseek-v4.1-flash',
        'moonshotai/Kimi-K3',
        'zai-org/GLM-5.4',
        'Qwen/Qwen3.8-Max',
        'MiniMaxAI/MiniMax-M3',
      ],
      hint:
          'Command Code 的 Provider API：一个 Bearer key 直连 Anthropic / OpenAI / '
          'Gemini / DeepSeek / Kimi / GLM / MiniMax / Qwen，按 API 原价计费、不收加价。'
          '型号带组织前缀（如 moonshotai/Kimi-K3），上新很快——'
          '点「从 /models 拉取」就能换成最新全量清单。'
          '要换 Anthropic 原生格式，把 Base URL 改成 https://api.commandcode.ai/provider。',
    ),
    ProviderPreset(
      id: 'opencode',
      name: 'OpenCode Zen',
      protocol: LlmProtocol.openai,
      baseUrl: 'https://opencode.ai/zen/v1',
      group: ProviderGroup.aggregator,
      models: <String>[
        'claude-fable-5',
        'claude-sonnet-5',
        'gpt-5.4',
        'big-pickle',
        'amazon-ergo-1.0',
      ],
      hint:
          'OpenCode 官方模型网关，OpenAI 兼容，一个 key 用十几家的旗舰模型；'
          '型号迭代极快，点「从 /models 拉取」拿当下全量清单。'
          '中文写作里它家的 claude-fable-5 与 big-pickle 常被拿来当长文主力。',
    ),

    // ── 本地推理 ────────────────────────────────────────────────
    ProviderPreset(
      id: 'ollama',
      name: 'Ollama',
      protocol: LlmProtocol.openai,
      baseUrl: 'http://localhost:11434/v1',
      group: ProviderGroup.local,
      models: <String>[
        'qwen3:8b',
        'deepseek-r1:7b',
        'llama3.1:8b',
        'gemma3:4b',
      ],
      needsKey: false,
      hint: '本机 11434 端口，key 随手填也行（Ollama 不校验）；模型名写 `ollama list` 里的名字。',
    ),
    ProviderPreset(
      id: 'lmstudio',
      name: 'LM Studio',
      protocol: LlmProtocol.openai,
      baseUrl: 'http://localhost:1234/v1',
      group: ProviderGroup.local,
      models: <String>['qwen2.5-7b-instruct', 'deepseek-r1-distill-qwen-7b'],
      needsKey: false,
      hint: 'LM Studio 里打开 Local Server（默认 1234），模型列表可直接 GET /models 拉到。',
    ),
  ];

  static ProviderPreset? byId(String id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  static List<ProviderPreset> ofGroup(ProviderGroup group) =>
      presets.where((preset) => preset.group == group).toList(growable: false);
}

/// 把目录里还没落地成配置的预设补进配置表（首次启动 / 新增渠道时调用）。
///
/// 幂等：已有的配置（按 id 或 presetId 认）一律跳过，连调两次不会重复。
List<ProviderConfig> seedProviders(
  List<ProviderConfig> existing, {
  int fromSortIndex = 0,
}) {
  final result = List<ProviderConfig>.of(existing);
  final knownIds = <String>{for (final provider in existing) provider.id};
  final knownPresets = <String>{
    for (final provider in existing)
      if (provider.presetId.isNotEmpty) provider.presetId,
  };

  var sortIndex = fromSortIndex;
  for (final preset in ProviderCatalog.presets) {
    if (knownIds.contains(preset.id) || knownPresets.contains(preset.id)) {
      continue;
    }
    result.add(preset.toConfig(sortIndex: sortIndex));
    knownIds.add(preset.id);
    sortIndex++;
  }
  return result;
}
