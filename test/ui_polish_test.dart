import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotext/core/llm/llm_client.dart';
import 'package:fotext/data/book_repo.dart';
import 'package:fotext/data/models.dart';
import 'package:fotext/data/provider_vault.dart';
import 'package:fotext/data/settings.dart';
import 'package:fotext/data/store.dart';
import 'package:fotext/data/updater.dart';
import 'package:fotext/ui/app_root.dart';
import 'package:fotext/ui/pages/studio_page.dart';
import 'package:fotext/ui/pages/tavern_home_page.dart';
import 'package:fotext/ui/pages/workshop_page.dart';
import 'package:fotext/ui/studio_state.dart';
import 'package:fotext/ui/theme.dart';
import 'package:fotext/ui/widgets/capsule_segmented_control.dart';
import 'package:fotext/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Harness {
  const _Harness({required this.settings, required this.store});

  final FotextSettings settings;
  final MemoryStore store;
}

Future<_Harness> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  Future<void> Function(MemoryStore store)? seed,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final settings = FotextSettings(prefs);
  final updater = FotextUpdater(prefs, autoCheck: false);
  final store = MemoryStore();
  if (seed != null) await seed(store);
  final vault = ProviderVault(store);
  await vault.load();
  final repo = BookRepo(store: store);
  final studio = StudioState();
  final llm = LlmClient(providersLoader: () async => vault.enabled);

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    FotextApp(
      settings: settings,
      store: store,
      repo: repo,
      studio: studio,
      llm: llm,
      vault: vault,
      updater: updater,
    ),
  );
  await tester.pumpAndSettle();
  return _Harness(settings: settings, store: store);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('我的页计数板', () {
    test('热力图按周对齐、从旧到新排列，窗口外与未来日期留空', () {
      final today = DateTime(2026, 12, 14);
      DateTime shift(int days) =>
          DateTime(today.year, today.month, today.day + days);
      final days = <WritingDay>[
        WritingDay(day: dayKey(shift(0)), chars: 100),
        WritingDay(day: dayKey(shift(-1)), chars: 50),
        WritingDay(day: dayKey(shift(-119)), chars: 10),
        WritingDay(day: dayKey(shift(-200)), chars: 999),
      ];

      final weeks = buildWritingHeatmapWeeks(
        days: days,
        today: today,
        windowDays: 120,
      );

      expect(weeks, isNotEmpty);
      expect(weeks.every((week) => week.length == 7), isTrue);

      final cells = [for (final week in weeks) ...week.whereType<WritingDay>()];
      expect(cells, hasLength(120));
      expect(cells.first.day, dayKey(shift(-119)));
      expect(cells.last.day, dayKey(shift(0)));
      expect(cells.first.chars, 10);
      expect(cells.last.chars, 100);
      for (var i = 1; i < cells.length; i++) {
        expect(cells[i].day.compareTo(cells[i - 1].day), greaterThan(0));
      }
      // 列从周一开头，最后一周今天之后的位置为空。
      expect(weeks.last.last, isNull);
    });

    testWidgets('窄屏上大数字不溢出，热力图从左往右排', (tester) async {
      final now = DateTime.now();
      await _pumpApp(
        tester,
        size: const Size(360, 640),
        seed: (store) async {
          await store.saveBook(
            const Book(id: 'b1', title: '长篇测试', wordCount: 123456789),
          );
          await store.addWritingChars(dayKey(now), 123456);
          await store.addWritingChars(
            dayKey(DateTime(now.year, now.month, now.day - 1)),
            5000,
          );
        },
      );
      expect(tester.takeException(), isNull, reason: '初始书架页不应溢出');

      await tester.tap(find.text('我的').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '我的页不应溢出');

      expect(find.byType(StudioPage), findsOneWidget);
      expect(find.text('累计字数'), findsOneWidget);
      expect(find.text('1.2亿'), findsOneWidget);
      expect(find.text('+12.3万'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final weekFinder = find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('writing-heatmap-week-');
      });
      expect(weekFinder, findsWidgets);
      final first = tester.getRect(weekFinder.first);
      final last = tester.getRect(weekFinder.last);
      expect(first.left, lessThan(last.left));
      expect(tester.takeException(), isNull);
    });
  });

  group('胶囊圆角与背景', () {
    testWidgets('分段胶囊的轨道和选中底色都用全圆角', (tester) async {
      var value = 0;
      await tester.pumpWidget(
        PrismApp(
          theme: frostedTheme(
            brightness: Brightness.light,
            accentArgb: defaultAccent.toARGB32(),
          ),
          home: StatefulBuilder(
            builder: (context, setState) => Center(
              child: CapsuleSegmentedControl<int>(
                value: value,
                onChanged: (next) => setState(() => value = next),
                segments: const [
                  CapsuleSegment(0, '角色库'),
                  CapsuleSegment(1, '群聊剧场'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final track = tester.widget<Container>(
        find.byKey(const ValueKey('capsule-segment-track')),
      );
      final decoration = track.decoration! as ShapeDecoration;
      expect(decoration.shape, AppShape.full);

      final surfaces = tester.widgetList<FrostedTapSurface>(
        find.descendant(
          of: find.byType(CapsuleSegmentedControl<int>),
          matching: find.byType(FrostedTapSurface),
        ),
      );
      expect(surfaces, isNotEmpty);
      expect(surfaces.every((surface) => surface.pill), isTrue);

      await tester.tap(find.text('群聊剧场'));
      await tester.pump();
      expect(value, 1);
    });

    testWidgets('酒馆页与工坊页的顶部切换使用同一套胶囊', (tester) async {
      await _pumpApp(tester, size: const Size(360, 640));

      await tester.tap(find.text('酒馆').first);
      await tester.pumpAndSettle();
      expect(find.byType(TavernHomePage), findsOneWidget);
      expect(
        find.byWidgetPredicate((widget) => widget is CapsuleSegmentedControl),
        findsOneWidget,
      );
      final tavernSurfaces = tester.widgetList<FrostedTapSurface>(
        find.descendant(
          of: find.byWidgetPredicate(
            (widget) => widget is CapsuleSegmentedControl,
          ),
          matching: find.byType(FrostedTapSurface),
        ),
      );
      expect(tavernSurfaces.every((surface) => surface.pill), isTrue);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('工坊').first);
      await tester.pumpAndSettle();
      expect(find.byType(WorkshopPage), findsOneWidget);
      expect(
        find.byWidgetPredicate((widget) => widget is CapsuleSegmentedControl),
        findsOneWidget,
      );
      expect(find.text('系统提示词'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Monet 取色', () {
    test('强调色 0 使用系统壁纸种子色', () {
      final light = systemMonetLightSeed;
      final dark = systemMonetDarkSeed;
      addTearDown(() {
        systemMonetLightSeed = light;
        systemMonetDarkSeed = dark;
      });
      systemMonetLightSeed = const Color(0xFF112233);
      systemMonetDarkSeed = const Color(0xFF445566);
      expect(accentArgbAt(0, dark: false), 0xFF112233);
      expect(accentArgbAt(0, dark: true), 0xFF445566);
    });

    testWidgets('外观页能在 Monet 与预设强调色之间切换', (tester) async {
      final harness = await _pumpApp(tester);

      await tester.tap(find.text('我的').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('液态玻璃与配色'));
      await tester.pumpAndSettle();

      expect(find.text('主题强调色'), findsOneWidget);
      await tester.tap(find.text('主题强调色'));
      await tester.pumpAndSettle();
      expect(find.text('选择主题强调色'), findsOneWidget);
      expect(find.text('翠绿'), findsOneWidget);

      await tester.tap(find.text('翠绿'));
      await tester.pumpAndSettle();
      expect(harness.settings.accentColor, 0xFF30D158);

      await tester.tap(find.text('主题强调色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跟随壁纸 (Monet)'));
      await tester.pumpAndSettle();
      expect(harness.settings.accentColor, 0);
    });
  });
}
