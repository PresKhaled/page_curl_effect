import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../config/page_curl_config.dart';
import '../core/curl_direction.dart';
import '../core/curl_state.dart';
import '../core/page_curl_controller.dart';
import '../gesture/curl_gesture_handler.dart';
import '../rendering/page_curl_painter.dart';
import '../rendering/widget_rasterizer.dart';

/// A widget that displays pages with a realistic page curl (flip) effect.
class PageCurlView extends StatefulWidget {
  /// Creates a [PageCurlView].
  const PageCurlView({
    required this.itemCount,
    required this.itemBuilder,
    this.config = const PageCurlConfig(),
    this.controller,
    this.onPageChanged,
    this.initialPage = 0,
    super.key,
  });

  /// Total number of pages.
  final int itemCount;

  /// Builder for individual page widgets.
  final IndexedWidgetBuilder itemBuilder;

  /// Master configuration for the curl effect.
  final PageCurlConfig config;

  /// Optional external controller. If not provided, an internal one
  /// is created and managed automatically.
  final PageCurlController? controller;

  /// Called when the current page changes.
  final ValueChanged<int>? onPageChanged;

  /// The page to display initially.
  final int initialPage;

  @override
  State<PageCurlView> createState() => _PageCurlViewState();
}

class _PageCurlViewState extends State<PageCurlView>
    with TickerProviderStateMixin {
  late PageCurlController _controller;
  bool _ownsController = false;

  final _currentPageBoundaryKey = GlobalKey();
  final _underPageBoundaryKey = GlobalKey();

  ui.Image? _currentPageImage;
  ui.Image? _underPageImage;

  bool _captureScheduled = false;
  bool _captureInFlight = false;
  int _captureEpoch = 0;

  int _lastKnownPage = -1;
  CurlDirection? _capturedDirection;
  int? _capturedPage;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  @override
  void didUpdateWidget(covariant PageCurlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _disposeControllerIfOwned();
      _disposeImages();
      _initController();
    } else {
      _controller.itemCount = widget.itemCount;
    }
  }

  @override
  void dispose() {
    _disposeControllerIfOwned();
    _disposeImages();
    super.dispose();
  }

  void _initController() {
    if (widget.controller != null) {
      _controller = widget.controller!;
      _controller.itemCount = widget.itemCount;
      _ownsController = false;
    } else {
      _controller = PageCurlController(
        vsync: this,
        config: widget.config,
        itemCount: widget.itemCount,
        initialPage: widget.initialPage,
        onPageChanged: _onPageChanged,
      );
      _ownsController = true;
    }

    _lastKnownPage = _controller.currentPage;
    _controller.stateChangeNotifier.addListener(_onControllerStateChanged);
  }

  void _disposeControllerIfOwned() {
    _controller.stateChangeNotifier.removeListener(_onControllerStateChanged);
    if (_ownsController) {
      _controller.dispose();
    }
  }

  void _disposeImages() {
    _captureEpoch++;
    _currentPageImage?.dispose();
    _currentPageImage = null;
    _underPageImage?.dispose();
    _underPageImage = null;
    _capturedDirection = null;
    _capturedPage = null;
  }

  void _onPageChanged(int page) {
    _disposeImages();
    widget.onPageChanged?.call(page);
    if (mounted) setState(() {});
  }

  void _onControllerStateChanged() {
    if (!mounted) return;

    final int currentPage = _controller.currentPage;
    final CurlState curlState = _controller.state;
    final CurlDirection direction = _controller.direction;

    if (currentPage != _lastKnownPage) {
      _lastKnownPage = currentPage;
      _disposeImages();
    }

    if (curlState == CurlState.idle) {
      // Release rasterized GPU images when idle so the next curl always
      // reflects the latest page content, highlights, and direction.
      if (_hasValidImages || _captureScheduled || _captureInFlight) {
        _disposeImages();
      }
      setState(() {});
      return;
    }

    // Active (dragging or animating): ensure images are captured for this
    // exact (currentPage, direction) pair.
    final bool needsCapture = !_hasValidImages ||
        _capturedPage != currentPage ||
        _capturedDirection != direction;

    if (needsCapture) {
      if (_hasValidImages) {
        _disposeImages();
      }
      if (!_captureScheduled && !_captureInFlight) {
        _scheduleCaptureAfterFrame();
      }
    }

    setState(() {});
  }

  void _scheduleCaptureAfterFrame() {
    _captureScheduled = true;
    final int scheduledEpoch = _captureEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _captureScheduled = false;
      if (!mounted || scheduledEpoch != _captureEpoch) return;
      if (_controller.state == CurlState.idle) return;
      _capturePages(scheduledEpoch);
    });
  }

  Future<void> _capturePages(int epoch) async {
    final currentBoundary =
        _currentPageBoundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    final underBoundary =
        _underPageBoundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;

    if (currentBoundary == null || underBoundary == null) return;

    _captureInFlight = true;
    final int targetPage = _controller.currentPage;
    final CurlDirection targetDirection = _controller.direction;
    final double rawRatio = MediaQuery.devicePixelRatioOf(context);
    final double ratio = math.min(rawRatio, 2.0);

    try {
      final results = await Future.wait([
        WidgetRasterizer.capture(currentBoundary, pixelRatio: ratio),
        WidgetRasterizer.capture(underBoundary, pixelRatio: ratio),
      ]);

      if (!mounted ||
          epoch != _captureEpoch ||
          _controller.state == CurlState.idle ||
          _controller.currentPage != targetPage ||
          _controller.direction != targetDirection) {
        results[0]?.dispose();
        results[1]?.dispose();
        return;
      }

      _currentPageImage?.dispose();
      _underPageImage?.dispose();
      _currentPageImage = results[0];
      _underPageImage = results[1];
      _capturedPage = targetPage;
      _capturedDirection = targetDirection;

      setState(() {});
    } finally {
      _captureInFlight = false;
    }
  }

  int _computeUnderPageIndex() {
    if (widget.itemCount <= 0) return 0;
    final currentPage = _controller.currentPage.clamp(0, widget.itemCount - 1);
    return _controller.direction == CurlDirection.forward
        ? (currentPage + 1).clamp(0, widget.itemCount - 1)
        : (currentPage - 1).clamp(0, widget.itemCount - 1);
  }

  bool get _hasValidImages =>
      _currentPageImage != null && _underPageImage != null;

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount <= 0) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return const SizedBox.shrink();
        }
        if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
          return const SizedBox.shrink();
        }

        final size = Size(constraints.maxWidth, constraints.maxHeight);
        _controller.setPageSize(size);
        _controller.setTextDirection(Directionality.of(context));

        final currentPage =
            _controller.currentPage.clamp(0, widget.itemCount - 1);
        final isActive = _controller.state != CurlState.idle;
        final underPageIndex = _computeUnderPageIndex();
        final showOverlay = isActive && _hasValidImages;

        return CurlGestureHandler(
          controller: _controller,
          config: widget.config,
          child: Stack(
            children: [
              // Under-page painted beneath current page only while a curl is
              // active so RepaintBoundary can be rasterized without keeping
              // an extra hidden page alive (or duplicating keys) while idle.
              if (isActive && underPageIndex != currentPage)
                Positioned.fill(
                  child: RepaintBoundary(
                    key: _underPageBoundaryKey,
                    child: widget.itemBuilder(context, underPageIndex),
                  ),
                ),

              // Current page on top.
              Positioned.fill(
                child: RepaintBoundary(
                  key: _currentPageBoundaryKey,
                  child: widget.itemBuilder(context, currentPage),
                ),
              ),

              // Curl effect overlay — driven directly by touchPointNotifier
              // so drag/animation frames repaint only the CustomPaint canvas
              // without rebuilding the EPUB page widget trees.
              if (showOverlay)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<Offset>(
                      valueListenable: _controller.touchPointNotifier,
                      builder: (context, touchPoint, _) {
                        return CustomPaint(
                          painter: PageCurlPainter(
                            currentPageImage: _currentPageImage!,
                            underPageImage: _underPageImage!,
                            touchPoint: touchPoint,
                            cornerOrigin: _controller.cornerOrigin,
                            config: widget.config,
                            pixelRatio: MediaQuery.devicePixelRatioOf(context),
                            repaint: _controller.touchPointNotifier,
                          ),
                          size: size,
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
