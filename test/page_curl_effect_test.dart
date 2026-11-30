import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:page_curl_effect/page_curl_effect.dart';

void main() {
  test('PageCurlConfig has sensible defaults', () {
    const config = PageCurlConfig();
    expect(config.hotspotRatio, 0.25);
    expect(config.semiPerimeterRatio, 0.8);
    expect(config.foldBackMaskAlpha, 0.6);
    expect(config.enableClickToFlip, isTrue);
    expect(config.flingVelocityThreshold, 800.0);
    expect(config.dragCompletionThreshold, 0.35);
  });

  test('CurlShadowConfig computes edge shadow width correctly', () {
    const config = CurlShadowConfig();
    // diameter * 0.3 = 100 * 0.3 = 30, within [3, 30].
    expect(config.computeEdgeShadowWidth(100), closeTo(30, 1e-6));
    // diameter * 0.3 = 5 * 0.3 = 1.5, clamped to min 3.
    expect(config.computeEdgeShadowWidth(5), closeTo(3, 1e-6));
  });

  test('CurlShadowConfig computes base shadow width correctly', () {
    const config = CurlShadowConfig();
    // diameter * 0.4 = 50 * 0.4 = 20, within [5, 40].
    expect(config.computeBaseShadowWidth(50), closeTo(20, 1e-6));
  });

  testWidgets(
    'PageCurlView flips pages smoothly via mid-page swipe in LTR and RTL and syncs jumpToPage',
    (tester) async {
      late PageCurlController controller;

      Widget buildApp(TextDirection direction) {
        return MaterialApp(
          home: Scaffold(
            body: Directionality(
              textDirection: direction,
              child: SizedBox(
                width: 400,
                height: 600,
                child: StatefulBuilder(
                  builder: (context, _) {
                    return _CurlTestHost(
                      onController: (c) => controller = c,
                    );
                  },
                ),
              ),
            ),
          ),
        );
      }

      // 1. RTL (Arabic): swipe left-to-right from center advances page 0 -> 1.
      await tester.pumpWidget(buildApp(TextDirection.rtl));
      await tester.pump();
      expect(find.text('Page 0'), findsOneWidget);

      await tester.dragFrom(const Offset(180, 300), const Offset(150, 0));
      await tester.pumpAndSettle();
      expect(controller.currentPage, equals(1));
      expect(find.text('Page 1'), findsOneWidget);

      // RTL backward: swipe right-to-left returns page 1 -> 0.
      await tester.dragFrom(const Offset(220, 300), const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(controller.currentPage, equals(0));
      expect(find.text('Page 0'), findsOneWidget);

      // jumpToPage updates PageCurlView immediately while idle.
      controller.jumpToPage(3);
      await tester.pump();
      expect(find.text('Page 3'), findsOneWidget);

      // 2. LTR (English): swipe right-to-left advances page 0 -> 1,
      //    and left-to-right returns page 1 -> 0.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(buildApp(TextDirection.ltr));
      await tester.pump();
      expect(find.text('Page 0'), findsOneWidget);

      await tester.dragFrom(const Offset(220, 300), const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(controller.currentPage, equals(1));
      expect(find.text('Page 1'), findsOneWidget);

      await tester.dragFrom(const Offset(180, 300), const Offset(150, 0));
      await tester.pumpAndSettle();
      expect(controller.currentPage, equals(0));
      expect(find.text('Page 0'), findsOneWidget);
    },
  );

  testWidgets(
    'PageCurlView yields vertical swipes to parent GestureDetector while handling horizontal curls',
    (tester) async {
      int verticalToggleCount = 0;
      late PageCurlController controller;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragEnd: (details) {
                  if (details.primaryVelocity != null &&
                      details.primaryVelocity!.abs() > 50) {
                    verticalToggleCount++;
                  }
                },
                child: _CurlTestHost(
                  onController: (c) => controller = c,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Vertical swipe -> must pass through to parent GestureDetector.
      await tester.fling(
        find.byType(PageCurlView),
        const Offset(0, -180),
        800,
      );
      await tester.pumpAndSettle();
      expect(verticalToggleCount, equals(1));
      expect(controller.currentPage, equals(0));

      // Horizontal swipe -> must curl page without triggering vertical toggle.
      await tester.dragFrom(const Offset(240, 300), const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(verticalToggleCount, equals(1));
      expect(controller.currentPage, equals(1));
    },
  );
}

class _CurlTestHost extends StatefulWidget {
  const _CurlTestHost({required this.onController});
  final ValueChanged<PageCurlController> onController;

  @override
  State<_CurlTestHost> createState() => _CurlTestHostState();
}

class _CurlTestHostState extends State<_CurlTestHost>
    with TickerProviderStateMixin {
  late final PageCurlController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PageCurlController(
      vsync: this,
      itemCount: 5,
      config: const PageCurlConfig(
        hotspotRatio: 0.5,
        dragCompletionThreshold: 0.22,
        flingVelocityThreshold: 380.0,
        enableClickToFlip: false,
      ),
    );
    widget.onController(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PageCurlView(
      controller: _controller,
      itemCount: 5,
      config: _controller.config,
      itemBuilder: (_, idx) => ColoredBox(
        color: Colors.white,
        child: Center(child: Text('Page $idx')),
      ),
    );
  }
}
