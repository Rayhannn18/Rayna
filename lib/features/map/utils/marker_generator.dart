import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Helper to generate high-quality custom circular avatar markers for Google Maps,
/// optionally paired with a sleek speed indicator pill (`km/h`) below the avatar.
class MarkerGenerator {
  /// Cache generated markers to avoid redundant repaints
  static final Map<String, BitmapDescriptor> _cache = {};
  static const int _maxCacheEntries = 48;

  /// Generates a sleek circular avatar marker with a romantic border, drop shadow,
  /// and an optional speed badge (`e.g. "32 km/h"`) positioned below the avatar.
  static Future<BitmapDescriptor> createCustomAvatarMarker({
    String? imageUrl,
    required String label,
    required Color borderColor,
    Color backgroundColor = const Color(0xFFF8F6F2),
    Color textColor = const Color(0xFF252525),
    double size = 64.0,
    String? speedLabel,
  }) async {
    final normalizedSpeed = speedLabel?.trim() ?? '';
    final cacheKey =
        '$imageUrl-$label-${borderColor.toARGB32()}-$size-$normalizedSpeed';
    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!;
    }

    final hasSpeedBadge = normalizedSpeed.isNotEmpty;
    final double canvasWidth = hasSpeedBadge ? (size + 28.0) : size;
    final double avatarLeft = (canvasWidth - size) / 2;
    final double radius = size / 2;

    const double tipHeight = 9.0;
    final double speedBadgeHeight = hasSpeedBadge ? 22.0 : 0.0;
    final double speedBadgeGap = hasSpeedBadge ? 4.0 : 0.0;
    final double totalHeight =
        size + tipHeight + speedBadgeGap + speedBadgeHeight;

    final Offset center = Offset(avatarLeft + radius, radius);

    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);

    // 1. Draw soft drop shadow under marker
    final Path shadowPath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius - 2));
    canvas.drawShadow(
      shadowPath,
      Colors.black.withValues(alpha: 0.30),
      5.0,
      true,
    );

    // 2. Draw small bottom triangle pointer pointing to exact coordinate
    final Path pointerPath = Path()
      ..moveTo(center.dx - 6, size - 4)
      ..lineTo(center.dx, size + tipHeight)
      ..lineTo(center.dx + 6, size - 4)
      ..close();
    final Paint pointerPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(pointerPath, pointerPaint);

    // 3. Draw outer colored border ring
    final Paint borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(center, radius - 2, borderPaint);

    // 4. Draw white inner gap ring
    final Paint innerGapPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(center, radius - 5, innerGapPaint);

    // 5. Draw inner avatar circle or image
    final double contentRadius = radius - 7.5;
    ui.Image? loadedImage;

    if (imageUrl != null && imageUrl.isNotEmpty) {
      try {
        loadedImage = await _fetchAndDecodeImage(imageUrl);
      } catch (_) {
        loadedImage = null;
      }
    }

    if (loadedImage != null) {
      canvas.save();
      final Path clipPath = Path()
        ..addOval(Rect.fromCircle(center: center, radius: contentRadius));
      canvas.clipPath(clipPath);

      final Rect src = Rect.fromLTWH(
        0,
        0,
        loadedImage.width.toDouble(),
        loadedImage.height.toDouble(),
      );
      final Rect dst = Rect.fromCircle(center: center, radius: contentRadius);
      canvas.drawImageRect(loadedImage, src, dst, Paint()..isAntiAlias = true);
      canvas.restore();
    } else {
      final Paint bgPaint = Paint()
        ..color = backgroundColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, contentRadius, bgPaint);

      final textSpan = TextSpan(
        text: label.isNotEmpty
            ? label
                  .substring(0, label.length > 2 ? 2 : label.length)
                  .toUpperCase()
            : '♥',
        style: TextStyle(
          color: textColor,
          fontSize: contentRadius * 0.76,
          fontWeight: FontWeight.w700,
          fontFamily: 'Plus Jakarta Sans',
        ),
      );
      final textPainter = TextPainter(
        text: textSpan,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentRadius * 2);

      textPainter.paint(
        canvas,
        Offset(
          center.dx - (textPainter.width / 2),
          center.dy - (textPainter.height / 2),
        ),
      );
    }

    // 6. Optional Jagat-style glowing speed badge pill below the pin tip
    if (hasSpeedBadge) {
      final speedMatch = RegExp(r'\d+').firstMatch(normalizedSpeed);
      final parsedKmh = speedMatch != null
          ? int.tryParse(speedMatch.group(0)!) ?? 0
          : 0;
      final Color pillColor;
      if (parsedKmh >= 80) {
        pillColor = const Color(0xFFEF4444); // High speed red
      } else if (parsedKmh >= 60) {
        pillColor = const Color(0xFFF59E0B); // Fast amber
      } else {
        pillColor = const Color(0xFF22C55E); // Smooth Jagat green
      }

      final speedPainter = TextPainter(
        text: TextSpan(
          text: normalizedSpeed,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            fontFamily: 'Plus Jakarta Sans',
            letterSpacing: 0.15,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: canvasWidth - 8);

      final pillWidth = (speedPainter.width + 16.0).clamp(
        52.0,
        canvasWidth - 4,
      );
      final pillTop = size + tipHeight + speedBadgeGap;
      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          (canvasWidth - pillWidth) / 2,
          pillTop,
          pillWidth,
          speedBadgeHeight - 2,
        ),
        const Radius.circular(11),
      );

      // Soft outer glow matching speed color
      final glowPaint = Paint()
        ..color = pillColor.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawRRect(pillRect, glowPaint);

      // Vibrant solid pill body
      final pillPaint = Paint()
        ..color = pillColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawRRect(pillRect, pillPaint);

      // Crisp white rim for contrast on any map theme
      final pillBorderPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..isAntiAlias = true;
      canvas.drawRRect(pillRect, pillBorderPaint);

      speedPainter.paint(
        canvas,
        Offset(
          (canvasWidth - speedPainter.width) / 2,
          pillTop + ((speedBadgeHeight - 2) - speedPainter.height) / 2,
        ),
      );
    }

    final ui.Picture picture = recorder.endRecording();
    final ui.Image markerImage = await picture.toImage(
      canvasWidth.ceil(),
      totalHeight.ceil(),
    );
    final ByteData? byteData = await markerImage.toByteData(
      format: ui.ImageByteFormat.png,
    );

    if (byteData == null) {
      return BitmapDescriptor.defaultMarker;
    }

    final descriptor = BitmapDescriptor.bytes(byteData.buffer.asUint8List());
    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = descriptor;
    return descriptor;
  }

  /// Network and base64 data URI image loader and decoder
  static Future<ui.Image> _fetchAndDecodeImage(String url) async {
    if (url.startsWith('data:image')) {
      final commaIndex = url.indexOf(',');
      final base64Str = commaIndex != -1 ? url.substring(commaIndex + 1) : url;
      final bytes = base64Decode(base64Str);
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    }

    final Completer<ui.Image> completer = Completer();
    final ImageStream stream = NetworkImage(
      url,
    ).resolve(ImageConfiguration.empty);
    late ImageStreamListener listener;

    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        completer.complete(info.image);
        stream.removeListener(listener);
      },
      onError: (exception, stackTrace) {
        completer.completeError(exception, stackTrace);
        stream.removeListener(listener);
      },
    );

    stream.addListener(listener);
    return completer.future;
  }
}
