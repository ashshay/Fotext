/// 强调色预设（取值, 名字）。
///
/// `0` 是跟随系统壁纸的 Monet 取色（Android 12+；取不到时回退默认蓝），
/// 其余都是不透明 ARGB。
const accentPresets = <(int, String)>[
  (0, '跟随壁纸 (Monet)'),
  (0xFF4E9EF5, '默认蓝'),
  (0xFF0A84FF, '海蓝'),
  (0xFF30D158, '翠绿'),
  (0xFFFF9F0A, '琥珀'),
  (0xFFFF375F, '玫红'),
  (0xFFBF5AF2, '紫罗兰'),
];

/// 预设名字；不在列表里的当作自定义色。
String accentPresetLabel(int accentColor) {
  for (final (value, label) in accentPresets) {
    if (value == accentColor) return label;
  }
  return '自定义';
}
