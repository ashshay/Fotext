import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/book_repo.dart';
import '../../data/manual_seeder.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/updater.dart';
import '../chrome.dart';
import '../external_links.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/update_dialog.dart';
import 'book_studio_page.dart';
import 'settings_appearance_page.dart';
import 'settings_data_page.dart';
import 'settings_providers_page.dart';
import 'settings_typography_page.dart';
import 'system_prompt_page.dart';

/// 我的：码字统计热力图、外观与排版入口、模型与 API Key 中心、备份导出。
class StudioPage extends StatefulWidget {
  const StudioPage({super.key});

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  List<WritingDay> _days = const [];
  List<Book> _books = const [];
  int _today = 0;
  bool _loading = true;
  int _lastTick = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.read<BookRepo>();
    final days = await repo.writingDays(days: 120);
    final books = await repo.books();
    var today = 0;
    try {
      today = await repo.todayWords();
    } on Object {
      today = 0;
    }
    if (!mounted) return;
    setState(() {
      _days = days;
      _books = books;
      _today = today;
      _loading = false;
    });
  }

  int get _totalWords => _books.fold(0, (sum, b) => sum + b.wordCount);

  /// 连续写作天数：从今天往回数，遇到空白天就停。
  int get _streak {
    if (_days.isEmpty) return 0;
    final map = {for (final d in _days) d.day: d.chars};
    var streak = 0;
    var cursor = DateTime.now();
    while (true) {
      final key = dayKey(cursor);
      if ((map[key] ?? 0) <= 0) break;
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
      if (streak > 400) break;
    }
    return streak;
  }

  @override
  Widget build(BuildContext context) {
    final tick = context.select<ChromeController, int>(
      (c) => c.studioRefreshCount,
    );
    if (tick != _lastTick) {
      _lastTick = tick;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final autoHide = context.select<FotextSettings, bool>(
      (s) => s.autoHideBars,
    );
    final updater = context.watch<FotextUpdater>();

    return PrismScaffold(
      bar: FrostedAppBar(
        title: const Text('我的'),
        titleTextStyle: AppTextStyle.largeTitle.of(context),
        bindChrome: true,
      ),
      body: ChromeScrollListener(
        enabled: autoHide,
        onHiddenChanged: context.read<ChromeController>().setHidden,
        child: _loading
            ? const FrostedLoading()
            : ListView(
                padding: EdgeInsets.only(
                  top: pageTopInset(context),
                  bottom: pageBottomInset(context),
                ),
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      context.pageHorizontalPadding,
                      4,
                      context.pageHorizontalPadding,
                      0,
                    ),
                    child: _StatsCard(
                      totalWords: _totalWords,
                      today: _today,
                      streak: _streak,
                      days: _days,
                    ),
                  ),
                  const FrostedSectionTitle('创作'),
                  FrostedSettingsGroup(
                    children: [
                      _EntryRow(
                        glyph: FotextGlyphs.ai,
                        title: 'AI 服务商与模型',
                        subtitle:
                            '24 家平台直连（含 Command Code / OpenCode Zen）、四路任务分工、连通性测速',
                        onTap: () =>
                            pushPage(context, const SettingsProvidersPage()),
                      ),
                      _EntryRow(
                        glyph: FrostedGlyphs.rule,
                        title: '系统提示词',
                        subtitle: '统一配置酒馆主提示 / 后置指令、长篇写作创作守则与模板库',
                        onTap: () =>
                            pushPage(context, const SystemPromptPage()),
                      ),
                      _EntryRow(
                        glyph: FotextGlyphs.lore,
                        title: '数据与备份',
                        subtitle: '整书导出、ZIP 备份包、导入 TXT / Markdown',
                        onTap: () =>
                            pushPage(context, const SettingsDataPage()),
                      ),
                    ],
                  ),
                  const FrostedSectionTitle('外观与排版'),
                  FrostedSettingsGroup(
                    children: [
                      _EntryRow(
                        glyph: FrostedGlyphs.palette,
                        title: '液态玻璃与配色',
                        subtitle: '四档色彩风格、玻璃档位、底栏样式、平板模式',
                        onTap: () =>
                            pushPage(context, const SettingsAppearancePage()),
                      ),
                      _EntryRow(
                        glyph: FrostedGlyphs.rule,
                        title: '稿纸与排版',
                        subtitle: '字号字重、行高段距、首行缩进、衬线体',
                        onTap: () =>
                            pushPage(context, const SettingsTypographyPage()),
                      ),
                    ],
                  ),
                  const FrostedSectionTitle('关于'),
                  FrostedSettingsGroup(
                    children: [
                      FrostedListRow(
                        leading: GlyphIcon(
                          FotextGlyphs.read,
                          size: 20,
                          color: context.accent,
                        ),
                        title: const Text('使用说明书'),
                        subtitle: const Text('打开书架内的《Fotext · 使用说明书》，也可直接让 AI 解答用法'),
                        trailing: const GlyphIcon(
                          Glyphs.chevronForward,
                          size: 16,
                        ),
                        onPressed: () async {
                          final repo = context.read<BookRepo>();
                          final settings = context.read<FotextSettings>();
                          final chrome = context.read<ChromeController>();
                          final existing = await repo.book(
                            ManualSeeder.manualBookId,
                          );
                          if (existing == null) {
                            await ManualSeeder.ensureSeeded(
                              repo: repo,
                              settings: settings,
                              force: true,
                            );
                            chrome.requestShelfRefresh();
                          }
                          if (!context.mounted) return;
                          await openDetail(
                            context,
                            const BookStudioPage(
                              bookId: ManualSeeder.manualBookId,
                            ),
                            selection: ManualSeeder.manualBookId,
                          );
                          if (mounted) await _load();
                        },
                      ),
                      FrostedListRow(
                        leading: GlyphIcon(
                          FrostedGlyphs.download,
                          size: 20,
                          color: context.accent,
                        ),
                        title: const Text('检查更新'),
                        subtitle: Text(
                          updater.checking
                              ? '正在检查…'
                              : updater.hasUpdate
                              ? '发现新版本 v${updater.latest!.version}'
                              : updater.currentVersion.isEmpty
                              ? '从 GitHub Releases 获取最新版本'
                              : '当前版本 v${updater.currentVersion}',
                        ),
                        trailing: updater.checking
                            ? const ActivityIndicator(size: 16)
                            : updater.hasUpdate
                            ? FrostedTag(label: '新', color: context.danger)
                            : const GlyphIcon(Glyphs.chevronForward, size: 16),
                        onPressed: updater.checking
                            ? null
                            : () => checkForUpdate(context),
                      ),
                      FrostedListRow(
                        leading: GlyphIcon(
                          FrostedGlyphs.link,
                          size: 20,
                          color: context.accent,
                        ),
                        title: const Text('GitHub 项目主页'),
                        subtitle: const Text('源码、Issue 与更新日志'),
                        trailing: const GlyphIcon(
                          FrostedGlyphs.openExternal,
                          size: 16,
                        ),
                        onPressed: () =>
                            openExternalUrl(context, FotextUpdater.repoUrl),
                      ),
                      FrostedListRow(
                        leading: GlyphIcon(
                          FrostedGlyphs.info,
                          size: 20,
                          color: context.inkSecondary,
                        ),
                        title: Text(
                          'Fotext ${updater.currentVersion.isEmpty ? '0.1.0' : updater.currentVersion}',
                        ),
                        subtitle: const Text('所有书稿与 API 凭据 100% 存在这台设备上'),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.totalWords,
    required this.today,
    required this.streak,
    required this.days,
  });

  final int totalWords;
  final int today;
  final int streak;
  final List<WritingDay> days;

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _figure(context, formatCount(totalWords), '累计字数'),
              _divider(context),
              _figure(context, '+${formatCount(today)}', '今日码字'),
              _divider(context),
              _figure(context, '$streak 天', '连续写作'),
            ],
          ),
          const SizedBox(height: 16),
          _Heatmap(days: days),
        ],
      ),
    );
  }

  Widget _figure(BuildContext context, String value, String label) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: AppTextStyle.title2.of(context, emphasized: true),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: context.inkSecondary),
          ),
        ],
      ),
    );
  }

  Widget _divider(BuildContext context) => Container(
    width: 0.5,
    height: 28,
    margin: const EdgeInsets.symmetric(horizontal: 8),
    color: context.scheme.outlineVariant.withValues(alpha: 0.5),
  );
}

/// 把写作记录整理成按周对齐的热力图列：
/// 行是周一到周日，列按时间从旧到新；窗口外的日期与未来日期为 null。
List<List<WritingDay?>> buildWritingHeatmapWeeks({
  required List<WritingDay> days,
  required DateTime today,
  int windowDays = 120,
}) {
  final byDay = {for (final day in days) day.day: day.chars};
  final end = DateTime(today.year, today.month, today.day);
  final first = DateTime(end.year, end.month, end.day - (windowDays - 1));
  var cursor = DateTime(
    first.year,
    first.month,
    first.day - (first.weekday - 1),
  );
  final weeks = <List<WritingDay?>>[];
  while (!cursor.isAfter(end)) {
    final week = <WritingDay?>[];
    for (var i = 0; i < 7; i++) {
      final day = DateTime(cursor.year, cursor.month, cursor.day + i);
      if (day.isBefore(first) || day.isAfter(end)) {
        week.add(null);
      } else {
        final key = dayKey(day);
        week.add(WritingDay(day: key, chars: byDay[key] ?? 0));
      }
    }
    weeks.add(week);
    cursor = DateTime(cursor.year, cursor.month, cursor.day + 7);
  }
  return weeks;
}

/// 近 120 天的码字热力图：一列一周，颜色深浅按当天字数。
class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.days});

  final List<WritingDay> days;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) {
      return Text(
        '还没有写作记录，写下第一段就会出现在这里。',
        style: AppTextStyle.caption1
            .of(context)
            .copyWith(color: context.inkTertiary),
      );
    }
    final today = DateTime.now();
    final weeks = buildWritingHeatmapWeeks(days: days, today: today);
    var maxChars = 0;
    for (final week in weeks) {
      for (final day in week) {
        if (day != null && day.chars > maxChars) maxChars = day.chars;
      }
    }
    final columns = <Widget>[];
    for (var index = 0; index < weeks.length; index++) {
      final week = weeks[index];
      final column = <Widget>[];
      for (final day in week) {
        final chars = day?.chars ?? 0;
        final ratio = maxChars == 0 ? 0.0 : chars / maxChars;
        column.add(
          Padding(
            padding: const EdgeInsets.only(right: 2, bottom: 2),
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: day == null
                    ? const Color(0x00000000)
                    : chars == 0
                    ? context.scheme.surfaceContainerHighest
                    : context.accent.withValues(
                        alpha: 0.18 + ratio.clamp(0.0, 0.82),
                      ),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        );
      }
      columns.add(
        Column(
          key: ValueKey('writing-heatmap-week-$index'),
          mainAxisSize: MainAxisSize.min,
          children: column,
        ),
      );
    }
    return SizedBox(
      key: const ValueKey('writing-heatmap'),
      height: 7 * 11,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: columns,
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.glyph,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Glyph glyph;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FrostedListRow(
      leading: GlyphIcon(glyph, size: 20, color: context.accent),
      title: Text(
        title,
        style: AppTextStyle.body.of(context, emphasized: true),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption1
            .of(context)
            .copyWith(color: context.inkSecondary),
      ),
      trailing: GlyphIcon(
        Glyphs.chevronForward,
        size: 16,
        color: context.inkTertiary,
      ),
      onPressed: onTap,
    );
  }
}
