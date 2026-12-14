import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../palette.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

String colorStyleLabel(ColorStyle style) => switch (style) {
  ColorStyle.soft => '柔和日常',
  ColorStyle.vivid => '鲜明强调',
  ColorStyle.tinted => '微染色稿纸',
  ColorStyle.monochrome => '墨水屏禅模式',
};

String liquidGlassLabel(LiquidGlassLevel level) => switch (level) {
  LiquidGlassLevel.off => '关闭（只留普通模糊）',
  LiquidGlassLevel.standard => '标准',
  LiquidGlassLevel.ultra => '超高（更贵）',
};

/// 外观：配色、液态玻璃、底栏样式、平板三态与圆角。
class SettingsAppearancePage extends StatelessWidget {
  const SettingsAppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FotextSettings>();
    final glassOn = settings.liquidGlass != LiquidGlassLevel.off;
    final crystal = settings.dockGlassStyle == DockGlassPreset.crystal;
    final monet = systemMonetSeed(dark: context.isDark);

    return FrostedPage(
      title: '外观与液态玻璃',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        children: [
          const FrostedSectionTitle('主题'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                leading: const GlyphIcon(FrostedGlyphs.palette, size: 19),
                title: const Text('主题强调色'),
                subtitle: Text(switch (settings.accentColor) {
                  0 =>
                    monet == null
                        ? '跟随壁纸 (Monet) · 当前设备未取到系统色，使用默认蓝'
                        : '跟随壁纸 (Monet) · 当前 ${argbToHex(monet.toARGB32())}',
                  final argb when accentPresetLabel(argb) == '自定义' =>
                    '自定义 ${argbToHex(argb)}',
                  final argb => accentPresetLabel(argb),
                }),
                trailing: Container(
                  width: 22,
                  height: 22,
                  decoration: ShapeDecoration(
                    color: context.accent,
                    shape: AppShape.full,
                  ),
                ),
                onPressed: () async {
                  final picked = await showFrostedChoices<int>(
                    context,
                    title: '选择主题强调色',
                    choices: [
                      for (final (argb, label) in accentPresets)
                        FrostedChoice(
                          value: argb,
                          label: label,
                          subtitle: argb == 0
                              ? (monet == null
                                    ? '当前设备未取到系统色，回退默认蓝'
                                    : '从系统壁纸的主色自动生成整套配色')
                              : null,
                          selected: settings.accentColor == argb,
                          leading: Container(
                            width: 18,
                            height: 18,
                            decoration: ShapeDecoration(
                              color: Color(
                                argb == 0
                                    ? accentArgbAt(0, dark: context.isDark)
                                    : argb | 0xFF000000,
                              ),
                              shape: AppShape.full,
                            ),
                          ),
                        ),
                    ],
                  );
                  if (picked != null) settings.setAccentColor(picked);
                },
              ),
              FrostedListRow(
                leading: const GlyphIcon(FrostedGlyphs.palette, size: 19),
                title: const Text('深浅色'),
                subtitle: Text(switch (settings.darkMode) {
                  1 => '浅色',
                  2 => '深色',
                  _ => '跟随系统',
                }),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showFrostedChoices<int>(
                    context,
                    title: '深浅色',
                    choices: [
                      for (final entry in const [
                        (0, '跟随系统'),
                        (1, '浅色'),
                        (2, '深色'),
                      ])
                        FrostedChoice(
                          value: entry.$1,
                          label: entry.$2,
                          selected: settings.darkMode == entry.$1,
                        ),
                    ],
                  );
                  if (picked != null) settings.setDarkMode(picked);
                },
              ),
              FrostedListRow(
                leading: const GlyphIcon(FrostedGlyphs.palette, size: 19),
                title: const Text('配色风格'),
                subtitle: Text(
                  '${colorStyleLabel(settings.colorStyle)}'
                  '${settings.colorStyle == ColorStyle.tinted ? '：色相会带进纸面，可调出羊皮纸 / 豆沙绿 / 墨蓝' : ''}',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showFrostedChoices<ColorStyle>(
                    context,
                    title: '配色风格',
                    choices: [
                      for (final style in ColorStyle.values)
                        FrostedChoice(
                          value: style,
                          label: colorStyleLabel(style),
                          selected: settings.colorStyle == style,
                        ),
                    ],
                  );
                  if (picked != null) settings.setColorStyle(picked);
                },
              ),
            ],
          ),
          const FrostedSectionTitle('液态玻璃'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                title: const Text('玻璃档位'),
                subtitle: Text('当前：${liquidGlassLabel(settings.liquidGlass)}'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showFrostedChoices<LiquidGlassLevel>(
                    context,
                    title: '玻璃档位',
                    choices: [
                      for (final level in LiquidGlassLevel.values)
                        FrostedChoice(
                          value: level,
                          label: liquidGlassLabel(level),
                          selected: settings.liquidGlass == level,
                        ),
                    ],
                  );
                  if (picked != null) settings.setLiquidGlass(picked);
                },
              ),
              FrostedListRow(
                title: const Text('玻璃样式'),
                subtitle: Text(
                  settings.dockGlassStyle == DockGlassPreset.prism
                      ? 'Prism 棱镜研磨'
                      : 'Crystal 水晶磨砂 / 折射',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showFrostedChoices<DockGlassPreset>(
                    context,
                    title: '玻璃样式',
                    choices: [
                      for (final style in DockGlassPreset.values)
                        FrostedChoice(
                          value: style,
                          label: style == DockGlassPreset.prism
                              ? 'Prism 棱镜研磨'
                              : 'Crystal 水晶磨砂 / 折射',
                          selected: settings.dockGlassStyle == style,
                        ),
                    ],
                  );
                  if (picked != null) settings.setDockGlassStyle(picked);
                },
              ),
              if (glassOn && crystal)
                _SliderRow(
                  title: '磨砂',
                  value: settings.dockFrostAmount,
                  hint: '${(settings.dockFrostAmount * 100).round()}%',
                  onChanged: settings.setDockFrost,
                ),
              if (glassOn && crystal)
                _SliderRow(
                  title: '折射',
                  value: settings.dockRefractionAmount,
                  hint: '${(settings.dockRefractionAmount * 100).round()}%',
                  onChanged: settings.setDockRefraction,
                ),
              FrostedListRow(
                title: const Text('顶栏毛玻璃模糊'),
                subtitle: const Text('顶栏与底栏背景实时模糊；关掉更省电'),
                trailing: Switch(
                  value: settings.blurEffects,
                  onChanged: settings.setBlurEffects,
                ),
              ),
              FrostedListRow(
                title: const Text('顶栏玻璃描边'),
                subtitle: const Text('暗色模式下顶栏下沿的一圈亮边，关掉更干净'),
                trailing: Switch(
                  value: settings.topBarGlassEdge,
                  onChanged: settings.setTopBarGlassEdge,
                ),
              ),
            ],
          ),
          const FrostedSectionTitle('形态'),
          FrostedSettingsGroup(
            children: [
              FrostedListRow(
                title: const Text('平板模式'),
                subtitle: Text(
                  '${settings.tabletLayout.label}'
                  '${settings.tabletLayout == TabletLayout.auto ? '：宽屏幕自动侧栏 + 双栏，窄屏单栏底栏' : '：钉死形态，转屏与折屏都不再改'}',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showFrostedChoices<TabletLayout>(
                    context,
                    title: '平板模式',
                    choices: [
                      for (final layout in TabletLayout.values)
                        FrostedChoice(
                          value: layout,
                          label: layout.label,
                          selected: settings.tabletLayout == layout,
                        ),
                    ],
                  );
                  if (picked != null) settings.setTabletLayout(picked);
                },
              ),
              FrostedListRow(
                title: const Text('底栏样式'),
                subtitle: Text(
                  settings.dockLayout == DockLayout.floating
                      ? '悬浮胶囊，两侧留白，内容能从下面透出来'
                      : '贴底通栏，左右贴边',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showFrostedChoices<DockLayout>(
                    context,
                    title: '底栏样式',
                    choices: [
                      for (final layout in DockLayout.values)
                        FrostedChoice(
                          value: layout,
                          label: layout.label,
                          selected: settings.dockLayout == layout,
                        ),
                    ],
                  );
                  if (picked != null) settings.setDockLayout(picked);
                },
              ),
              _SliderRow(
                title: '圆角',
                value: settings.cornerScale,
                min: 0,
                max: 1.5,
                hint: settings.cornerScale == 0
                    ? '全直角'
                    : settings.cornerScale.toStringAsFixed(2),
                onChanged: settings.setCornerScale,
              ),
              FrostedListRow(
                title: const Text('减少动效'),
                subtitle: const Text('页面转场、底栏弹跳、玻璃过渡改为即时切换'),
                trailing: Switch(
                  value: settings.reduceMotion,
                  onChanged: settings.setReduceMotion,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.title,
    required this.value,
    required this.hint,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
  });

  final String title;
  final double value;
  final String hint;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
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
            divisions: ((max - min) * 20).round(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
