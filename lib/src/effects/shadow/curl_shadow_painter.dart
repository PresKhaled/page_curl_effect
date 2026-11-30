import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../config/page_curl_config.dart';
import '../../core/page_curl_physics.dart';

/// Paints edge and base shadow gradients along the fold line during a
/// page curl.
///
/// - **Base Shadow**: Cast onto the revealed underlying page on the corner side
///   of the fold line.
/// - **Edge Shadow**: Cast along the fold crease onto the curled/flat side of
///   the fold line to accentuate the curved paper roll.
class CurlShadowPainter {
  const CurlShadowPainter._();

  /// Paints the **edge shadow** along the fold line onto the curled flap side.
  static void paintEdgeShadow({
    required Canvas canvas,
    required FoldLine foldLine,
    required double curlDepth,
    required Size pageSize,
    required PageCurlConfig config,
  }) {
    if (curlDepth < 0.01) return;

    final shadowConfig = config.shadowConfig;
    final diameter = curlDepth * pageSize.width * config.semiPerimeterRatio;
    final shadowWidth = shadowConfig.computeEdgeShadowWidth(diameter);

    if (shadowWidth < 1.0) return;

    // `foldLine.direction` is (-dy, dx)/len where (dx, dy) = touch - corner.
    // Rotating by -90° yields (direction.dy, -direction.dx) = (dx, dy)/len,
    // which points from the fold line into the curled flap / flat side.
    final normalX = foldLine.direction.dy;
    final normalY = -foldLine.direction.dx;

    final startPoint = foldLine.midpoint;
    final endPoint = Offset(
      startPoint.dx + normalX * shadowWidth,
      startPoint.dy + normalY * shadowWidth,
    );

    final startAlpha =
        (shadowConfig.edgeShadowStartAlpha * (0.4 + 0.6 * curlDepth))
            .clamp(0.0, 1.0);
    final endAlpha = shadowConfig.edgeShadowEndAlpha;

    final gradient = ui.Gradient.linear(startPoint, endPoint, [
      shadowConfig.edgeShadowStartColor.withValues(alpha: startAlpha),
      shadowConfig.edgeShadowEndColor.withValues(alpha: endAlpha),
    ]);

    final paint = Paint()
      ..shader = gradient
      ..style = PaintingStyle.fill;

    final stripPath = _buildShadowStrip(
      foldLine: foldLine,
      pageSize: pageSize,
      width: shadowWidth,
      normalX: normalX,
      normalY: normalY,
    );

    canvas.drawPath(stripPath, paint);
  }

  /// Paints the **base shadow** onto the underlying page beneath the lifted
  /// fold edge (extending into the corner side of the fold line).
  static void paintBaseShadow({
    required Canvas canvas,
    required FoldLine foldLine,
    required double curlDepth,
    required Size pageSize,
    required PageCurlConfig config,
  }) {
    if (curlDepth < 0.01) return;

    final shadowConfig = config.shadowConfig;
    final diameter = curlDepth * pageSize.width * config.semiPerimeterRatio;
    final shadowWidth = shadowConfig.computeBaseShadowWidth(diameter);

    if (shadowWidth < 1.0) return;

    // `(-direction.dy, direction.dx)` = (-dx, -dy)/len, pointing from the fold
    // line toward `cornerOrigin` onto the revealed under-page.
    final normalX = -foldLine.direction.dy;
    final normalY = foldLine.direction.dx;

    final startPoint = foldLine.midpoint;
    final endPoint = Offset(
      startPoint.dx + normalX * shadowWidth,
      startPoint.dy + normalY * shadowWidth,
    );

    final startAlpha =
        (shadowConfig.baseShadowStartAlpha * (0.4 + 0.6 * curlDepth))
            .clamp(0.0, 1.0);
    final endAlpha = shadowConfig.baseShadowEndAlpha;

    final gradient = ui.Gradient.linear(startPoint, endPoint, [
      shadowConfig.baseShadowStartColor.withValues(alpha: startAlpha),
      shadowConfig.baseShadowEndColor.withValues(alpha: endAlpha),
    ]);

    final paint = Paint()
      ..shader = gradient
      ..style = PaintingStyle.fill;

    final stripPath = _buildShadowStrip(
      foldLine: foldLine,
      pageSize: pageSize,
      width: shadowWidth,
      normalX: normalX,
      normalY: normalY,
    );

    canvas.drawPath(stripPath, paint);
  }

  static Path _buildShadowStrip({
    required FoldLine foldLine,
    required Size pageSize,
    required double width,
    required double normalX,
    required double normalY,
  }) {
    final halfDiag = pageSize.longestSide * 1.5;
    final dx = foldLine.direction.dx;
    final dy = foldLine.direction.dy;
    final mx = foldLine.midpoint.dx;
    final my = foldLine.midpoint.dy;

    final p1 = Offset(mx - dx * halfDiag, my - dy * halfDiag);
    final p2 = Offset(mx + dx * halfDiag, my + dy * halfDiag);

    final offsetX = normalX * width;
    final offsetY = normalY * width;

    return Path()
      ..moveTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p2.dx + offsetX, p2.dy + offsetY)
      ..lineTo(p1.dx + offsetX, p1.dy + offsetY)
      ..close();
  }
}
