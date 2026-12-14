import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../theme.dart';
import 'common.dart';

/// 分段胶囊里的一项。
class CapsuleSegment<T> {
  const CapsuleSegment(this.value, this.label, {this.count});

  final T value;
  final String label;

  /// 可选计数徽标（技能卡 / 文风样章的数量）。
  final int? count;
}

/// 超椭圆全圆角的分段胶囊：轨道背景与选中底色都用同一个 [AppShape.full]，
/// 避免「卡片大圆角里嵌一个小圆角色块」的错位感。
class CapsuleSegmentedControl<T> extends StatelessWidget {
  const CapsuleSegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
  });

  final List<CapsuleSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('capsule-segment-track'),
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(
        color: context.cardFill,
        shape: AppShape.full,
      ),
      child: Row(
        children: [
          for (final segment in segments)
            Expanded(
              child: FrostedTapSurface(
                pill: true,
                fill: segment.value == value
                    ? context.accent.withValues(alpha: 0.16)
                    : const Color(0x00000000),
                onPressed: () => onChanged(segment.value),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          segment.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.subheadline
                              .of(context)
                              .copyWith(
                                color: segment.value == value
                                    ? context.accent
                                    : context.inkSecondary,
                                fontWeight: segment.value == value
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                        ),
                      ),
                      if (segment.count != null && segment.count! > 0) ...[
                        const SizedBox(width: 5),
                        Text(
                          '${segment.count}',
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: context.inkTertiary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
