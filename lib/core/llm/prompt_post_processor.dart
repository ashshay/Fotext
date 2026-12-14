import 'provider_models.dart';

/// 提示词消息后处理：把编排好的 `messages` 按目标模型/中转站要求规整。
///
/// 对齐 SillyTavern 的 Prompt Post-Processing：
/// * `none`：原样返回；
/// * `merge`：合并相邻同角色消息（保留 `cacheable` 标记）；
/// * `semiStrict`：仅保留开头连续的 `system`，对话中间的 `system` 改写为 `user` 再合并；
/// * `strict`：同 `semiStrict`，并保证首条非 `system` 消息必为 `user`；
/// * `singleUser`：把所有非 `system` 消息压平为单条 `user`。
List<LlmMessage> postProcessMessages(
  List<LlmMessage> input,
  PromptPostProcessing mode,
) {
  if (input.isEmpty || mode == PromptPostProcessing.none) return input;

  if (mode == PromptPostProcessing.singleUser) {
    final systems = <LlmMessage>[];
    final bodyParts = <String>[];
    for (final m in input) {
      if (m.role == LlmRole.system && bodyParts.isEmpty) {
        systems.add(m);
      } else if (m.content.trim().isNotEmpty) {
        bodyParts.add(m.content);
      }
    }
    return [
      ..._mergeConsecutive(systems),
      if (bodyParts.isNotEmpty)
        LlmMessage(LlmRole.user, bodyParts.join('\n\n')),
    ];
  }

  final mapped = <LlmMessage>[];
  var seenNonSystem = false;
  for (final m in input) {
    if (m.role == LlmRole.system) {
      if ((mode == PromptPostProcessing.semiStrict ||
              mode == PromptPostProcessing.strict) &&
          seenNonSystem) {
        mapped.add(
          LlmMessage(
            LlmRole.user,
            m.content,
            cacheable: m.cacheable,
            name: m.name,
          ),
        );
      } else {
        mapped.add(m);
      }
    } else {
      seenNonSystem = true;
      mapped.add(m);
    }
  }

  final merged = _mergeConsecutive(mapped);

  if (mode == PromptPostProcessing.strict) {
    final firstNonSys = merged.indexWhere((m) => m.role != LlmRole.system);
    if (firstNonSys >= 0 && merged[firstNonSys].role == LlmRole.assistant) {
      return [
        ...merged.sublist(0, firstNonSys),
        const LlmMessage(LlmRole.user, '[Start]'),
        ...merged.sublist(firstNonSys),
      ];
    }
  }
  return merged;
}

List<LlmMessage> _mergeConsecutive(List<LlmMessage> list) {
  if (list.length <= 1) return list;
  final out = <LlmMessage>[];
  for (final m in list) {
    if (out.isEmpty) {
      out.add(m);
      continue;
    }
    final prev = out.last;
    if (prev.role == m.role && prev.name == m.name) {
      // 保留前一条的 cacheable 断点：若前一条带缓存断点且当前条不带，拆开以便命中缓存。
      if (prev.cacheable && !m.cacheable) {
        out.add(m);
      } else {
        out[out.length - 1] = LlmMessage(
          prev.role,
          '${prev.content}\n\n${m.content}',
          cacheable: prev.cacheable || m.cacheable,
          name: prev.name,
        );
      }
    } else {
      out.add(m);
    }
  }
  return out;
}
