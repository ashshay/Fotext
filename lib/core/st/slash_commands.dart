import 'dart:math' as math;

import '../../data/st_models.dart';
import 'macro_engine.dart';

/// 解析后的一条实用斜杠命令。
sealed class SlashCommand {
  const SlashCommand();
}

class SysMessageCommand extends SlashCommand {
  const SysMessageCommand(this.text);
  final String text;
}

class ContinueCommand extends SlashCommand {
  const ContinueCommand();
}

class ImpersonateCommand extends SlashCommand {
  const ImpersonateCommand(this.hint);
  final String hint;
}

class SendAsCommand extends SlashCommand {
  const SendAsCommand(this.speaker, this.text);
  final String speaker;
  final String text;
}

class RollDiceCommand extends SlashCommand {
  const RollDiceCommand(this.spec, this.resultText);
  final String spec;
  final String resultText;
}

class SetVarCommand extends SlashCommand {
  const SetVarCommand(this.key, this.value, {this.global = false});
  final String key;
  final String value;
  final bool global;
}

class GetVarCommand extends SlashCommand {
  const GetVarCommand(this.key, {this.global = false});
  final String key;
  final bool global;
}

class AuthorsNoteCommand extends SlashCommand {
  const AuthorsNoteCommand(this.text);
  final String text;
}

class HelpCommand extends SlashCommand {
  const HelpCommand();
}

/// 实用斜杠命令解析器（不做图灵完备 STscript，只覆高频操作）。
class SlashCommandParser {
  static const String helpText =
      '可用斜杠指令：\n'
      '• /sys <旁白> — 插入一条系统/旁白楼层\n'
      '• /continue — 续写上一条回复\n'
      '• /impersonate [提示] — 让 AI 扮演你代写一条回复\n'
      '• /sendas <角色名> <台词> — 以指定角色名义发言\n'
      '• /roll 1d20 — 掷骰并插入结果\n'
      '• /setvar <键> <值> — 设置当前对话变量（/setglobalvar 设全局）\n'
      '• /getvar <键> — 查看当前对话变量\n'
      '• /note <内容> — 快速更新作者注释（留空清空）';

  static SlashCommand? parse(String raw, {math.Random? random}) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('/')) return null;
    final space = trimmed.indexOf(RegExp(r'\s'));
    final cmd = (space < 0 ? trimmed.substring(1) : trimmed.substring(1, space))
        .toLowerCase();
    final arg = space < 0 ? '' : trimmed.substring(space + 1).trim();

    switch (cmd) {
      case 'sys':
      case 'comment':
        return arg.isEmpty ? null : SysMessageCommand(arg);
      case 'continue':
      case 'cont':
        return const ContinueCommand();
      case 'impersonate':
      case 'imp':
        return ImpersonateCommand(arg);
      case 'sendas':
        final sp = arg.indexOf(RegExp(r'\s'));
        if (sp <= 0) return null;
        return SendAsCommand(
          arg.substring(0, sp).trim(),
          arg.substring(sp + 1).trim(),
        );
      case 'roll':
        final spec = arg.isEmpty ? '1d20' : arg;
        final rolled = MacroEngine.expand(
          '{{roll:$spec}}',
          MacroContext(random: random),
        );
        if (rolled.isEmpty) return null;
        return RollDiceCommand(spec, '🎲 掷骰 $spec → $rolled');
      case 'setvar':
      case 'setglobalvar':
        final sp = arg.indexOf(RegExp(r'\s'));
        if (sp <= 0) {
          return arg.isEmpty
              ? null
              : SetVarCommand(arg, '', global: cmd == 'setglobalvar');
        }
        return SetVarCommand(
          arg.substring(0, sp).trim(),
          arg.substring(sp + 1).trim(),
          global: cmd == 'setglobalvar',
        );
      case 'getvar':
      case 'getglobalvar':
        return arg.isEmpty
            ? null
            : GetVarCommand(arg, global: cmd == 'getglobalvar');
      case 'note':
      case 'an':
        return AuthorsNoteCommand(arg);
      case 'help':
      case '?':
        return const HelpCommand();
      default:
        return null;
    }
  }
}

/// 群聊下一位发言者调度器（支持 SillyTavern 四种策略）。
class GroupTurnScheduler {
  static StCharacter? pickNext({
    required StGroup group,
    required List<StCharacter> members,
    required List<StMessage> messages,
    String? forcedCharId,
    math.Random? random,
  }) {
    final active = [
      for (final id in group.activeMemberIds)
        for (final m in members)
          if (m.id == id) m,
    ];
    if (active.isEmpty) return null;

    if (forcedCharId != null && forcedCharId.isNotEmpty) {
      for (final m in active) {
        if (m.id == forcedCharId) return m;
      }
    }

    final lastSpeakerId = _lastSpeakerCharId(messages);
    final eligible = group.allowSelfResponse || active.length == 1
        ? active
        : active.where((m) => m.id != lastSpeakerId).toList(growable: false);
    final pool = eligible.isEmpty ? active : eligible;
    final rng = random ?? math.Random();

    switch (group.strategy) {
      case StGroupStrategy.manual:
        return pool.first;

      case StGroupStrategy.list:
        if (lastSpeakerId.isEmpty) return active.first;
        final idx = active.indexWhere((m) => m.id == lastSpeakerId);
        return active[(idx + 1) % active.length];

      case StGroupStrategy.pooled:
        final totalWeight = pool.fold<double>(
          0,
          (sum, m) => sum + (m.talkativeness <= 0 ? 0.05 : m.talkativeness),
        );
        var ticket = rng.nextDouble() * totalWeight;
        for (final m in pool) {
          ticket -= m.talkativeness <= 0 ? 0.05 : m.talkativeness;
          if (ticket <= 0) return m;
        }
        return pool.last;

      case StGroupStrategy.natural:
        final lastText = messages.isEmpty
            ? ''
            : messages.last.activeText.toLowerCase();
        if (lastText.isNotEmpty) {
          // 谁在最近一条消息里最晚被提到，优先接话。
          StCharacter? mentioned;
          var bestPos = -1;
          for (final m in pool) {
            final names = {
              m.name.trim().toLowerCase(),
              if (m.nickname.trim().isNotEmpty) m.nickname.trim().toLowerCase(),
            };
            for (final n in names) {
              if (n.isEmpty) continue;
              final pos = lastText.lastIndexOf(n);
              if (pos > bestPos) {
                bestPos = pos;
                mentioned = m;
              }
            }
          }
          if (mentioned != null) return mentioned;
        }
        // 无人被点名时按 talkativeness 加权随机。
        final totalWeight = pool.fold<double>(
          0,
          (sum, m) => sum + (m.talkativeness <= 0 ? 0.05 : m.talkativeness),
        );
        var ticket = rng.nextDouble() * totalWeight;
        for (final m in pool) {
          ticket -= m.talkativeness <= 0 ? 0.05 : m.talkativeness;
          if (ticket <= 0) return m;
        }
        return pool.first;
    }
  }

  static String _lastSpeakerCharId(List<StMessage> messages) {
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].speakerCharId.isNotEmpty) {
        return messages[i].speakerCharId;
      }
    }
    return '';
  }
}
