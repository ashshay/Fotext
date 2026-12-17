import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../core/llm/llm_client.dart';
import '../core/system_proxy.dart';
import '../data/book_repo.dart';
import '../data/provider_vault.dart';
import '../data/settings.dart';
import '../data/store.dart';
import '../data/tavern_repo.dart';
import '../data/updater.dart';
import 'chrome.dart';
import 'localizations.dart';
import 'shell.dart';
import 'studio_state.dart';
import 'theme.dart';

class _FotextScrollBehavior extends ScrollBehavior {
  const _FotextScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

/// 应用根：主题身份、Monet 取色、排版作用域与三态平板开关都在这里定。
class FotextApp extends StatefulWidget {
  const FotextApp({
    super.key,
    required this.settings,
    required this.store,
    required this.repo,
    required this.studio,
    required this.llm,
    required this.vault,
    required this.updater,
    this.tavernRepo,
  });

  final FotextSettings settings;
  final FotextStore store;
  final BookRepo repo;
  final StudioState studio;

  /// 模型调度门面；由 main 注入，单测里接一个只说不连的假实现。
  final LlmClient llm;

  /// 服务商配置仓库（预设播种 + 用户填的 Key）。
  final ProviderVault vault;

  /// GitHub Releases 更新检查。
  final FotextUpdater updater;

  /// 酒馆角色与对话仓储；不传时按 [store] 自动构造。
  final TavernRepo? tavernRepo;

  @override
  State<FotextApp> createState() => _FotextAppState();
}

class _FotextAppState extends State<FotextApp> with WidgetsBindingObserver {
  final Map<String, ThemeData> _themes = {};
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final TavernRepo _tavernRepo =
      widget.tavernRepo ?? TavernRepo(store: widget.store);
  Color? _monetLight;
  Color? _monetDark;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadMonet());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      widget.settings.drafts.flushAll();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(FotextSystemProxy.instance.refresh());
      if (widget.settings.accentColor == 0) {
        unawaited(_loadMonet());
      }
    }
  }

  Future<void> _loadMonet() async {
    try {
      final seeds = await DynamicColorPlugin.getSystemSeeds();
      if (!mounted || seeds == null) return;
      if (systemMonetLightSeed == seeds.light &&
          systemMonetDarkSeed == seeds.dark &&
          _monetLight == seeds.light &&
          _monetDark == seeds.dark) {
        return;
      }
      systemMonetLightSeed = seeds.light;
      systemMonetDarkSeed = seeds.dark;
      setState(() {
        _monetLight = seeds.light;
        _monetDark = seeds.dark;
        _themes.clear();
      });
    } on Object {
      // 非 Android 12+ 设备回退默认强调色。
    }
  }

  ThemeData _themeFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final configured = widget.settings.accentColor;
    final style = widget.settings.colorStyle;
    final monet = dark ? _monetDark : _monetLight;
    final argb = configured == 0 && monet != null
        ? monet.toARGB32()
        : accentArgbAt(configured, dark: dark);
    final key = '${brightness.name}-$argb-${style.index}';
    if (_themes.length > 12) _themes.clear();
    return _themes.putIfAbsent(
      key,
      () =>
          frostedTheme(brightness: brightness, accentArgb: argb, style: style),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<FotextStore>.value(value: widget.store),
        Provider<BookRepo>.value(value: widget.repo),
        Provider<TavernRepo>.value(value: _tavernRepo),
        ChangeNotifierProvider<StudioState>.value(value: widget.studio),
        Provider<LlmClient>.value(value: widget.llm),
        ChangeNotifierProvider<ProviderVault>.value(value: widget.vault),
        ChangeNotifierProvider<FotextSettings>.value(value: widget.settings),
        ChangeNotifierProvider<FotextUpdater>.value(value: widget.updater),
        ChangeNotifierProvider<ChromeController>(
          create: (_) => ChromeController(),
        ),
      ],
      child:
          Selector<
            FotextSettings,
            ({
              int darkMode,
              int accentColor,
              ColorStyle colorStyle,
              double fontScale,
              int fontWeightDelta,
              LiquidGlassLevel liquidGlass,
              TabletLayout tabletLayout,
              double cornerScale,
              bool reduceMotion,
              double lineHeight,
              double paragraphSpacing,
              bool firstLineIndent,
              BodyFont bodyFont,
              bool dialogueStyled,
              String typeScaleSig,
            })
          >(
            selector: (_, s) => (
              darkMode: s.darkMode,
              accentColor: s.accentColor,
              colorStyle: s.colorStyle,
              fontScale: s.fontScale,
              fontWeightDelta: s.fontWeightDelta,
              liquidGlass: s.liquidGlass,
              tabletLayout: s.tabletLayout,
              cornerScale: s.cornerScale,
              reduceMotion: s.reduceMotion,
              lineHeight: s.lineHeight,
              paragraphSpacing: s.paragraphSpacing,
              firstLineIndent: s.firstLineIndent,
              bodyFont: s.bodyFont,
              dialogueStyled: s.dialogueStyled,
              typeScaleSig: s.typeScale.entries
                  .map((e) => '${e.key.name}:${e.value}')
                  .join(','),
            ),
            child: const FotextShell(),
            builder: (context, slice, shell) {
              final themeMode = switch (slice.darkMode) {
                1 => ThemeMode.light,
                2 => ThemeMode.dark,
                _ => ThemeMode.system,
              };
              final liquidGlass = switch (slice.liquidGlass) {
                LiquidGlassLevel.off => null,
                LiquidGlassLevel.standard => LiquidGlassQuality.standard,
                LiquidGlassLevel.ultra => LiquidGlassQuality.ultra,
              };
              final settings = context.read<FotextSettings>();
              return AppCorners(
                scale: slice.cornerScale,
                child: PrismApp(
                  title: 'Fotext',
                  navigatorKey: _navigatorKey,
                  debugShowCheckedModeBanner: false,
                  theme: _themeFor(Brightness.light),
                  darkTheme: _themeFor(Brightness.dark),
                  themeMode: themeMode,
                  // 色相循环对外一次只换一格：这时不能让主题过渡把上一帧截图
                  // 叠在新主题上淡出，那层全屏快照正好压在滚动内容上。
                  themeCrossFade: slice.accentColor != accentHueCycle,
                  textScale: slice.fontScale,
                  minTextScale: 0.85,
                  maxTextScale: 1.3,
                  fontWeightDelta: slice.fontWeightDelta,
                  liquidGlass: liquidGlass,
                  localizationsDelegates: FotextUiLocalizations.delegates,
                  supportedLocales: const [Locale('zh', 'CN')],
                  locale: const Locale('zh', 'CN'),
                  builder: (context, child) {
                    final size = MediaQuery.sizeOf(context);
                    // 平板模式三态决定这一棵树的形态：auto 交给尺寸（触屏看短边），
                    // tablet / phone 直接钉死。弹窗口径（isMobile）只跟桌面有关，
                    // 触屏设备无论手机还是平板都用手机口径的弹窗。
                    final layout = switch (slice.tabletLayout) {
                      TabletLayout.auto => AdaptiveLayout.auto,
                      TabletLayout.tablet => AdaptiveLayout.tablet,
                      TabletLayout.phone => AdaptiveLayout.phone,
                    };
                    final reduceMotion =
                        (MediaQuery.maybeDisableAnimationsOf(context) ??
                            false) ||
                        slice.reduceMotion;
                    final typeScale = settings.typeScale;
                    final scheme = Theme.of(context).colorScheme;
                    final dark = scheme.brightness == Brightness.dark;
                    final fieldRadius = AppRadius.all(
                      (14 * slice.cornerScale).clamp(0.0, 22.0),
                    );
                    final inputTheme = InputDecorationThemeData(
                      filled: true,
                      fillColor: scheme.onSurface.withValues(
                        alpha: dark ? 0.065 : 0.042,
                      ),
                      hoverColor: scheme.onSurface.withValues(
                        alpha: dark ? 0.09 : 0.06,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: AppInputBorder(
                        borderRadius: fieldRadius,
                        borderSide: BorderSide(
                          color: scheme.outlineVariant.withValues(
                            alpha: dark ? 0.24 : 0.22,
                          ),
                          width: 0.5,
                        ),
                      ),
                      enabledBorder: AppInputBorder(
                        borderRadius: fieldRadius,
                        borderSide: BorderSide(
                          color: scheme.outlineVariant.withValues(
                            alpha: dark ? 0.24 : 0.22,
                          ),
                          width: 0.5,
                        ),
                      ),
                      disabledBorder: AppInputBorder(
                        borderRadius: fieldRadius,
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: AppInputBorder(
                        borderRadius: fieldRadius,
                        borderSide: BorderSide(
                          color: scheme.primary.withValues(
                            alpha: dark ? 0.62 : 0.45,
                          ),
                          width: 1.2,
                        ),
                      ),
                      errorBorder: AppInputBorder(
                        borderRadius: fieldRadius,
                        borderSide: BorderSide(
                          color: scheme.error.withValues(alpha: 0.6),
                          width: 1.0,
                        ),
                      ),
                      focusedErrorBorder: AppInputBorder(
                        borderRadius: fieldRadius,
                        borderSide: BorderSide(
                          color: scheme.error.withValues(alpha: 0.85),
                          width: 1.25,
                        ),
                      ),
                    );
                    return ScrollConfiguration(
                      behavior: const _FotextScrollBehavior(),
                      child: MediaQuery(
                        data: MediaQuery.of(
                          context,
                        ).copyWith(disableAnimations: reduceMotion),
                        child: AdaptiveLayoutScope(
                          layout: layout,
                          child: ViewScope(
                            size: size,
                            // 触屏设备一律手机口径的弹窗；平板也走全高 Sheet。
                            isMobile: true,
                            child: InputDecorationTheme(
                              data: inputTheme,
                              child: ParagraphStyleScope(
                                lineHeight: slice.lineHeight,
                                paragraphSpacing: slice.paragraphSpacing,
                                firstLineIndent: slice.firstLineIndent,
                                serif: slice.bodyFont == BodyFont.serif,
                                dialogueStyled: slice.dialogueStyled,
                                bodyScale: typeScale[TypeCategory.body] ?? 1,
                                headingScale:
                                    typeScale[TypeCategory.heading] ?? 1,
                                dialogueScale:
                                    typeScale[TypeCategory.dialogue] ?? 1,
                                aiCardScale:
                                    typeScale[TypeCategory.aiCard] ?? 1,
                                loreScale: typeScale[TypeCategory.lore] ?? 1,
                                child: child ?? const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  home: shell,
                ),
              );
            },
          ),
    );
  }
}
