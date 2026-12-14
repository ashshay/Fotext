import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/settings.dart';
import '../data/updater.dart';
import 'chrome.dart';
import 'pages/bookshelf_page.dart';
import 'pages/studio_page.dart';
import 'pages/tavern_home_page.dart';
import 'pages/workshop_page.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/glyphs.dart';

/// 主壳的四格。顺序就是这个顺序，不开放重排——写作与酒馆并列，动线清晰稳定。
enum ShellTab {
  shelf('书架', FotextGlyphs.shelf),
  tavern('酒馆', FotextGlyphs.tavern),
  workshop('工坊', FotextGlyphs.quill),
  studio('我的', FrostedGlyphs.person);

  const ShellTab(this.label, this.glyph);

  final String label;
  final Glyph glyph;
}

/// 应用主壳：四格页面 + 液态玻璃底栏（手机）/ 可折叠侧栏 + 双栏（平板）。
///
/// 四格常驻 IndexedStack 保活；平板右栏由 [DetailPaneController] 管，
/// 从书架打开的作品概览、从酒馆打开的角色卡都进右栏，不再整页盖住左侧。
class FotextShell extends StatefulWidget {
  const FotextShell({super.key});

  @override
  State<FotextShell> createState() => _FotextShellState();
}

class _FotextShellState extends State<FotextShell> {
  ShellTab _currentTab = ShellTab.shelf;
  final DetailPaneController _detailPane = DetailPaneController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoCheckUpdates());
  }

  Future<void> _autoCheckUpdates() async {
    if (!mounted) return;
    final updater = context.read<FotextUpdater>();
    if (!updater.autoCheck) return;
    await updater.check();
    if (!mounted || !updater.hasUpdate || !updater.shouldNotify) return;
    final info = updater.latest!;
    await updater.markNotified();
    if (!mounted) return;
    showFrostedToast(context, '发现新版本 v${info.version}，可在「我的 → 检查更新」里查看');
  }

  @override
  void dispose() {
    _detailPane.dispose();
    super.dispose();
  }

  void _onSelected(int index) {
    context.read<ChromeController>().setHidden(false);
    final tab = ShellTab.values[index];
    if (tab == _currentTab) return;
    setState(() => _currentTab = tab);
  }

  /// 双击底栏图标：切回该格并刷新它。
  void _onDoubleTap(int index) {
    final tab = ShellTab.values[index];
    final chrome = context.read<ChromeController>();
    chrome.setHidden(false);
    if (_currentTab != tab) setState(() => _currentTab = tab);
    switch (tab) {
      case ShellTab.shelf:
        chrome.requestShelfRefresh();
      case ShellTab.tavern:
        chrome.requestTavernRefresh();
      case ShellTab.workshop:
        chrome.requestWorkshopRefresh();
      case ShellTab.studio:
        chrome.requestStudioRefresh();
    }
  }

  Widget _pageOf(ShellTab tab) => switch (tab) {
    ShellTab.shelf => const BookshelfPage(),
    ShellTab.tavern => const TavernHomePage(),
    ShellTab.workshop => const WorkshopPage(),
    ShellTab.studio => const StudioPage(),
  };

  @override
  Widget build(BuildContext context) {
    final (
      :liquidGlass,
      :dockGlassStyle,
      :dockFrost,
      :dockRefraction,
      :dockLayout,
      :autoHide,
    ) = context
        .select<
          FotextSettings,
          ({
            LiquidGlassLevel liquidGlass,
            DockGlassPreset dockGlassStyle,
            double dockFrost,
            double dockRefraction,
            DockLayout dockLayout,
            bool autoHide,
          })
        >(
          (s) => (
            liquidGlass: s.liquidGlass,
            dockGlassStyle: s.dockGlassStyle,
            dockFrost: s.dockFrostAmount,
            dockRefraction: s.dockRefractionAmount,
            dockLayout: s.dockLayout,
            autoHide: s.autoHideBars,
          ),
        );
    final disabled = context.disableAnimations;
    final selected = ShellTab.values.indexOf(_currentTab);
    final glassStyle = dockGlassStyle == DockGlassPreset.crystal
        ? NavigationDockGlassStyle.crystal(
            frost: dockFrost,
            refraction: dockRefraction,
          )
        : const NavigationDockGlassStyle.prism();
    final dockStyle = switch (dockLayout) {
      DockLayout.floating => NavigationDockStyle.floating,
      DockLayout.fixed => NavigationDockStyle.fixed,
    };

    final pages = IndexedStack(
      index: selected,
      children: [for (final tab in ShellTab.values) _pageOf(tab)],
    );
    final twoPane = context.canShowTwoPane;

    return ListenableBuilder(
      listenable: _detailPane,
      builder: (context, child) => PopScope(
        canPop: !(twoPane && _detailPane.hasContent),
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _detailPane.handleBack();
        },
        child: child!,
      ),
      child: Surface(
        color: SurfaceLevel.page.colorOf(context.scheme),
        child: AdaptiveShellScaffold(
          body: twoPane
              ? DetailPaneScope(
                  controller: _detailPane,
                  child: TwoPaneScaffold(
                    master: pages,
                    detail: DetailPane(
                      controller: _detailPane,
                      placeholder: const _DetailPlaceholder(),
                    ),
                  ),
                )
              : pages,
          destinations: [
            for (final tab in ShellTab.values)
              NavigationDockDestination(glyph: tab.glyph, label: tab.label),
          ],
          selectedIndex: selected,
          onSelected: _onSelected,
          onDoubleTap: _onDoubleTap,
          // 双栏时不再把整对收进 840 的内容列：两栏本来就够窄。
          capped: !twoPane,
          tintSelection:
              liquidGlass != LiquidGlassLevel.off &&
              dockGlassStyle == DockGlassPreset.crystal,
          glassStyle: glassStyle,
          dockStyle: dockStyle,
          dockWrapper: (context, dock) => Selector<ChromeController, bool>(
            selector: (_, chrome) => chrome.hidden,
            builder: (context, hidden, child) {
              final hide = hidden && autoHide;
              return IgnorePointer(
                ignoring: hide,
                child: FrostedSlideHidden(
                  hidden: hide,
                  offset: const Offset(0, 1),
                  duration: disabled
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: child!,
                ),
              );
            },
            child: dock,
          ),
        ),
      ),
    );
  }
}

class _DetailPlaceholder extends StatelessWidget {
  const _DetailPlaceholder();

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant.withValues(alpha: 0.6);
    return ColoredBox(
      color: SurfaceLevel.page.colorOf(context.scheme),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(FotextGlyphs.quill, size: 40, color: muted),
            const SizedBox(height: 12),
            Text(
              '从左边挑一本书',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}
