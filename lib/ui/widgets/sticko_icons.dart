import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Variants of the custom-painted WhatsApp vector logo.
enum WhatsAppLogoVariant {
  official,
  business,
  clone,
  mod,
  bot,
}

/// Crisp vector WhatsApp logo supporting official, Business ("B"), Dual/Clone,
/// Mod, and Chatbot variants in either full brand color or Stitch monochrome.
class WhatsAppLogo extends StatelessWidget {
  final double size;
  final WhatsAppLogoVariant variant;
  final bool brandColored;
  final Color? color;
  final Color? innerColor;

  const WhatsAppLogo({
    super.key,
    this.size = 20,
    this.variant = WhatsAppLogoVariant.official,
    this.brandColored = false,
    this.color,
    this.innerColor,
  });

  static const Color waGreen = Color(0xFF25D366);
  static const Color waTeal = Color(0xFF128C7E);

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final resolvedColor =
        color ?? (brandColored ? waGreen : c.onSurface);
    final resolvedInner =
        innerColor ?? (brandColored ? Colors.white : c.surfaceContainerLowest);

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _WhatsAppLogoPainter(
          variant: variant,
          brandColored: brandColored,
          color: resolvedColor,
          innerColor: resolvedInner,
        ),
      ),
    );
  }
}

class _WhatsAppLogoPainter extends CustomPainter {
  final WhatsAppLogoVariant variant;
  final bool brandColored;
  final Color color;
  final Color innerColor;

  const _WhatsAppLogoPainter({
    required this.variant,
    required this.brandColored,
    required this.color,
    required this.innerColor,
  });

  /// Authentic rounded speech-bubble path with bottom-left tail on a 24×24 grid.
  Path _bubblePath({double offsetX = 0, double offsetY = 0, double scale = 1.0}) {
    final path = Path();
    // Circle centered around (12.2, 11.6), radius ~8.8, tail pointing to (3.0, 20.8)
    path.moveTo(3.0, 21.0);
    path.lineTo(4.35, 16.35);
    path.cubicTo(3.52, 14.95, 3.05, 13.32, 3.05, 11.6);
    path.cubicTo(3.05, 6.55, 7.15, 2.45, 12.2, 2.45);
    path.cubicTo(17.25, 2.45, 21.35, 6.55, 21.35, 11.6);
    path.cubicTo(21.35, 16.65, 17.25, 20.75, 12.2, 20.75);
    path.cubicTo(10.55, 20.75, 9.0, 20.32, 7.65, 19.58);
    path.close();

    if (scale != 1.0 || offsetX != 0 || offsetY != 0) {
      final m = Matrix4.identity()
        ..translateByDouble(offsetX, offsetY, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1);
      return path.transform(m.storage);
    }
    return path;
  }

  /// Crisp tilted telephone handset silhouette inside the WhatsApp bubble.
  Path _phonePath() {
    final p = Path();
    p.moveTo(9.45, 7.55);
    p.cubicTo(9.15, 7.55, 8.75, 7.7, 8.45, 8.05);
    p.cubicTo(8.1, 8.42, 7.45, 9.05, 7.45, 10.35);
    p.cubicTo(7.45, 11.65, 8.4, 12.92, 8.55, 13.12);
    p.cubicTo(8.7, 13.32, 10.42, 16.05, 13.15, 17.12);
    p.cubicTo(14.3, 17.57, 15.05, 17.65, 15.62, 17.52);
    p.cubicTo(16.18, 17.4, 17.15, 16.85, 17.35, 16.22);
    p.cubicTo(17.55, 15.6, 17.55, 15.08, 17.48, 14.95);
    p.cubicTo(17.4, 14.82, 17.2, 14.74, 16.9, 14.6);
    p.cubicTo(16.6, 14.45, 15.18, 13.75, 14.9, 13.65);
    p.cubicTo(14.62, 13.55, 14.42, 13.5, 14.22, 13.8);
    p.cubicTo(14.02, 14.1, 13.45, 14.75, 13.28, 14.95);
    p.cubicTo(13.1, 15.15, 12.92, 15.17, 12.62, 15.02);
    p.cubicTo(12.32, 14.87, 11.35, 14.55, 10.22, 13.54);
    p.cubicTo(9.34, 12.75, 8.75, 11.78, 8.58, 11.48);
    p.cubicTo(8.4, 11.18, 8.56, 11.02, 8.71, 10.87);
    p.cubicTo(8.85, 10.73, 9.02, 10.52, 9.17, 10.34);
    p.cubicTo(9.32, 10.17, 9.37, 10.04, 9.47, 9.84);
    p.cubicTo(9.57, 9.64, 9.52, 9.47, 9.44, 9.32);
    p.cubicTo(9.37, 9.17, 8.8, 7.75, 8.55, 7.55);
    p.close();
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    if (variant == WhatsAppLogoVariant.clone) {
      _paintClone(canvas);
      canvas.restore();
      return;
    }

    final bubble = _bubblePath();

    if (brandColored) {
      final bgPaint = Paint()
        ..color = variant == WhatsAppLogoVariant.mod
            ? const Color(0xFF128C7E)
            : color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawPath(bubble, bgPaint);
    } else {
      final strokePaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.85
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      canvas.drawPath(bubble, strokePaint);
    }

    final glyphColor = brandColored ? innerColor : color;

    switch (variant) {
      case WhatsAppLogoVariant.official:
        final phonePaint = Paint()
          ..color = glyphColor
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;
        canvas.save();
        canvas.translate(-0.3, -0.8);
        canvas.drawPath(_phonePath(), phonePaint);
        canvas.restore();
        break;

      case WhatsAppLogoVariant.business:
        // Bold clean "B" matching WhatsApp Business emblem
        final stroke = Paint()
          ..color = glyphColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true;
        final bPath = Path()
          ..moveTo(9.3, 7.2)
          ..lineTo(9.3, 16.0)
          ..moveTo(9.3, 7.2)
          ..lineTo(13.0, 7.2)
          ..cubicTo(14.7, 7.2, 15.6, 8.1, 15.6, 9.4)
          ..cubicTo(15.6, 10.65, 14.7, 11.45, 13.1, 11.45)
          ..lineTo(9.3, 11.45)
          ..moveTo(13.2, 11.45)
          ..cubicTo(15.1, 11.45, 16.1, 12.35, 16.1, 13.75)
          ..cubicTo(16.1, 15.15, 15.0, 16.0, 13.2, 16.0)
          ..lineTo(9.3, 16.0);
        canvas.drawPath(bPath, stroke);
        break;

      case WhatsAppLogoVariant.mod:
        // Crisp stylized gear/spark emblem inside WA bubble
        final stroke = Paint()
          ..color = glyphColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.75
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true;
        canvas.drawCircle(const Offset(12.2, 11.6), 2.5, stroke);
        for (int i = 0; i < 6; i++) {
          final a = i * (math.pi / 3);
          canvas.drawLine(
            Offset(12.2 + math.cos(a) * 3.2, 11.6 + math.sin(a) * 3.2),
            Offset(12.2 + math.cos(a) * 4.9, 11.6 + math.sin(a) * 4.9),
            stroke,
          );
        }
        break;

      case WhatsAppLogoVariant.bot:
        // Minimalist friendly bot face + antenna inside WA bubble
        final stroke = Paint()
          ..color = glyphColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.65
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true;
        final fill = Paint()
          ..color = glyphColor
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;

        // Antenna
        canvas.drawLine(const Offset(12.2, 6.9), const Offset(12.2, 8.7), stroke);
        canvas.drawCircle(const Offset(12.2, 6.5), 0.9, fill);

        // Bot visor head
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(7.8, 8.8, 16.6, 14.9),
            const Radius.circular(2.4),
          ),
          stroke,
        );
        // Eyes
        canvas.drawCircle(const Offset(10.5, 11.7), 1.05, fill);
        canvas.drawCircle(const Offset(13.9, 11.7), 1.05, fill);
        break;

      case WhatsAppLogoVariant.clone:
        break;
    }

    canvas.restore();
  }

  void _paintClone(Canvas canvas) {
    // Back overlapping ghost bubble (shifted top-right)
    final backBubble = _bubblePath(offsetX: 5.2, offsetY: 0.4, scale: 0.72);
    final backPaint = Paint()
      ..color = brandColored ? WhatsAppLogo.waTeal : color.withAlpha(115)
      ..style = brandColored ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(backBubble, backPaint);

    // Front bubble (bottom-left)
    final frontBubble = _bubblePath(offsetX: 0.5, offsetY: 4.4, scale: 0.78);
    if (brandColored) {
      canvas.drawPath(
        frontBubble,
        Paint()
          ..color = innerColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..isAntiAlias = true,
      );
      canvas.drawPath(
        frontBubble,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    } else {
      canvas.drawPath(
        frontBubble,
        Paint()
          ..color = innerColor
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
      canvas.drawPath(
        frontBubble,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.75
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true,
      );
    }

    // Small phone dot-arc inside front bubble
    final glyph = Paint()
      ..color = brandColored ? innerColor : color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawArc(
      const Rect.fromLTRB(6.8, 10.6, 13.0, 16.8),
      0.55,
      1.95,
      false,
      glyph,
    );
  }

  @override
  bool shouldRepaint(covariant _WhatsAppLogoPainter old) =>
      old.variant != variant ||
      old.brandColored != brandColored ||
      old.color != color ||
      old.innerColor != innerColor;
}

/// Official Sticko app brand mark that reacts live to [AppPreferencesService.appLogoVariant]
/// (`sticko-app.png` classic vs `sticko-app-v2.png` modern), with optional [variantOverride]
/// for side-by-side preview tiles.
class StickoBrandLogo extends StatelessWidget {
  final double size;
  final double borderRadius;
  final AppLogoVariant? variantOverride;

  const StickoBrandLogo({
    super.key,
    this.size = 40,
    this.borderRadius = 10,
    this.variantOverride,
  });

  Widget _buildLogoImage(StickoColors c, AppLogoVariant variant) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: Image.asset(
          variant.assetPath,
          key: ValueKey<String>(variant.assetPath),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.high,
          errorBuilder: (_, _, _) => Container(
            color: c.primary,
            padding: EdgeInsets.all(size * 0.18),
            child: CustomPaint(
              painter: _StickoFallbackMarkPainter(color: c.onPrimary),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    if (variantOverride != null) {
      return _buildLogoImage(c, variantOverride!);
    }

    final prefs = AppPreferencesService();
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => _buildLogoImage(c, prefs.appLogoVariant),
    );
  }
}

class _StickoFallbackMarkPainter extends CustomPainter {
  final Color color;
  const _StickoFallbackMarkPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Rounded square sticker with peeled corner
    final p = Path()
      ..moveTo(7, 3)
      ..lineTo(17, 3)
      ..quadraticBezierTo(21, 3, 21, 7)
      ..lineTo(21, 14)
      ..lineTo(14, 21)
      ..lineTo(7, 21)
      ..quadraticBezierTo(3, 21, 3, 17)
      ..lineTo(3, 7)
      ..quadraticBezierTo(3, 3, 7, 3)
      ..moveTo(14, 21)
      ..lineTo(14, 16)
      ..quadraticBezierTo(14, 14, 16, 14)
      ..lineTo(21, 14);
    canvas.drawPath(p, stroke);

    // Friendly sticker smile
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;
    canvas.drawCircle(const Offset(9.2, 10), 1.1, fill);
    canvas.drawCircle(const Offset(14.8, 10), 1.1, fill);
    canvas.drawArc(
      const Rect.fromLTRB(8.5, 11.2, 14.5, 16.0),
      0.2,
      2.3,
      false,
      stroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StickoFallbackMarkPainter old) =>
      old.color != color;
}

/// Friendly Lucide/React-style peeling smiling sticker icon (pure vector, no bg/border/shadow).
class StickoFriendlyStickerIcon extends StatelessWidget {
  final double size;
  final Color? color;

  const StickoFriendlyStickerIcon({
    super.key,
    this.size = 34,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _FriendlyStickerPainter(color: color ?? c.onSurface),
      ),
    );
  }
}

class _FriendlyStickerPainter extends CustomPainter {
  final Color color;
  const _FriendlyStickerPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final thinStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Rounded Lucide-style peeling sticker silhouette (M15.5 3H5a2 2 0 0 0-2 2v14...)
    final body = Path()
      ..moveTo(7.5, 3.2)
      ..lineTo(15.2, 3.2)
      ..cubicTo(18.6, 3.2, 20.8, 5.4, 20.8, 8.8)
      ..lineTo(20.8, 14.2)
      ..lineTo(14.2, 20.8)
      ..lineTo(7.5, 20.8)
      ..cubicTo(4.8, 20.8, 3.2, 19.2, 3.2, 16.5)
      ..lineTo(3.2, 7.5)
      ..cubicTo(3.2, 4.8, 4.8, 3.2, 7.5, 3.2)
      ..close();
    canvas.drawPath(body, stroke);

    // Friendly curled corner peel fold
    final fold = Path()
      ..moveTo(14.2, 20.8)
      ..lineTo(14.2, 16.4)
      ..quadraticBezierTo(14.2, 14.2, 16.4, 14.2)
      ..lineTo(20.8, 14.2);
    canvas.drawPath(fold, stroke);

    // Cheerful friendly happy-eyes (^ ^) & warm smile
    final leftEye = Path()
      ..moveTo(7.6, 10.2)
      ..quadraticBezierTo(8.8, 8.3, 10.0, 10.2);
    final rightEye = Path()
      ..moveTo(13.2, 10.2)
      ..quadraticBezierTo(14.4, 8.3, 15.6, 10.2);
    canvas.drawPath(leftEye, thinStroke);
    canvas.drawPath(rightEye, thinStroke);

    // Cute warm smile
    canvas.drawArc(
      const Rect.fromLTRB(8.0, 10.8, 14.8, 15.6),
      0.25,
      2.55,
      false,
      thinStroke,
    );

    // Tiny friendly sparkle dot near top-right
    canvas.drawCircle(const Offset(18.2, 5.8), 0.9, fill);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FriendlyStickerPainter old) =>
      old.color != color;
}

/// Crisp checkerboard transparency icon for "Pertahankan Transparansi".
class StickoCheckerboardIcon extends StatelessWidget {
  final double size;
  final Color? color;

  const StickoCheckerboardIcon({
    super.key,
    this.size = 20,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _CheckerboardIconPainter(color: color ?? c.onSurface),
      ),
    );
  }
}

class _CheckerboardIconPainter extends CustomPainter {
  final Color color;
  const _CheckerboardIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    final clipRRect = RRect.fromRectAndRadius(
      const Rect.fromLTRB(3.5, 3.5, 20.5, 20.5),
      const Radius.circular(4),
    );
    canvas.save();
    canvas.clipRRect(clipRRect);

    final fillDark = Paint()
      ..color = color.withAlpha(190)
      ..style = PaintingStyle.fill;
    final fillLight = Paint()
      ..color = color.withAlpha(32)
      ..style = PaintingStyle.fill;

    const cell = 4.25;
    for (int r = 0; r < 4; r++) {
      for (int col = 0; col < 4; col++) {
        canvas.drawRect(
          Rect.fromLTWH(3.5 + col * cell, 3.5 + r * cell, cell, cell),
          (r + col).isEven ? fillDark : fillLight,
        );
      }
    }
    canvas.restore();

    canvas.drawRRect(
      clipRRect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CheckerboardIconPainter old) =>
      old.color != color;
}

/// Cohesive custom vector icon widget for all 16 Sticko sticker categories.
/// Styled with rounded 1.8px Lucide/Phosphor-inspired strokes and soft duotone depth.
class StickoCategoryIcon extends StatelessWidget {
  final String categoryId;
  final double size;
  final Color? color;

  const StickoCategoryIcon({
    super.key,
    required this.categoryId,
    this.size = 22,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _CategoryIconPainter(
          categoryId: categoryId.toLowerCase(),
          color: color ?? c.onSurface,
        ),
      ),
    );
  }
}

class _CategoryIconPainter extends CustomPainter {
  final String categoryId;
  final Color color;

  const _CategoryIconPainter({
    required this.categoryId,
    required this.color,
  });

  Paint get _stroke => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.8
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  Paint get _thinStroke => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.45
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  Paint get _softFill => Paint()
    ..color = color.withAlpha(34)
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  Paint get _solidFill => Paint()
    ..color = color
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    switch (categoryId) {
      case 'populer':
        _paintPopuler(canvas);
        break;
      case 'anime':
        _paintAnime(canvas);
        break;
      case 'kucing':
        _paintKucing(canvas);
        break;
      case 'hitam':
        _paintHitam(canvas);
        break;
      case 'kartun':
        _paintKartun(canvas);
        break;
      case 'absurd':
        _paintAbsurd(canvas);
        break;
      case 'timpa':
        _paintTimpa(canvas);
        break;
      case 'global':
        _paintGlobal(canvas);
        break;
      case 'ekspresi':
        _paintEkspresi(canvas);
        break;
      case 'tipografi':
        _paintTipografi(canvas);
        break;
      case 'sketsa':
        _paintSketsa(canvas);
        break;
      case 'hewan':
        _paintHewan(canvas);
        break;
      case 'santai':
        _paintSantai(canvas);
        break;
      case 'kerja':
        _paintKerja(canvas);
        break;
      case 'tanaman':
        _paintTanaman(canvas);
        break;
      case 'romantis':
        _paintRomantis(canvas);
        break;
      default:
        _paintCustomTag(canvas);
        break;
    }

    canvas.restore();
  }

  /// 1. Populer — Sleek flame silhouette with inner heat drop.
  void _paintPopuler(Canvas canvas) {
    final outer = Path()
      ..moveTo(12.2, 2.8)
      ..cubicTo(15.8, 6.4, 18.6, 9.6, 18.6, 14.0)
      ..cubicTo(18.6, 17.9, 15.7, 20.8, 12.0, 20.8)
      ..cubicTo(8.3, 20.8, 5.4, 17.9, 5.4, 14.0)
      ..cubicTo(5.4, 11.7, 6.4, 9.7, 7.9, 8.2)
      ..cubicTo(7.9, 10.0, 9.0, 10.9, 9.8, 10.9)
      ..cubicTo(9.4, 8.0, 10.5, 4.9, 12.2, 2.8)
      ..close();
    canvas.drawPath(outer, _softFill);
    canvas.drawPath(outer, _stroke);

    final inner = Path()
      ..moveTo(12.0, 12.6)
      ..cubicTo(13.6, 14.2, 14.5, 15.5, 14.5, 17.1)
      ..cubicTo(14.5, 18.6, 13.4, 19.6, 12.0, 19.6)
      ..cubicTo(10.6, 19.6, 9.5, 18.6, 9.5, 17.1)
      ..cubicTo(9.5, 15.5, 10.4, 14.2, 12.0, 12.6)
      ..close();
    canvas.drawPath(inner, _thinStroke);
  }

  /// 2. Anime — Crisp manga 4-point star sparkle + twin gleam.
  void _paintAnime(Canvas canvas) {
    final star = Path()
      ..moveTo(10.5, 3.2)
      ..quadraticBezierTo(10.9, 10.6, 17.8, 11.2)
      ..quadraticBezierTo(10.9, 11.8, 10.5, 19.2)
      ..quadraticBezierTo(10.1, 11.8, 3.2, 11.2)
      ..quadraticBezierTo(10.1, 10.6, 10.5, 3.2)
      ..close();
    canvas.drawPath(star, _softFill);
    canvas.drawPath(star, _stroke);

    final mini = Path()
      ..moveTo(18.5, 14.2)
      ..quadraticBezierTo(18.7, 17.3, 21.4, 17.6)
      ..quadraticBezierTo(18.7, 17.9, 18.5, 21.0)
      ..quadraticBezierTo(18.3, 17.9, 15.6, 17.6)
      ..quadraticBezierTo(18.3, 17.3, 18.5, 14.2)
      ..close();
    canvas.drawPath(mini, _solidFill);

    canvas.drawCircle(const Offset(18.2, 5.8), 1.15, _solidFill);
  }

  /// 3. Kucing — Adorable cat face with pointed ears, eyes, nose & whiskers.
  void _paintKucing(Canvas canvas) {
    final head = Path()
      ..moveTo(5.2, 10.5)
      ..lineTo(5.2, 4.6)
      ..lineTo(9.4, 7.6)
      ..quadraticBezierTo(12.0, 7.0, 14.6, 7.6)
      ..lineTo(18.8, 4.6)
      ..lineTo(18.8, 10.5)
      ..cubicTo(19.9, 12.0, 20.1, 14.4, 19.0, 16.6)
      ..cubicTo(17.7, 19.1, 15.0, 20.3, 12.0, 20.3)
      ..cubicTo(9.0, 20.3, 6.3, 19.1, 5.0, 16.6)
      ..cubicTo(3.9, 14.4, 4.1, 12.0, 5.2, 10.5)
      ..close();
    canvas.drawPath(head, _softFill);
    canvas.drawPath(head, _stroke);

    // Eyes
    canvas.drawCircle(const Offset(9.2, 13.0), 1.05, _solidFill);
    canvas.drawCircle(const Offset(14.8, 13.0), 1.05, _solidFill);

    // Tiny triangle nose & cute "w" mouth
    final nose = Path()
      ..moveTo(11.1, 14.8)
      ..lineTo(12.9, 14.8)
      ..lineTo(12.0, 15.8)
      ..close();
    canvas.drawPath(nose, _solidFill);

    final mouth = Path()
      ..moveTo(10.0, 16.8)
      ..quadraticBezierTo(11.0, 17.6, 12.0, 16.5)
      ..quadraticBezierTo(13.0, 17.6, 14.0, 16.8);
    canvas.drawPath(mouth, _thinStroke);

    // Delicate whiskers
    canvas.drawLine(const Offset(3.0, 13.8), const Offset(5.6, 14.3), _thinStroke);
    canvas.drawLine(const Offset(3.2, 16.2), const Offset(5.8, 15.8), _thinStroke);
    canvas.drawLine(const Offset(21.0, 13.8), const Offset(18.4, 14.3), _thinStroke);
    canvas.drawLine(const Offset(20.8, 16.2), const Offset(18.2, 15.8), _thinStroke);
  }

  /// 4. Hitam — Monochrome contrast circle (half solid black / half clean outline).
  void _paintHitam(Canvas canvas) {
    const rect = Rect.fromLTRB(3.6, 3.6, 20.4, 20.4);
    final half = Path()
      ..moveTo(12.0, 3.6)
      ..arcTo(rect, -math.pi / 2, math.pi, false)
      ..close();
    canvas.drawPath(half, _solidFill);
    canvas.drawOval(rect, _stroke);
    canvas.drawCircle(const Offset(8.5, 12.0), 1.25, _solidFill);
  }

  /// 5. Kartun — Playful comic speech bubble with joyful grin & pop spark.
  void _paintKartun(Canvas canvas) {
    final bubble = Path()
      ..moveTo(6.0, 17.2)
      ..lineTo(4.0, 20.6)
      ..lineTo(9.2, 18.4)
      ..lineTo(17.2, 18.4)
      ..quadraticBezierTo(20.8, 18.4, 20.8, 14.6)
      ..lineTo(20.8, 7.6)
      ..quadraticBezierTo(20.8, 3.8, 17.2, 3.8)
      ..lineTo(6.8, 3.8)
      ..quadraticBezierTo(3.2, 3.8, 3.2, 7.6)
      ..lineTo(3.2, 14.4)
      ..quadraticBezierTo(3.2, 16.7, 6.0, 17.2)
      ..close();
    canvas.drawPath(bubble, _softFill);
    canvas.drawPath(bubble, _stroke);

    // Cartoon big oval eyes + cheerful wide open grin
    canvas.drawOval(const Rect.fromLTRB(7.5, 7.6, 9.7, 10.6), _solidFill);
    canvas.drawOval(const Rect.fromLTRB(14.3, 7.6, 16.5, 10.6), _solidFill);

    final grin = Path()
      ..moveTo(8.0, 12.6)
      ..lineTo(16.0, 12.6)
      ..quadraticBezierTo(15.6, 15.8, 12.0, 15.8)
      ..quadraticBezierTo(8.4, 15.8, 8.0, 12.6)
      ..close();
    canvas.drawPath(grin, _thinStroke);
  }

  /// 6. Absurd — Wacky dizzy face with X / O eyes and wavy squiggle mouth.
  void _paintAbsurd(Canvas canvas) {
    canvas.drawCircle(const Offset(12, 12), 8.6, _softFill);
    canvas.drawCircle(const Offset(12, 12), 8.6, _stroke);

    // Left eye: X
    canvas.drawLine(const Offset(7.4, 8.6), const Offset(10.0, 11.2), _thinStroke);
    canvas.drawLine(const Offset(10.0, 8.6), const Offset(7.4, 11.2), _thinStroke);

    // Right eye: big wide O with tiny dot
    canvas.drawCircle(const Offset(15.4, 9.9), 1.85, _thinStroke);
    canvas.drawCircle(const Offset(15.4, 9.9), 0.55, _solidFill);

    // Wavy absurd mouth
    final wavy = Path()
      ..moveTo(7.4, 15.6)
      ..quadraticBezierTo(9.0, 13.7, 10.5, 15.6)
      ..quadraticBezierTo(12.0, 17.5, 13.5, 15.6)
      ..quadraticBezierTo(15.0, 13.7, 16.6, 15.6);
    canvas.drawPath(wavy, _thinStroke);
  }

  /// 7. Timpa — Overlapping meme sticker stamp with peeled corner.
  void _paintTimpa(Canvas canvas) {
    // Back frame
    final back = RRect.fromRectAndRadius(
      const Rect.fromLTRB(3.5, 3.5, 15.5, 15.5),
      const Radius.circular(3.0),
    );
    canvas.drawRRect(back, _softFill);
    canvas.drawRRect(back, _thinStroke);

    // Front sticker overlaid on top-right/bottom-right with peeled corner
    final front = Path()
      ..moveTo(11.0, 8.5)
      ..lineTo(18.2, 8.5)
      ..quadraticBezierTo(20.5, 8.5, 20.5, 10.8)
      ..lineTo(20.5, 15.6)
      ..lineTo(15.6, 20.5)
      ..lineTo(10.8, 20.5)
      ..quadraticBezierTo(8.5, 20.5, 8.5, 18.2)
      ..lineTo(8.5, 11.0)
      ..quadraticBezierTo(8.5, 8.5, 11.0, 8.5)
      ..close();
    canvas.drawPath(front, _softFill);
    canvas.drawPath(front, _stroke);

    // Peel fold
    final peel = Path()
      ..moveTo(15.6, 20.5)
      ..lineTo(15.6, 17.0)
      ..quadraticBezierTo(15.6, 15.6, 17.0, 15.6)
      ..lineTo(20.5, 15.6);
    canvas.drawPath(peel, _thinStroke);
  }

  /// 8. Global — Clean globe with meridian & equator arcs.
  void _paintGlobal(Canvas canvas) {
    canvas.drawCircle(const Offset(12, 12), 8.6, _softFill);
    canvas.drawCircle(const Offset(12, 12), 8.6, _stroke);
    canvas.drawOval(const Rect.fromLTRB(8.0, 3.5, 16.0, 20.5), _thinStroke);
    canvas.drawLine(const Offset(3.8, 12.0), const Offset(20.2, 12.0), _thinStroke);
    canvas.drawArc(
      const Rect.fromLTRB(5.2, 5.2, 18.8, 11.0),
      0.35,
      2.45,
      false,
      _thinStroke,
    );
    canvas.drawArc(
      const Rect.fromLTRB(5.2, 13.0, 18.8, 18.8),
      -2.8,
      2.45,
      false,
      _thinStroke,
    );
  }

  /// 9. Ekspresi — Happy expressive face with laughing curved eyes.
  void _paintEkspresi(Canvas canvas) {
    canvas.drawCircle(const Offset(12, 12), 8.6, _softFill);
    canvas.drawCircle(const Offset(12, 12), 8.6, _stroke);

    // Cheerful curved eyes (^ ^)
    final leftEye = Path()
      ..moveTo(7.4, 10.6)
      ..quadraticBezierTo(8.8, 8.4, 10.2, 10.6);
    final rightEye = Path()
      ..moveTo(13.8, 10.6)
      ..quadraticBezierTo(15.2, 8.4, 16.6, 10.6);
    canvas.drawPath(leftEye, _thinStroke);
    canvas.drawPath(rightEye, _thinStroke);

    // Broad warm smile
    canvas.drawArc(
      const Rect.fromLTRB(7.5, 10.8, 16.5, 17.4),
      0.22,
      2.7,
      false,
      _stroke,
    );
  }

  /// 10. Tipografi — Crisp editorial "Aa" monogram.
  void _paintTipografi(Canvas canvas) {
    // Capital A
    final capA = Path()
      ..moveTo(3.4, 18.4)
      ..lineTo(8.1, 5.6)
      ..lineTo(12.8, 18.4)
      ..moveTo(5.0, 14.3)
      ..lineTo(11.2, 14.3);
    canvas.drawPath(capA, _stroke);

    // Lowercase a
    final lowA = Path()
      ..moveTo(14.8, 11.2)
      ..quadraticBezierTo(17.4, 9.6, 19.6, 11.4)
      ..lineTo(19.6, 18.4)
      ..moveTo(19.6, 14.0)
      ..cubicTo(16.6, 13.4, 14.2, 14.4, 14.2, 16.3)
      ..cubicTo(14.2, 17.8, 15.6, 18.6, 17.2, 18.4)
      ..cubicTo(18.4, 18.2, 19.2, 17.6, 19.6, 16.8);
    canvas.drawPath(lowA, _stroke);
  }

  /// 11. Sketsa — Pencil tip drawing a hand-sketched curved stroke.
  void _paintSketsa(Canvas canvas) {
    final pencil = Path()
      ..moveTo(15.8, 3.8)
      ..lineTo(19.8, 7.8)
      ..lineTo(9.8, 17.8)
      ..lineTo(4.8, 19.0)
      ..lineTo(6.0, 14.0)
      ..close();
    canvas.drawPath(pencil, _softFill);
    canvas.drawPath(pencil, _stroke);

    canvas.drawLine(const Offset(13.6, 6.0), const Offset(17.6, 10.0), _thinStroke);

    // Hand-drawn wavy sketch line beneath pencil
    final strokeLine = Path()
      ..moveTo(11.5, 19.8)
      ..quadraticBezierTo(14.0, 17.8, 16.2, 19.6)
      ..quadraticBezierTo(18.2, 21.0, 20.5, 19.2);
    canvas.drawPath(strokeLine, _thinStroke);
  }

  /// 12. Hewan — Cute animal paw print (main pad + 4 toe beans).
  void _paintHewan(Canvas canvas) {
    // 4 toe beans
    _drawRotatedOval(canvas, const Offset(6.2, 10.6), 1.85, 2.55, -0.35);
    _drawRotatedOval(canvas, const Offset(9.8, 6.8), 1.85, 2.55, -0.12);
    _drawRotatedOval(canvas, const Offset(14.2, 6.8), 1.85, 2.55, 0.12);
    _drawRotatedOval(canvas, const Offset(17.8, 10.6), 1.85, 2.55, 0.35);

    // Rounded heart-like main palm pad
    final pad = Path()
      ..moveTo(12.0, 11.5)
      ..cubicTo(14.8, 11.5, 17.4, 14.4, 17.2, 17.2)
      ..cubicTo(17.0, 19.2, 15.2, 20.0, 13.5, 19.4)
      ..cubicTo(12.6, 19.1, 11.4, 19.1, 10.5, 19.4)
      ..cubicTo(8.8, 20.0, 7.0, 19.2, 6.8, 17.2)
      ..cubicTo(6.6, 14.4, 9.2, 11.5, 12.0, 11.5)
      ..close();
    canvas.drawPath(pad, _softFill);
    canvas.drawPath(pad, _stroke);
  }

  void _drawRotatedOval(
    Canvas canvas,
    Offset center,
    double rx,
    double ry,
    double angle,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    final rect = Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2);
    canvas.drawOval(rect, _softFill);
    canvas.drawOval(rect, _thinStroke);
    canvas.restore();
  }

  /// 13. Santai — Steaming coffee mug on a saucer.
  void _paintSantai(Canvas canvas) {
    final cup = Path()
      ..moveTo(4.6, 9.8)
      ..lineTo(15.8, 9.8)
      ..lineTo(15.2, 15.6)
      ..cubicTo(15.0, 17.8, 13.2, 19.2, 10.2, 19.2)
      ..cubicTo(7.2, 19.2, 5.4, 17.8, 5.2, 15.6)
      ..close();
    canvas.drawPath(cup, _softFill);
    canvas.drawPath(cup, _stroke);

    // Mug handle
    final handle = Path()
      ..moveTo(15.8, 11.2)
      ..lineTo(17.6, 11.2)
      ..cubicTo(19.3, 11.2, 20.0, 12.4, 20.0, 13.7)
      ..cubicTo(20.0, 15.1, 19.1, 16.2, 17.4, 16.2)
      ..lineTo(15.3, 16.2);
    canvas.drawPath(handle, _stroke);

    // Saucer line
    canvas.drawLine(const Offset(4.0, 21.0), const Offset(16.6, 21.0), _thinStroke);

    // Rising aroma wisps
    final steam1 = Path()
      ..moveTo(8.2, 7.2)
      ..quadraticBezierTo(7.3, 5.8, 8.4, 4.2);
    final steam2 = Path()
      ..moveTo(12.2, 7.2)
      ..quadraticBezierTo(11.3, 5.8, 12.4, 4.2);
    canvas.drawPath(steam1, _thinStroke);
    canvas.drawPath(steam2, _thinStroke);
  }

  /// 14. Kerja — Clean modern briefcase with handle & center clasp.
  void _paintKerja(Canvas canvas) {
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTRB(3.4, 8.2, 20.6, 19.6),
      const Radius.circular(3.0),
    );
    canvas.drawRRect(body, _softFill);
    canvas.drawRRect(body, _stroke);

    // Top handle
    final handle = Path()
      ..moveTo(8.8, 8.2)
      ..lineTo(8.8, 6.2)
      ..quadraticBezierTo(8.8, 4.8, 10.2, 4.8)
      ..lineTo(13.8, 4.8)
      ..quadraticBezierTo(15.2, 4.8, 15.2, 6.2)
      ..lineTo(15.2, 8.2);
    canvas.drawPath(handle, _stroke);

    // Center flap seam + buckle
    canvas.drawLine(const Offset(3.8, 13.2), const Offset(20.2, 13.2), _thinStroke);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(10.6, 11.8, 13.4, 14.8),
        const Radius.circular(1.0),
      ),
      _solidFill,
    );
  }

  /// 15. Tanaman — Potted indoor plant with lush symmetrical leaves.
  void _paintTanaman(Canvas canvas) {
    // Pot rim & tapered pot body
    final pot = Path()
      ..moveTo(7.2, 14.4)
      ..lineTo(16.8, 14.4)
      ..lineTo(15.5, 20.4)
      ..lineTo(8.5, 20.4)
      ..close();
    canvas.drawPath(pot, _softFill);
    canvas.drawPath(pot, _stroke);
    canvas.drawLine(const Offset(6.2, 14.4), const Offset(17.8, 14.4), _stroke);

    // Stem
    canvas.drawLine(const Offset(12.0, 14.4), const Offset(12.0, 7.6), _thinStroke);

    // Left botanical leaf
    final leftLeaf = Path()
      ..moveTo(12.0, 11.8)
      ..cubicTo(8.0, 12.2, 5.4, 9.8, 5.8, 6.4)
      ..cubicTo(9.2, 6.2, 11.6, 8.4, 12.0, 11.8)
      ..close();
    canvas.drawPath(leftLeaf, _softFill);
    canvas.drawPath(leftLeaf, _thinStroke);

    // Right botanical leaf
    final rightLeaf = Path()
      ..moveTo(12.0, 10.6)
      ..cubicTo(16.0, 11.0, 18.6, 8.6, 18.2, 5.2)
      ..cubicTo(14.8, 5.0, 12.4, 7.2, 12.0, 10.6)
      ..close();
    canvas.drawPath(rightLeaf, _softFill);
    canvas.drawPath(rightLeaf, _thinStroke);
  }

  /// 16. Romantis — Classic balanced heart with soft duotone glow.
  void _paintRomantis(Canvas canvas) {
    final heart = Path()
      ..moveTo(12.0, 20.2)
      ..cubicTo(11.6, 19.9, 4.0, 14.8, 4.0, 9.2)
      ..cubicTo(4.0, 6.1, 6.4, 4.0, 9.1, 4.0)
      ..cubicTo(10.7, 4.0, 11.6, 4.9, 12.0, 5.8)
      ..cubicTo(12.4, 4.9, 13.3, 4.0, 14.9, 4.0)
      ..cubicTo(17.6, 4.0, 20.0, 6.1, 20.0, 9.2)
      ..cubicTo(20.0, 14.8, 12.4, 19.9, 12.0, 20.2)
      ..close();
    canvas.drawPath(heart, _softFill);
    canvas.drawPath(heart, _stroke);

    // Subtle sheen arc on upper-left lobe
    canvas.drawArc(
      const Rect.fromLTRB(6.6, 6.4, 10.4, 10.2),
      3.4,
      1.2,
      false,
      _thinStroke,
    );
  }

  /// Custom Hashtag — Crisp minimalist `#` icon with soft duotone inner center.
  void _paintCustomTag(Canvas canvas) {
    // Soft duotone center diamond/square inside `#`
    final center = RRect.fromRectAndRadius(
      const Rect.fromLTRB(8.9, 8.9, 15.1, 15.1),
      const Radius.circular(1.4),
    );
    canvas.drawRRect(center, _softFill);

    // Two slightly slanted vertical strokes
    canvas.drawLine(const Offset(10.0, 4.2), const Offset(8.2, 19.8), _stroke);
    canvas.drawLine(const Offset(15.8, 4.2), const Offset(14.0, 19.8), _stroke);

    // Two horizontal strokes
    canvas.drawLine(const Offset(4.4, 9.2), const Offset(20.0, 9.2), _stroke);
    canvas.drawLine(const Offset(4.0, 14.8), const Offset(19.6, 14.8), _stroke);
  }

  @override
  bool shouldRepaint(covariant _CategoryIconPainter old) =>
      old.categoryId != categoryId || old.color != color;
}
