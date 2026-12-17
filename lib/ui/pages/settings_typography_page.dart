import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../theme.dart';
import '../widgets/common.dart';

const _previewText =
    '雨停在子夜。檐角的水还在滴，一滴一滴落在青石上，把整条巷子的声音都钉住了。\n'
    '「你等了多久？」她把伞收起来，抖了两下。\n'
    '他没有答，只是把手里那盏灯往前递了递——灯芯已经烧短了。';

/// 稿纸与排版：长篇专属的字号、行高、段距、首行缩进与衬线体。
class SettingsTypographyPage extends StatelessWidget {
  const SettingsTypographyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();

    return FrostedPage(
      title: '稿纸与排版',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        children: [
          const FrostedSectionTitle('实时预览'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: FrostedCard(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Text(
                _previewText,
                style: _previewStyle(context, settings),
              ),
            ),
          ),
          const FrostedSectionTitle('字号与字重'),
          FrostedSettingsGroup(
            children: [
              _Slider(
                title: '字号缩放',
                value: settings.fontScale,
                min: 0.85,
                max: 1.35,
                hint: '${(settings.fontScale * 100).round()}%',
                divisions: 20,
                onChanged: settings.setFontScale,
              ),
              _Slider(
                title: '字重偏移',
                value: settings.fontWeightDelta.toDouble(),
                min: -2,
                max: 2,
                hint: switch (settings.fontWeightDelta) {
                  0 => '默认',
                  > 0 => '+${settings.fontWeightDelta}',
                  _ => '${settings.fontWeightDelta}',
                },
                divisions: 4,
                onChanged: (v) => settings.setFontWeightDelta(v.round()),
              ),
            ],
          ),
          const FrostedSectionTitle('段落'),
          FrostedSettingsGroup(
            children: [
              _Slider(
                title: '行高',
                value: settings.lineHeight,
                min: 1.4,
                max: 2.2,
                hint: '${settings.lineHeight.toStringAsFixed(2)}×',
                divisions: 16,
                onChanged: settings.setLineHeight,
              ),
              _Slider(
                title: '段间距',
                value: settings.paragraphSpacing,
                min: 0,
                max: 24,
                hint: '${settings.paragraphSpacing.round()} dp',
                divisions: 24,
                onChanged: settings.setParagraphSpacing,
              ),
              FrostedListRow(
                title: const Text('段首缩进两格'),
                subtitle: const Text('中文稿纸的规矩；关掉就是网文常见的空行分段'),
                trailing: Switch(
                  value: settings.firstLineIndent,
                  onChanged: settings.setFirstLineIndent,
                ),
              ),
              FrostedListRow(
                title: const Text('正文衬线体'),
                subtitle: Text(
                  settings.bodyFont == BodyFont.serif
                      ? '宋 / 楷一类衬线，长篇读起来更像书'
                      : '无衬线，界面与正文同一套字形',
                ),
                trailing: Switch(
                  value: settings.bodyFont == BodyFont.serif,
                  onChanged: (v) =>
                      settings.setBodyFont(v ? BodyFont.serif : BodyFont.sans),
                ),
              ),
              FrostedListRow(
                title: const Text('人物对话区分'),
                subtitle: const Text('对话用略淡的颜色与正文分开，重读时更快认出谁在说话'),
                trailing: Switch(
                  value: settings.dialogueStyled,
                  onChanged: settings.setDialogueStyled,
                ),
              ),
            ],
          ),
          const FrostedSectionTitle('分类微调'),
          FrostedSettingsGroup(
            children: [
              for (final category in TypeCategory.values)
                _Slider(
                  title: category.label,
                  value: settings.typeScale[category] ?? 1.0,
                  min: 0.8,
                  max: 1.6,
                  hint:
                      '${((settings.typeScale[category] ?? 1.0) * 100).round()}%',
                  divisions: 16,
                  onChanged: (v) => settings.setTypeScale(category, v),
                ),
            ],
          ),
          const FrostedSectionTitle('写作习惯'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                title: const Text('快捷标点顶托栏'),
                subtitle: const Text('软键盘上方的一排中文标点：引号、破折号、省略号、缩进规整'),
                trailing: Switch(
                  value: settings.quickPunctBar,
                  onChanged: settings.setQuickPunctBar,
                ),
              ),
              FrostedListRow(
                title: const Text('滚动时收起顶栏'),
                subtitle: const Text('专注码字时顶栏自动滑出视野，往回滚一点就回来'),
                trailing: Switch(
                  value: settings.autoHideBars,
                  onChanged: settings.setAutoHideBars,
                ),
              ),
              FrostedListRow(
                title: const Text('阅读模式默认隐藏栏'),
                subtitle: const Text('进入阅读态先给满屏正文，点一下屏幕再叫出顶底栏'),
                trailing: Switch(
                  value: settings.readModeImmersive,
                  onChanged: settings.setReadModeImmersive,
                ),
              ),
              FrostedListRow(
                title: const Text('自动保存输入草稿'),
                subtitle: const Text('写作要求、聊天、设定表单等文本框在输入时自动暂存，误关或切后台后恢复'),
                trailing: Switch(
                  value: settings.autoSaveDrafts,
                  onChanged: settings.setAutoSaveDrafts,
                ),
              ),
              _Slider(
                title: '自动落盘间隔',
                value: settings.autoSaveMs.toDouble(),
                min: 400,
                max: 5000,
                hint: '${settings.autoSaveMs} ms',
                divisions: 23,
                onChanged: (v) => settings.setAutoSaveMs(v.round()),
              ),
              _Slider(
                title: '历史快照间隔',
                value: settings.snapshotMinutes.toDouble(),
                min: 0,
                max: 30,
                hint: settings.snapshotMinutes == 0
                    ? '关闭'
                    : '每 ${settings.snapshotMinutes} 分钟',
                divisions: 30,
                onChanged: (v) => settings.setSnapshotMinutes(v.round()),
              ),
              _Slider(
                title: '新建作品日更目标',
                value: settings.defaultDailyGoal.toDouble(),
                min: 500,
                max: 12000,
                hint: '${settings.defaultDailyGoal} 字',
                divisions: 23,
                onChanged: (v) =>
                    settings.setDefaultDailyGoal((v / 500).round() * 500),
              ),
            ],
          ),
        ],
      ),
    );
  }

  TextStyle _previewStyle(BuildContext context, FotextSettings settings) {
    final base = AppTextStyle.body.of(context);
    final scale = settings.typeScale[TypeCategory.body] ?? 1.0;
    return base.copyWith(
      fontSize: (base.fontSize ?? 17) * settings.fontScale * scale,
      height: settings.lineHeight,
      fontFamily: settings.bodyFont == BodyFont.serif
          ? serifFallback.first
          : null,
      fontFamilyFallback: settings.bodyFont == BodyFont.serif
          ? serifFallback
          : null,
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.hint,
    required this.onChanged,
    this.divisions,
  });

  final String title;
  final double value;
  final double min;
  final double max;
  final String hint;
  final ValueChanged<double> onChanged;
  final int? divisions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: AppTextStyle.body.of(context)),
              ),
              Text(
                hint,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: context.inkSecondary),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
