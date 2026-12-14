import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/provider_models.dart';
import 'package:fotext/core/st/png_chunk_codec.dart';
import 'package:fotext/core/st/st_codecs.dart';
import 'package:fotext/data/st_models.dart';

void main() {
  group('PngChunkCodec', () {
    test('双写 chara 与 ccv3 后可无损读出并覆盖旧同名块', () {
      final first = PngChunkCodec.writeTextChunks(
        PngChunkCodec.fallbackPng,
        const {'chara': 'OLD', 'extra': 'keep'},
      );
      final second = PngChunkCodec.writeTextChunks(
        first,
        const {'chara': 'V2_DATA', 'ccv3': 'V3_DATA'},
      );
      expect(PngChunkCodec.isPng(second), isTrue);
      final chunks = PngChunkCodec.readTextChunks(second);
      expect(chunks['chara'], 'V2_DATA');
      expect(chunks['ccv3'], 'V3_DATA');
      expect(chunks['extra'], 'keep');
    });
  });

  group('角色卡 V2 / V3 PNG 与 CHARX 编解码', () {
    test('导出 PNG（含内嵌世界书与正则）再导入完整还原所有字段', () {
      const char = StCharacter(
        id: 'c1',
        name: '沈砚',
        nickname: '小砚',
        description: '古董修复师，手指总沾着松烟墨。',
        personality: '克制冷峻，嘴硬心软',
        scenario: '深秋雨夜的旧书肆',
        firstMes: '他抬头看了{{user}}一眼：「伞放门口。」',
        alternateGreetings: ['「这么晚还来？」', '窗外雨声淅沥。'],
        groupOnlyGreetings: ['「诸位都到了。」'],
        mesExample: '<START>\n{{user}}：你好\n{{char}}：嗯。',
        systemPrompt: '{{original}}\n保持古雅克制的白描。',
        postHistoryInstructions: '严禁替{{user}}发言。',
        tags: ['古风', '悬疑'],
        creator: 'Fotext',
        creatorNotes: '测试卡',
        characterVersion: '1.2',
        favorite: true,
        talkativeness: 0.8,
      );
      const book = StLorebook(
        id: 'lb1',
        name: '旧书肆志',
        scope: StLorebookScope.character,
        scanDepth: 6,
        tokenBudget: 1500,
      );
      const entries = [
        StLoreEntry(
          id: 'e1',
          lorebookId: 'lb1',
          uid: 0,
          name: '松烟墨',
          keys: ['松烟墨', '古墨'],
          secondaryKeys: ['修复'],
          selectiveLogic: StSelectiveLogic.andAll,
          content: '沈砚祖传的修复用墨，遇雨发香。',
          position: StLorePosition.atDepth,
          depth: 2,
          insertionOrder: 120,
          sticky: 3,
        ),
      ];
      const regex = [
        StRegexScript(
          id: 'r1',
          name: '清理旧状态栏',
          scope: StRegexScope.character,
          characterId: 'c1',
          findRegex: r'/<status>[\s\S]*?<\/status>/g',
          replaceString: '',
          placement: [StRegexScript.placementAiOutput],
          promptOnly: true,
          minDepth: 1,
        ),
      ];

      final png = StCodecs.encodeCharacterPng(
        char,
        lorebook: book,
        loreEntries: entries,
        regexScripts: regex,
      );
      final chunks = PngChunkCodec.readTextChunks(png);
      expect(chunks.containsKey('chara'), isTrue);
      expect(chunks.containsKey('ccv3'), isTrue);

      final imported = StCodecs.decodeCharacterBytes(png, fileName: 'shen.png');
      expect(imported.character.name, '沈砚');
      expect(imported.character.nickname, '小砚');
      expect(imported.character.alternateGreetings, hasLength(2));
      expect(imported.character.groupOnlyGreetings, ['「诸位都到了。」']);
      expect(imported.character.tags, ['古风', '悬疑']);
      expect(imported.character.favorite, isTrue);
      expect(imported.character.talkativeness, closeTo(0.8, 0.001));
      expect(imported.lorebook?.name, '旧书肆志');
      expect(imported.loreEntries, hasLength(1));
      expect(imported.loreEntries.first.position, StLorePosition.atDepth);
      expect(imported.loreEntries.first.depth, 2);
      expect(imported.loreEntries.first.sticky, 3);
      expect(imported.loreEntries.first.selectiveLogic, StSelectiveLogic.andAll);
      expect(imported.regexScripts, hasLength(1));
      expect(imported.regexScripts.first.promptOnly, isTrue);
      expect(imported.regexScripts.first.minDepth, 1);
      expect(imported.avatarBytes, isNotNull);
    });

    test('CHARX ZIP 包解出 card.json、头像与表情立绘', () {
      final cardJson = utf8.encode(
        jsonEncode({
          'spec': 'chara_card_v3',
          'spec_version': '3.0',
          'data': {
            'name': '林雾',
            'description': '旅行向导',
            'first_mes': '出发吧。',
            'assets': [
              {
                'type': 'icon',
                'uri': 'embeded://assets/icon/main.png',
                'name': 'main',
                'ext': 'png',
              },
              {
                'type': 'emotion',
                'uri': 'embeded://assets/emotion/smile.png',
                'name': 'smile',
                'ext': 'png',
              },
            ],
          },
        }),
      );
      final archive = Archive()
        ..addFile(ArchiveFile('card.json', cardJson.length, cardJson))
        ..addFile(
          ArchiveFile(
            'assets/icon/main.png',
            PngChunkCodec.fallbackPng.length,
            PngChunkCodec.fallbackPng,
          ),
        )
        ..addFile(
          ArchiveFile(
            'assets/emotion/smile.png',
            PngChunkCodec.fallbackPng.length,
            PngChunkCodec.fallbackPng,
          ),
        );
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final imported = StCodecs.decodeCharacterBytes(
        zipBytes,
        fileName: 'linwu.charx',
      );
      expect(imported.character.name, '林雾');
      expect(imported.avatarBytes, isNotNull);
      expect(imported.expressionAssets.containsKey('smile'), isTrue);
    });
  });

  group('世界书 / 预设 / 正则 / JSONL 往返兼容', () {
    test('World Info JSON Map 与导出互认', () {
      const sample = '''
      {
        "name": "测试世界书",
        "scanDepth": 5,
        "tokenBudget": 1800,
        "entries": {
          "0": {
            "uid": 0,
            "key": ["剑", "铁剑"],
            "keysecondary": ["锻造"],
            "comment": "古剑",
            "content": "一把断剑。",
            "constant": false,
            "selective": true,
            "selectiveLogic": 0,
            "order": 90,
            "position": 4,
            "depth": 3,
            "role": 1,
            "disable": false
          }
        }
      }
      ''';
      final parsed = StCodecs.decodeLorebookJson(sample);
      expect(parsed.lorebook.name, '测试世界书');
      expect(parsed.lorebook.scanDepth, 5);
      expect(parsed.entries, hasLength(1));
      final entry = parsed.entries.first;
      expect(entry.keys, ['剑', '铁剑']);
      expect(entry.secondaryKeys, ['锻造']);
      expect(entry.position, StLorePosition.atDepth);
      expect(entry.depth, 3);
      expect(entry.role, LlmRole.user);

      final reEncoded = StCodecs.encodeLorebookJson(
        parsed.lorebook,
        parsed.entries,
      );
      final roundtrip = StCodecs.decodeLorebookMap(reEncoded);
      expect(roundtrip.entries.first.content, '一把断剑。');
      expect(roundtrip.entries.first.depth, 3);
    });

    test('Chat Completion Preset JSON 优先读 character_id 100001 顺序与采样参数', () {
      const sample = '''
      {
        "name": "社区叙事预设",
        "temperature": 1.15,
        "top_p": 0.92,
        "top_k": 40,
        "min_p": 0.05,
        "frequency_penalty": 0.2,
        "openai_max_context": 32768,
        "openai_max_tokens": 3000,
        "assistant_prefill": "好的，开始：",
        "prompt_post_processing": "semi",
        "prompts": [
          {"identifier": "main", "name": "主提示", "role": "system", "content": "扮演{{char}}"},
          {"identifier": "chatHistory", "name": "历史", "marker": true},
          {"identifier": "custom1", "name": "深度提醒", "role": "system", "content": "注意细节", "injection_position": 1, "injection_depth": 2}
        ],
        "prompt_order": [
          {"character_id": 100000, "order": [{"identifier": "main", "enabled": true}]},
          {"character_id": 100001, "order": [
            {"identifier": "main", "enabled": true},
            {"identifier": "chatHistory", "enabled": true},
            {"identifier": "custom1", "enabled": false}
          ]}
        ]
      }
      ''';
      final preset = StCodecs.decodePresetJson(sample);
      expect(preset.name, '社区叙事预设');
      expect(preset.sampling.temperature, 1.15);
      expect(preset.sampling.topP, 0.92);
      expect(preset.sampling.topK, 40);
      expect(preset.sampling.minP, 0.05);
      expect(preset.sampling.frequencyPenalty, 0.2);
      expect(preset.contextSize, 32768);
      expect(preset.maxTokens, 3000);
      expect(preset.prefill, '好的，开始：');
      expect(preset.postProcessing, PromptPostProcessing.semiStrict);
      expect(preset.promptOrder, hasLength(3));
      expect(preset.promptOrder.last.enabled, isFalse);

      final exported = jsonEncode(StCodecs.encodePresetJson(preset));
      final again = StCodecs.decodePresetJson(exported);
      expect(again.prefill, '好的，开始：');
      expect(again.promptOrder, hasLength(3));
    });

    test('JSONL 聊天存档导出与导入保留 Swipes 与隐藏标记', () {
      const chat = StChat(id: 'c1', title: '夜谈', createdAt: 1700000000000);
      const msgs = [
        StMessage(
          id: 'm1',
          chatId: 'c1',
          seq: 0,
          role: LlmRole.assistant,
          speakerName: '沈砚',
          swipes: ['开场A', '开场B'],
          swipeIndex: 1,
          reasoningSwipes: ['', '思考B'],
        ),
        StMessage(
          id: 'm2',
          chatId: 'c1',
          seq: 1,
          role: LlmRole.user,
          speakerName: '旅人',
          swipes: ['你好'],
          isHidden: true,
        ),
      ];
      final jsonl = StCodecs.encodeChatJsonl(
        chat: chat,
        messages: msgs,
        userName: '旅人',
        characterName: '沈砚',
      );
      final parsed = StCodecs.decodeChatJsonl(jsonl, chatId: 'c2');
      expect(parsed, hasLength(2));
      expect(parsed.first.swipes, ['开场A', '开场B']);
      expect(parsed.first.swipeIndex, 1);
      expect(parsed.first.activeReasoning, '思考B');
      expect(parsed.last.isHidden, isTrue);
    });
  });
}
