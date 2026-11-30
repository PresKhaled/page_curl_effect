import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../config/page_curl_config.dart';
import '../core/page_curl_physics.dart';
import '../effects/shadow/curl_shadow_painter.dart';

/// A [CustomPainter] that renders the page curl effect for a single frame.
///
/// ### Rendering Pipeline (per frame)
///
/// 1. Clip to page bounds (`0, 0, size.width, size.height`).
/// 2. **Under-page**: Draw the next/previous page image at full size, then
///    paint the drop shadow cast onto the exposed under-page along the fold.
/// 3. **Flat region**: Clip the current page to the uncurled half-plane
///    and draw it.
/// 4. **Curled region**: Reflect the curled half-plane across the fold line
///    to show the folded-back sheet with subtle paper shading and a crease
///    edge shadow strictly clipped to the curled flap.
class PageCurlPainter extends CustomPainter {
  /// Creates a [PageCurlPainter].
  PageCurlPainter({
    required this.currentPageImage,
    required this.underPageImage,
    required this.touchPoint,
    required this.cornerOrigin,
    required this.config,
    required this.pixelRatio,
    super.repaint,
  });

  /// The rasterised image of the page currently being curled.
  final ui.Image currentPageImage;

  /// The rasterised image of the page underneath (next or previous page).
  final ui.Image underPageImage;

  /// The current touch / animation position in logical coordinates.
  final Offset touchPoint;

  /// The corner of the page from which the curl originates.
  final Offset cornerOrigin;

  /// Master configuration.
  final PageCurlConfig config;

  /// The device pixel ratio used during rasterisation.
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final pageBounds = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.save();
    canvas.clipRect(pageBounds);

    final foldLine = PageCurlPhysics.computeFoldLine(cornerOrigin, touchPoint);

    if (foldLine == null) {
      _drawImage(canvas, currentPageImage, size);
      canvas.restore();
      return;
    }

    final curlDepth = PageCurlPhysics.computeCurlDepth(
      cornerOrigin,
      touchPoint,
      size,
    );

    final flatClip = PageCurlPhysics.computeFlatClipPath(
      size,
      foldLine,
      cornerOrigin,
    );
    final curlClip = PageCurlPhysics.computeCurlClipPath(
      size,
      foldLine,
      cornerOrigin,
    );

    // -----------------------------------------------------------------------
    // Step 1: Under-page + drop shadow cast onto the exposed under-page.
    // -----------------------------------------------------------------------
    _drawImage(canvas, underPageImage, size);

    canvas.save();
    canvas.clipPath(curlClip);
    CurlShadowPainter.paintBaseShadow(
      canvas: canvas,
      foldLine: foldLine,
      curlDepth: curlDepth,
      pageSize: size,
      config: config,
    );
    canvas.restore();

    // -----------------------------------------------------------------------
    // Step 2: Flat (uncurled) portion of the current page + soft shadow under
    // the hovering curled flap.
    // -----------------------------------------------------------------------
    canvas.save();
    canvas.clipPath(flatClip);
    _drawImage(canvas, currentPageImage, size);
    CurlShadowPainter.paintEdgeShadow(
      canvas: canvas,
      foldLine: foldLine,
      curlDepth: curlDepth,
      pageSize: size,
      config: config,
    );
    canvas.restore();

    // -----------------------------------------------------------------------
    // Step 3: Curled (folded-back) portion with paper translucency & crease.
    // -----------------------------------------------------------------------
    final reflectionMatrix = PageCurlPhysics.computeReflectionMatrix(foldLine);
    final reflectedCurlClip = curlClip.transform(reflectionMatrix.storage);

    canvas.save();
    canvas.clipPath(reflectedCurlClip);

    // Soft shadow under/inside the curled back flap along the fold edge,
    // plus the mirrored page content.
    canvas.save();
    canvas.transform(reflectionMatrix.storage);
    _drawImage(canvas, currentPageImage, size);

    final maskAlpha =
        (config.foldBackMaskAlpha * (0.28 + 0.42 * curlDepth)).clamp(0.0, 0.48);
    if (maskAlpha > 0.01) {
      canvas.drawRect(
        pageBounds,
        Paint()..color = Color.fromRGBO(0, 0, 0, maskAlpha),
      );
    }
    canvas.restore();

    CurlShadowPainter.paintEdgeShadow(
      canvas: canvas,
      foldLine: foldLine,
      curlDepth: curlDepth,
      pageSize: size,
      config: config,
    );

    canvas.restore();
    canvas.restore();
  }

  void _drawImage(Canvas canvas, ui.Image image, Size size) {
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant PageCurlPainter oldDelegate) {
    return touchPoint != oldDelegate.touchPoint ||
        cornerOrigin != oldDelegate.cornerOrigin ||
        currentPageImage != oldDelegate.currentPageImage ||
        underPageImage != oldDelegate.underPageImage;
  }
}
