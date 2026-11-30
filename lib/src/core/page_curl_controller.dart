import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../config/page_curl_config.dart';
import 'curl_axis.dart';
import 'curl_direction.dart';
import 'curl_state.dart';
import 'page_curl_physics.dart';

/// Signature for callbacks triggered when a page flip starts.
typedef OnFlipStart = void Function(int currentPage, CurlDirection direction);

/// Signature for callbacks triggered when a page flip completes.
typedef OnFlipEnd = void Function(int newPage);

/// Orchestrates the page curl state machine and animation lifecycle.
///
/// Extends Flutter's [PageController] so that **one controller instance**
/// can serve both navigation modes of an EPUB / book reader.
class PageCurlController extends PageController {
  /// Creates a [PageCurlController].
  PageCurlController({
    required TickerProvider vsync,
    required this.config,
    required this.itemCount,
    super.initialPage = 0,
    super.keepPage = true,
    super.viewportFraction = 1.0,
    this.onFlipStart,
    this.onFlipEnd,
    this.onPageChanged,
  }) : _currentPage = initialPage {
    _animationController = AnimationController(
      vsync: vsync,
      duration: config.animationDuration,
    )..addStatusListener(_onAnimationStatusChanged);
  }

  // ---------------------------------------------------------------------------
  // Configuration
  // ---------------------------------------------------------------------------

  /// Master configuration for the curl effect.
  final PageCurlConfig config;

  /// Total number of pages managed by this controller.
  int itemCount;

  // ---------------------------------------------------------------------------
  // Callbacks
  // ---------------------------------------------------------------------------

  /// Called when a curl flip gesture or animation begins (curl mode only).
  final OnFlipStart? onFlipStart;

  /// Called when a curl flip animation completes (curl mode only).
  final OnFlipEnd? onFlipEnd;

  /// Called when the current page index changes.
  final ValueChanged<int>? onPageChanged;

  // ---------------------------------------------------------------------------
  // State — Public (curl-specific)
  // ---------------------------------------------------------------------------

  /// The current integer page index.
  int get currentPage => _currentPage;
  int _currentPage;

  /// The current state of the curl lifecycle (meaningful in curl mode only).
  CurlState get state => _state;
  CurlState _state = CurlState.idle;

  /// The direction of the active curl (valid only when [state] ≠ [CurlState.idle]).
  CurlDirection get direction => _direction;
  CurlDirection _direction = CurlDirection.forward;

  /// The corner from which the current curl originates.
  Offset get cornerOrigin => _cornerOrigin;
  Offset _cornerOrigin = Offset.zero;

  /// Notifier for the current virtual touch point — consumed by [PageCurlPainter].
  ValueNotifier<Offset> get touchPointNotifier => _touchPointNotifier;
  final ValueNotifier<Offset> _touchPointNotifier = ValueNotifier<Offset>(
    Offset.zero,
  );

  /// Notifier fired on lifecycle/state/page transitions (such as [jumpToPage],
  /// drag start, or animation completion) so [PageCurlView] updates cleanly
  /// without rebuilding the widget tree on every drag frame.
  ValueNotifier<int> get stateChangeNotifier => _stateChangeNotifier;
  final ValueNotifier<int> _stateChangeNotifier = ValueNotifier<int>(0);

  /// The [Animation] driving the current automatic curl flip.
  Animation<double> get animation => _animationController;

  // ---------------------------------------------------------------------------
  // State — Private (curl-specific)
  // ---------------------------------------------------------------------------

  late final AnimationController _animationController;

  /// Touch position when the drag was released (start of auto-animation).
  Offset _releasePoint = Offset.zero;

  /// The target touch point for the current animation.
  Offset _animationTarget = Offset.zero;

  /// Initial touch position when a drag started (for delta-based peeling).
  Offset? _dragStartPosition;

  /// Whether touch coordinates map 1:1 to [touchPointNotifier] (near corner)
  /// or use scaled delta mapping from [_cornerOrigin] (mid-page swipe).
  bool _useDirectTouch = true;

  /// Cached page size — set externally by [PageCurlView] on layout.
  Size _pageSize = Size.zero;

  /// The current page size. Returns [Size.zero] if not yet set.
  Size get pageSize => _pageSize;

  bool _disposed = false;
  TextDirection _textDirection = TextDirection.ltr;

  /// The text direction of the parent widget, used to correctly map RTL gestures.
  TextDirection get textDirection => _textDirection;

  // ---------------------------------------------------------------------------
  // PageController overrides
  // ---------------------------------------------------------------------------

  @override
  int get initialPage => _currentPage;

  @override
  double? get page {
    if (hasClients && positions.length == 1) {
      return super.page;
    }
    return _currentPage.toDouble();
  }

  @override
  void jumpToPage(int page) {
    if (_disposed) return;
    if (page < 0 || page >= itemCount) return;

    if (_state != CurlState.idle) {
      _animationController
        ..stop()
        ..removeListener(_onAnimationTick)
        ..reset();
      _state = CurlState.idle;
    }

    _currentPage = page;
    onPageChanged?.call(_currentPage);
    _notifyStateChanged();

    if (hasClients) {
      super.jumpToPage(page);
    }
  }

  @override
  Future<void> animateToPage(
    int page, {
    required Duration duration,
    required Curve curve,
  }) async {
    if (_disposed) return;
    if (hasClients) {
      await super.animateToPage(page, duration: duration, curve: curve);
    } else {
      jumpToPage(page);
    }
  }

  @override
  Future<void> nextPage({
    required Duration duration,
    required Curve curve,
  }) async {
    if (_disposed) return;
    if (hasClients) {
      await super.nextPage(duration: duration, curve: curve);
    } else {
      flipForward();
    }
  }

  @override
  Future<void> previousPage({
    required Duration duration,
    required Curve curve,
  }) async {
    if (_disposed) return;
    if (hasClients) {
      await super.previousPage(duration: duration, curve: curve);
    } else {
      flipBackward();
    }
  }

  // ---------------------------------------------------------------------------
  // ScrollController hooks — bidirectional sync with PageView
  // ---------------------------------------------------------------------------

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    position.addListener(_syncFromScrollPosition);
  }

  @override
  void detach(ScrollPosition position) {
    position.removeListener(_syncFromScrollPosition);
    super.detach(position);
  }

  void _syncFromScrollPosition() {
    if (_disposed || itemCount <= 0) return;
    if (!hasClients || positions.length != 1) return;
    final rawPage = super.page;
    if (rawPage == null) return;
    final newPage = rawPage.round().clamp(0, itemCount - 1);
    if (newPage != _currentPage) {
      _currentPage = newPage;
      onPageChanged?.call(_currentPage);
    }
  }

  // ---------------------------------------------------------------------------
  // Public API — Page Size & Direction (curl mode)
  // ---------------------------------------------------------------------------

  /// Updates the known page size. Must be called whenever the layout changes.
  void setPageSize(Size size) {
    if (_disposed) return;
    _pageSize = size;
  }

  /// Updates the text direction context dynamically.
  void setTextDirection(TextDirection direction) {
    if (_disposed) return;
    _textDirection = direction;
  }

  // ---------------------------------------------------------------------------
  // Public API — Drag Lifecycle (curl mode)
  // ---------------------------------------------------------------------------

  /// Checks whether a drag starting at [startPosition] moving by [delta]
  /// can initiate a valid page curl in the corresponding direction.
  bool canStartDrag(Offset startPosition, Offset delta) {
    if (_disposed || _state != CurlState.idle || _pageSize == Size.zero) {
      return false;
    }
    if (!PageCurlPhysics.isInHotspot(
      startPosition,
      _pageSize,
      config.hotspotRatio,
      config.curlAxis,
    )) {
      return false;
    }
    final dir = _resolveDirectionForDelta(delta);
    return _canFlip(dir);
  }

  /// Starts a curl gesture using the pointer's initial [startPosition],
  /// [currentPosition], and initial movement [delta].
  ///
  /// Determining the flip direction from [delta] (rather than solely from which
  /// half of the screen was touched) enables natural swiping from anywhere on
  /// the page in both LTR and RTL reading modes.
  bool onDragStartWithDelta(
    Offset startPosition,
    Offset currentPosition,
    Offset delta,
  ) {
    if (_disposed || _state != CurlState.idle || _pageSize == Size.zero) {
      return false;
    }
    if (!PageCurlPhysics.isInHotspot(
      startPosition,
      _pageSize,
      config.hotspotRatio,
      config.curlAxis,
    )) {
      return false;
    }

    final CurlDirection newDirection = _resolveDirectionForDelta(delta);
    if (!_canFlip(newDirection)) return false;

    final Offset corner =
        _resolveCornerForDirection(startPosition, newDirection);

    _direction = newDirection;
    _cornerOrigin = corner;
    _dragStartPosition = startPosition;
    _useDirectTouch = _isNearCornerEdge(startPosition, corner);
    _state = CurlState.dragging;

    _touchPointNotifier.value = _mapPositionToVirtualTouch(currentPosition);
    onFlipStart?.call(_currentPage, _direction);
    _notifyStateChanged();
    return true;
  }

  /// Legacy drag start anchored by nearest corner to [position].
  bool onDragStart(Offset position) {
    if (_disposed) return false;
    if (_state != CurlState.idle) return false;
    if (_pageSize == Size.zero) return false;

    if (!PageCurlPhysics.isInHotspot(
      position,
      _pageSize,
      config.hotspotRatio,
      config.curlAxis,
    )) {
      return false;
    }

    final corner = PageCurlPhysics.nearestCorner(position, _pageSize);
    final CurlDirection newDirection;
    final isRtl = _textDirection == TextDirection.rtl;

    if (config.curlAxis == CurlAxis.vertical) {
      final isBottom = corner.dy >= _pageSize.height / 2;
      newDirection = isBottom ? CurlDirection.forward : CurlDirection.backward;
    } else {
      final isRight = corner.dx >= _pageSize.width / 2;
      if (isRtl) {
        newDirection = isRight ? CurlDirection.backward : CurlDirection.forward;
      } else {
        newDirection = isRight ? CurlDirection.forward : CurlDirection.backward;
      }
    }

    if (!_canFlip(newDirection)) return false;

    _direction = newDirection;
    _cornerOrigin = corner;
    _dragStartPosition = position;
    _useDirectTouch = true;
    _state = CurlState.dragging;
    _touchPointNotifier.value = position;

    onFlipStart?.call(_currentPage, _direction);
    _notifyStateChanged();
    return true;
  }

  /// Called on each drag update with the new [position].
  void onDragUpdate(Offset position) {
    if (_disposed) return;
    if (_state != CurlState.dragging) return;

    _touchPointNotifier.value = _mapPositionToVirtualTouch(position);
  }

  /// Called when the drag gesture ends.
  ///
  /// [velocity] is the fling velocity in logical pixels/second.
  void onDragEnd({Offset velocity = Offset.zero}) {
    if (_disposed) return;
    if (_state != CurlState.dragging) return;

    _releasePoint = _touchPointNotifier.value;

    final shouldComplete = _shouldCompleteFlip(velocity);

    if (shouldComplete) {
      _animationTarget = PageCurlPhysics.computeFlipCompletionTarget(
        _cornerOrigin,
        _pageSize,
        config.curlAxis,
      );
      _state = CurlState.animatingForward;
      _animationController.duration = config.animationDuration;
      _animationController.forward(from: 0);
    } else {
      _animationTarget = _cornerOrigin;
      _state = CurlState.animatingBackward;
      _animationController.duration = config.animationDuration;
      _animationController.forward(from: 0);
    }

    _animationController.addListener(_onAnimationTick);
    _notifyStateChanged();
  }

  /// Cancels an active drag gracefully by snapping back to [_cornerOrigin].
  void onDragCancel() {
    if (_disposed || _state != CurlState.dragging) return;
    onDragEnd(velocity: Offset.zero);
  }

  // ---------------------------------------------------------------------------
  // Public API — Programmatic Curl Flip
  // ---------------------------------------------------------------------------

  /// Programmatically flips to the next page with a curl animation.
  void flipForward() {
    if (_disposed) return;
    if (_state != CurlState.idle) return;
    if (_pageSize == Size.zero) return;
    if (!_canFlip(CurlDirection.forward)) return;

    _direction = CurlDirection.forward;
    if (config.curlAxis == CurlAxis.vertical) {
      _cornerOrigin = Offset(_pageSize.width, _pageSize.height);
      _releasePoint = Offset(_pageSize.width * 0.9, _pageSize.height * 0.7);
    } else {
      if (_textDirection == TextDirection.rtl) {
        _cornerOrigin = Offset(0, _pageSize.height);
        _releasePoint = Offset(_pageSize.width * 0.2, _pageSize.height * 0.9);
      } else {
        _cornerOrigin = Offset(_pageSize.width, _pageSize.height);
        _releasePoint = Offset(_pageSize.width * 0.8, _pageSize.height * 0.9);
      }
    }
    _animationTarget = PageCurlPhysics.computeFlipCompletionTarget(
      _cornerOrigin,
      _pageSize,
      config.curlAxis,
    );
    _state = CurlState.animatingForward;

    onFlipStart?.call(_currentPage, _direction);
    _notifyStateChanged();

    _animationController
      ..duration = config.animationDuration
      ..addListener(_onAnimationTick)
      ..forward(from: 0);
  }

  /// Programmatically flips to the previous page with a curl animation.
  void flipBackward() {
    if (_disposed) return;
    if (_state != CurlState.idle) return;
    if (_pageSize == Size.zero) return;
    if (!_canFlip(CurlDirection.backward)) return;

    _direction = CurlDirection.backward;
    if (config.curlAxis == CurlAxis.vertical) {
      _cornerOrigin = const Offset(0, 0);
      _releasePoint = Offset(_pageSize.width * 0.1, _pageSize.height * 0.3);
    } else {
      if (_textDirection == TextDirection.rtl) {
        _cornerOrigin = Offset(_pageSize.width, _pageSize.height);
        _releasePoint = Offset(_pageSize.width * 0.8, _pageSize.height * 0.9);
      } else {
        _cornerOrigin = Offset(0, _pageSize.height);
        _releasePoint = Offset(_pageSize.width * 0.2, _pageSize.height * 0.9);
      }
    }
    _animationTarget = PageCurlPhysics.computeFlipCompletionTarget(
      _cornerOrigin,
      _pageSize,
      config.curlAxis,
    );
    _state = CurlState.animatingForward;

    onFlipStart?.call(_currentPage, _direction);
    _notifyStateChanged();

    _animationController
      ..duration = config.animationDuration
      ..addListener(_onAnimationTick)
      ..forward(from: 0);
  }

  // ---------------------------------------------------------------------------
  // Disposal
  // ---------------------------------------------------------------------------

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _animationController
      ..removeListener(_onAnimationTick)
      ..removeStatusListener(_onAnimationStatusChanged)
      ..dispose();
    _touchPointNotifier.dispose();
    _stateChangeNotifier.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Private — Helpers & Animation
  // ---------------------------------------------------------------------------

  void _notifyStateChanged() {
    if (!_disposed) {
      _stateChangeNotifier.value++;
    }
  }

  CurlDirection _resolveDirectionForDelta(Offset delta) {
    if (config.curlAxis == CurlAxis.vertical) {
      return delta.dy < 0 ? CurlDirection.forward : CurlDirection.backward;
    }
    final bool isRtl = _textDirection == TextDirection.rtl;
    if (delta.dx < 0) {
      return isRtl ? CurlDirection.backward : CurlDirection.forward;
    } else {
      return isRtl ? CurlDirection.forward : CurlDirection.backward;
    }
  }

  Offset _resolveCornerForDirection(
    Offset startPosition,
    CurlDirection dir,
  ) {
    if (config.curlAxis == CurlAxis.vertical) {
      final double xCorner =
          startPosition.dx < _pageSize.width / 2 ? 0.0 : _pageSize.width;
      final double yCorner =
          dir == CurlDirection.forward ? _pageSize.height : 0.0;
      return Offset(xCorner, yCorner);
    }

    final bool isRtl = _textDirection == TextDirection.rtl;
    final double yCorner =
        startPosition.dy < _pageSize.height / 2 ? 0.0 : _pageSize.height;
    final bool peelFromLeftEdge = isRtl
        ? (dir == CurlDirection.forward)
        : (dir == CurlDirection.backward);
    return Offset(peelFromLeftEdge ? 0.0 : _pageSize.width, yCorner);
  }

  bool _isNearCornerEdge(Offset startPosition, Offset corner) {
    if (config.curlAxis == CurlAxis.vertical) {
      return (startPosition.dy - corner.dy).abs() <= _pageSize.height * 0.16;
    }
    return (startPosition.dx - corner.dx).abs() <= _pageSize.width * 0.16;
  }

  Offset _mapPositionToVirtualTouch(Offset position) {
    if (_useDirectTouch || _dragStartPosition == null) {
      return PageCurlPhysics.constrainTouchPoint(
        position,
        _cornerOrigin,
        _pageSize,
        config.curlAxis,
        verticalElasticityRatio: config.verticalElasticityRatio,
      );
    }

    final double dx = position.dx - _dragStartPosition!.dx;
    final double dy = position.dy - _dragStartPosition!.dy;

    final Offset rawMapped;
    if (config.curlAxis == CurlAxis.vertical) {
      final double availableSpan = math.max(
        _cornerOrigin.dy == 0.0
            ? _pageSize.height - _dragStartPosition!.dy
            : _dragStartPosition!.dy,
        _pageSize.height * 0.35,
      );
      final double gain =
          (_pageSize.height * 1.4 / availableSpan).clamp(1.35, 2.4);
      rawMapped = Offset(
        _cornerOrigin.dx + dx,
        _cornerOrigin.dy + dy * gain,
      );
    } else {
      final double availableSpan = math.max(
        _cornerOrigin.dx == 0.0
            ? _pageSize.width - _dragStartPosition!.dx
            : _dragStartPosition!.dx,
        _pageSize.width * 0.35,
      );
      final double gain =
          (_pageSize.width * 1.4 / availableSpan).clamp(1.35, 2.4);
      rawMapped = Offset(
        _cornerOrigin.dx + dx * gain,
        _cornerOrigin.dy + dy,
      );
    }

    return PageCurlPhysics.constrainTouchPoint(
      rawMapped,
      _cornerOrigin,
      _pageSize,
      config.curlAxis,
      verticalElasticityRatio: config.verticalElasticityRatio,
    );
  }

  void _onAnimationTick() {
    if (_disposed) return;
    final t = _state == CurlState.animatingForward
        ? config.animationCurve.transform(_animationController.value)
        : config.snapBackCurve.transform(_animationController.value);

    _touchPointNotifier.value = PageCurlPhysics.interpolateTouchPoint(
      _releasePoint,
      _animationTarget,
      t,
    );
  }

  void _onAnimationStatusChanged(AnimationStatus status) {
    if (_disposed) return;
    if (status != AnimationStatus.completed) return;

    _animationController.removeListener(_onAnimationTick);

    if (_state == CurlState.animatingForward) {
      _state = CurlState.completed;
      if (_direction == CurlDirection.forward) {
        _currentPage++;
      } else {
        _currentPage--;
      }
      onFlipEnd?.call(_currentPage);
      onPageChanged?.call(_currentPage);
    }

    _state = CurlState.idle;
    _dragStartPosition = null;
    _animationController.reset();
    _notifyStateChanged();
  }

  bool _canFlip(CurlDirection direction) {
    if (direction == CurlDirection.forward) {
      return _currentPage < itemCount - 1;
    } else {
      return _currentPage > 0;
    }
  }

  /// Decides whether the flip should complete or snap back using signed
  /// projection onto the completion direction (`target - cornerOrigin`), which
  /// handles both LTR and RTL identically, plus normalized primary-axis drag
  /// progress.
  bool _shouldCompleteFlip(Offset velocity) {
    final target = PageCurlPhysics.computeFlipCompletionTarget(
      _cornerOrigin,
      _pageSize,
      config.curlAxis,
    );

    final double relevantVelocity;
    final double normalizedProgress;
    if (config.curlAxis == CurlAxis.vertical) {
      final double sign = (target.dy - _cornerOrigin.dy) >= 0 ? 1.0 : -1.0;
      relevantVelocity = velocity.dy * sign;
      normalizedProgress = _pageSize.height > 0
          ? (_touchPointNotifier.value.dy - _cornerOrigin.dy).abs() /
              _pageSize.height
          : 0.0;
    } else {
      final double sign = (target.dx - _cornerOrigin.dx) >= 0 ? 1.0 : -1.0;
      relevantVelocity = velocity.dx * sign;
      normalizedProgress = _pageSize.width > 0
          ? (_touchPointNotifier.value.dx - _cornerOrigin.dx).abs() /
              _pageSize.width
          : 0.0;
    }

    if (relevantVelocity > config.flingVelocityThreshold) return true;
    if (relevantVelocity < -config.flingVelocityThreshold) return false;

    return normalizedProgress >= config.dragCompletionThreshold;
  }
}
