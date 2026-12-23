import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/ox_theme.dart';

/// One-time cold-start "OX" wordmark -> vinyl disk morph splash animation (~2000ms).
class OxSplash extends StatefulWidget {
  const OxSplash({
    super.key,
    required this.onCompleted,
  });

  final VoidCallback onCompleted;

  @override
  State<OxSplash> createState() => _OxSplashState();
}

class _OxSplashState extends State<OxSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Morph progress of O -> circular vinyl disk silhouette + groove fade-in.
  late final Animation<double> _morphProgress;

  /// Groove rings fade-in during second half of Frame 2.
  late final Animation<double> _grooveOpacity;

  /// X travel & shrink toward the center of the emerging disk.
  late final Animation<double> _xTravel;

  /// Pulsing accent glow once X reaches center (Frame 3).
  late final Animation<double> _glowPulse;

  /// Final settled flat center label with accent ring (Frame 4).
  late final Animation<double> _labelSettle;

  bool _didNotifyComplete = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );

    // Frame 1: 0.00 - 0.20 (0-400ms) static OX wordmark
    // Frame 2: 0.20 - 0.55 (400-1100ms) O morphs to disk, X moves/shrinks to center
    // Frame 3: 0.55 - 0.80 (1100-1600ms) glowing #E43415 center dot
    // Frame 4: 0.80 - 1.00 (1600-2000ms) settles into flat #0D0D0D label + accent ring

    _morphProgress = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 20),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 35,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 45),
    ]).animate(_controller);

    _grooveOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 28),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 27,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 45),
    ]).animate(_controller);

    _xTravel = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 20),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 35,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 45),
    ]).animate(_controller);

    _glowPulse = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 55),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 13,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.65)
            .chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.65, end: 0.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
    ]).animate(_controller);

    _labelSettle = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 78),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 22,
      ),
    ]).animate(_controller);

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_didNotifyComplete) {
        _didNotifyComplete = true;
        widget.onCompleted();
      }
    });

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: OxColors.background,
      child: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            const canvasSize = 240.0;
            const diskCenter = Offset(canvasSize / 2, canvasSize / 2);

            // In Frame 1, "O" sits slightly left of center and "X" slightly right of center.
            const oStartCenter = Offset(canvasSize / 2 - 26, canvasSize / 2);
            const xStartCenter = Offset(canvasSize / 2 + 28, canvasSize / 2);

            final xCurrentPos = Offset.lerp(
              xStartCenter,
              diskCenter,
              _xTravel.value,
            )!;
            final xScale = lerpDouble(1.0, 0.22, _xTravel.value)!;
            final xOpacity = (1.0 - (_glowPulse.value * 1.4)).clamp(0.0, 1.0) *
                (1.0 - _labelSettle.value);

            return SizedBox(
              width: canvasSize,
              height: canvasSize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size(canvasSize, canvasSize),
                    painter: _OxVinylMorphPainter(
                      morph: _morphProgress.value,
                      grooveOpacity: _grooveOpacity.value,
                      glow: _glowPulse.value,
                      settle: _labelSettle.value,
                      oStartCenter: oStartCenter,
                      diskCenter: diskCenter,
                    ),
                  ),
                  if (xOpacity > 0.01)
                    Positioned(
                      left: xCurrentPos.dx - 24,
                      top: xCurrentPos.dy - 28,
                      child: Transform.scale(
                        scale: xScale,
                        child: Opacity(
                          opacity: xOpacity,
                          child: const SizedBox(
                            width: 48,
                            height: 56,
                            child: Center(
                              child: Text(
                                'X',
                                style: TextStyle(
                                  color: OxColors.textPrimary,
                                  fontSize: 46,
                                  fontWeight: FontWeight.w200,
                                  height: 1.0,
                                  letterSpacing: 0,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OxVinylMorphPainter extends CustomPainter {
  _OxVinylMorphPainter({
    required this.morph,
    required this.grooveOpacity,
    required this.glow,
    required this.settle,
    required this.oStartCenter,
    required this.diskCenter,
  });

  final double morph;
  final double grooveOpacity;
  final double glow;
  final double settle;
  final Offset oStartCenter;
  final Offset diskCenter;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset.lerp(oStartCenter, diskCenter, morph)!;
    final halfW = lerpDouble(18.0, 92.0, morph)!;
    final halfH = lerpDouble(22.0, 92.0, morph)!;
    final cornerRadius = lerpDouble(18.0, 92.0, morph)!;

    final outerRect = Rect.fromCenter(
      center: center,
      width: halfW * 2,
      height: halfH * 2,
    );
    final outerRRect = RRect.fromRectAndRadius(
      outerRect,
      Radius.circular(cornerRadius),
    );

    // Build path for the O -> Disk silhouette.
    final diskPath = Path()..addRRect(outerRRect);

    // Fill fades from transparent (hollow letterform) to #0D0D0D vinyl silhouette.
    if (morph > 0.02) {
      final fillPaint = Paint()
        ..color = OxColors.surface.withValues(alpha: morph)
        ..style = PaintingStyle.fill;
      canvas.drawPath(diskPath, fillPaint);
    }

    // Outer stroke transitions from #F5F5F5 thin letterform to subtle disk rim.
    final rimColor = Color.lerp(
      OxColors.textPrimary,
      const Color(0xFF2B2B2B),
      morph,
    )!;
    final strokePaint = Paint()
      ..color = rimColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = lerpDouble(2.4, 1.4, morph)!;
    canvas.drawPath(diskPath, strokePaint);

    // Concentric vinyl groove rings fading in during Frame 2.
    if (grooveOpacity > 0.01) {
      const radiiFractions = [0.84, 0.70, 0.56, 0.42];
      for (final frac in radiiFractions) {
        final groovePaint = Paint()
          ..color = const Color(0xFF2E2E2E).withValues(alpha: 0.75 * grooveOpacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9;
        canvas.drawCircle(center, halfW * frac, groovePaint);
      }
    }

    // Frame 3: glowing circular #E43415 "power-on" dot at center.
    if (glow > 0.01) {
      final glowRadius = 13.0 + (glow * 3.0);
      final haloPaint = Paint()
        ..color = OxColors.accent.withValues(alpha: 0.42 * glow)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18);
      canvas.drawCircle(diskCenter, glowRadius * 1.45, haloPaint);

      final coreGlowPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            OxColors.textPrimary.withValues(alpha: 0.85 * glow),
            OxColors.accent.withValues(alpha: glow),
            OxColors.accent.withValues(alpha: 0.1 * glow),
          ],
        ).createShader(Rect.fromCircle(center: diskCenter, radius: glowRadius));
      canvas.drawCircle(diskCenter, glowRadius, coreGlowPaint);
    }

    // Frame 4: settled flat #0D0D0D vinyl center label with thin #E43415 accent ring.
    if (settle > 0.01) {
      final labelRadius = lerpDouble(14.0, 26.0, settle)!;
      final labelFill = Paint()
        ..color = OxColors.surface.withValues(alpha: settle)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(diskCenter, labelRadius, labelFill);

      final accentRing = Paint()
        ..color = OxColors.accent.withValues(alpha: settle)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      canvas.drawCircle(diskCenter, labelRadius, accentRing);

      final spindle = Paint()
        ..color = OxColors.textPrimary.withValues(alpha: settle * 0.9)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(diskCenter, math.max(2.5, 3.0 * settle), spindle);
    }
  }

  @override
  bool shouldRepaint(covariant _OxVinylMorphPainter oldDelegate) {
    return oldDelegate.morph != morph ||
        oldDelegate.grooveOpacity != grooveOpacity ||
        oldDelegate.glow != glow ||
        oldDelegate.settle != settle;
  }
}
