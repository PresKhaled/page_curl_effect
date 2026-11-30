import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../config/page_curl_config.dart';
import '../core/curl_axis.dart';
import '../core/page_curl_controller.dart';

/// A widget that wraps its [child] with gesture detection for the page
/// curl effect.
///
/// Uses a direction-aware [RawGestureDetector] so horizontal curls never steal
/// vertical drags from nested scrollables (such as code blocks or tables) and
/// immediately reject invalid directions (e.g. backward swipe on page 0).
class CurlGestureHandler extends StatelessWidget {
  /// Creates a [CurlGestureHandler].
  const CurlGestureHandler({
    required this.controller,
    required this.config,
    required this.child,
    super.key,
  });

  /// The page curl controller to forward gestures to.
  final PageCurlController controller;

  /// Master configuration (used for click-to-flip and axis settings).
  final PageCurlConfig config;

  /// The child widget to wrap.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Map<Type, GestureRecognizerFactory> gestures =
        <Type, GestureRecognizerFactory>{
      _CurlDragGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<_CurlDragGestureRecognizer>(
        () => _CurlDragGestureRecognizer(
          controller: controller,
          curlAxis: config.curlAxis,
        ),
        (_CurlDragGestureRecognizer instance) {
          instance
            ..controller = controller
            ..curlAxis = config.curlAxis;
        },
      ),
      if (config.enableClickToFlip)
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          () => TapGestureRecognizer(),
          (TapGestureRecognizer instance) {
            instance.onTapUp = _onTapUp;
          },
        ),
    };

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: gestures,
      child: child,
    );
  }

  void _onTapUp(TapUpDetails details) {
    final pos = details.localPosition;
    final width = controller.pageSize.width;
    final isRtl = controller.textDirection == TextDirection.rtl;

    if (pos.dx >= width / 2) {
      isRtl ? controller.flipBackward() : controller.flipForward();
    } else {
      isRtl ? controller.flipForward() : controller.flipBackward();
    }
  }
}

/// Custom [OneSequenceGestureRecognizer] that claims gestures only once intent
/// along [curlAxis] is confirmed past touch slop and [controller.canStartDrag]
/// succeeds, yielding cleanly to nested vertical/horizontal scrollables.
class _CurlDragGestureRecognizer extends OneSequenceGestureRecognizer {
  _CurlDragGestureRecognizer({
    required this.controller,
    required this.curlAxis,
  });

  PageCurlController controller;
  CurlAxis curlAxis;

  int? _activePointer;
  Offset? _downGlobalPosition;
  Offset? _downLocalPosition;
  bool _accepted = false;
  VelocityTracker? _velocityTracker;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    _downGlobalPosition = event.position;
    _downLocalPosition = event.localPosition;
    _accepted = false;
    _velocityTracker = VelocityTracker.withKind(event.kind);
    _velocityTracker!.addPosition(event.timeStamp, event.position);
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;

    if (event is PointerMoveEvent) {
      _velocityTracker?.addPosition(event.timeStamp, event.position);

      if (_accepted) {
        controller.onDragUpdate(event.localPosition);
        return;
      }

      final Offset startGlobal = _downGlobalPosition!;
      final Offset startLocal = _downLocalPosition!;
      final Offset delta = event.position - startGlobal;
      final double slop = gestureSettings?.touchSlop ?? kTouchSlop;

      if (curlAxis == CurlAxis.vertical) {
        if (delta.dx.abs() >= slop && delta.dx.abs() > delta.dy.abs() * 1.1) {
          _rejectPointer(event.pointer);
          return;
        }
        if (delta.dy.abs() >= slop) {
          if (controller.canStartDrag(startLocal, delta)) {
            resolve(GestureDisposition.accepted);
            _accepted = true;
            controller.onDragStartWithDelta(
              startLocal,
              event.localPosition,
              delta,
            );
          } else {
            _rejectPointer(event.pointer);
          }
        }
      } else if (curlAxis == CurlAxis.both) {
        if (delta.distance >= slop) {
          if (controller.canStartDrag(startLocal, delta)) {
            resolve(GestureDisposition.accepted);
            _accepted = true;
            controller.onDragStartWithDelta(
              startLocal,
              event.localPosition,
              delta,
            );
          } else {
            _rejectPointer(event.pointer);
          }
        }
      } else {
        // Horizontal or horizontalWithVerticalElasticity
        if (delta.dy.abs() >= slop && delta.dy.abs() > delta.dx.abs() * 1.1) {
          _rejectPointer(event.pointer);
          return;
        }
        if (delta.dx.abs() >= slop) {
          if (controller.canStartDrag(startLocal, delta)) {
            resolve(GestureDisposition.accepted);
            _accepted = true;
            controller.onDragStartWithDelta(
              startLocal,
              event.localPosition,
              delta,
            );
          } else {
            _rejectPointer(event.pointer);
          }
        }
      }
    } else if (event is PointerUpEvent) {
      final Velocity velocity =
          _velocityTracker?.getVelocity() ?? Velocity.zero;
      final bool wasAccepted = _accepted;
      if (!wasAccepted) {
        resolve(GestureDisposition.rejected);
      }
      _reset(event.pointer);
      if (wasAccepted) {
        controller.onDragEnd(velocity: velocity.pixelsPerSecond);
      }
    } else if (event is PointerCancelEvent) {
      final bool wasAccepted = _accepted;
      if (!wasAccepted) {
        resolve(GestureDisposition.rejected);
      }
      _reset(event.pointer);
      if (wasAccepted) {
        controller.onDragCancel();
      }
    }
  }

  void _rejectPointer(int pointer) {
    resolve(GestureDisposition.rejected);
    _reset(pointer);
  }

  void _reset(int pointer) {
    stopTrackingPointer(pointer);
    _activePointer = null;
    _downGlobalPosition = null;
    _downLocalPosition = null;
    _accepted = false;
    _velocityTracker = null;
  }

  @override
  void acceptGesture(int pointer) {
    // Wait until movement threshold decides direction unless already accepted.
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _activePointer) {
      final bool wasAccepted = _accepted;
      _reset(pointer);
      if (wasAccepted) {
        controller.onDragCancel();
      }
    }
  }

  @override
  String get debugDescription => 'curlDrag';

  @override
  void didStopTrackingLastPointer(int pointer) {}
}
