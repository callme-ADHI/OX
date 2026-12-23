import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/ox_theme.dart';

enum _DiskGestureMode {
  none,
  undecided,
  rotate,
  swipe,
}

/// Custom pan recognizer that claims drags inside the vinyl platter after 10px
/// so vertical tangential drags along the 3/9 o'clock edges are never stolen by
/// [PlayPage]'s outer vertical swipe-to-dismiss gesture (which activates at 18px).
class _VinylPanGestureRecognizer extends PanGestureRecognizer {
  _VinylPanGestureRecognizer({super.debugOwner});

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    return globalDistanceMoved.abs() >= VinylDisk._panAcceptDistancePx;
  }
}

/// Standalone, reusable realistic vinyl turntable platter widget for Ox.
///
/// Renders a physical 12-inch pressed micro-groove LP record with:
/// - Rotating grooved vinyl surface + track divider bands + dead-wax run-out
/// - Rotating center LP record label showcasing album art (or an etched Ox
///   pressing label fallback) with concentric stamper indent
/// - Stationary anisotropic "bow-tie" vinyl light reflection across the grooves
/// - Stationary machined steel center turntable spindle pin
///
/// Gesture-driven and decoupled from `PlayerService`:
/// - **Tap (<10px, <=220ms)**: emits [onTogglePlay] + single medium haptic pulse.
/// - **Fast horizontal swipe (>300 px/s)**: emits [onSkipNext] (left) or
///   [onSkipPrevious] (right) + 400ms platter swap animation + double medium haptic.
/// - **Rotational drag**: tracks finger angle relative to platter center using
///   wraparound-corrected `atan2` deltas, rotating the platter 1:1 with the
///   finger and emitting [onSeekRelative] using [degreesPerSecond] (`360° / 30s`).
/// - **Ticks**: emits `HapticFeedback.selectionClick()` every 6° (60 ticks/rev)
///   during both automatic playback spin and manual rotational seeking when
///   [hapticsEnabled] is true.
class VinylDisk extends StatefulWidget {
  const VinylDisk({
    super.key,
    required this.songId,
    required this.isPlaying,
    required this.currentPosition,
    required this.onSeekRelative,
    this.duration = Duration.zero,
    this.onTogglePlay,
    this.onSkipNext,
    this.onSkipPrevious,
    this.hapticsEnabled = true,
    this.albumArt,
    this.albumArtUrl,
    this.size = 290,
  });

  /// Shared rotation rate for both automatic playback spin and manual seeking:
  /// 1 full 360° revolution equals 30 real seconds (12°/s), keeping visual
  /// platter spin and time scrubbing permanently synchronized.
  static const double degreesPerSecond = 360.0 / 30.0;

  /// 60 discrete ticks per 360° rotation => 1 subtle click every 6°.
  static const double degreesPerTick = 360.0 / 60.0;

  /// Minimum horizontal end velocity (px/s) required for a swipe skip gesture.
  static const double swipeVelocityThreshold = 300.0;

  static const double _panAcceptDistancePx = 10.0;
  static const double _disambiguationDistancePx = 22.0;
  static const int _tapMaxDurationMs = 220;

  final String songId;
  final bool isPlaying;
  final Duration currentPosition;
  final Duration duration;
  final ImageProvider? albumArt;
  final String? albumArtUrl;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback? onTogglePlay;
  final VoidCallback? onSkipNext;
  final VoidCallback? onSkipPrevious;
  final bool hapticsEnabled;
  final double size;

  @override
  State<VinylDisk> createState() => _VinylDiskState();
}

class _VinylDiskState extends State<VinylDisk> with TickerProviderStateMixin {
  static final Duration _spinCycleDuration = Duration(
    milliseconds: ((360.0 / VinylDisk.degreesPerSecond) * 1000.0).round(),
  );

  late final AnimationController _spinController;
  late final AnimationController _decelController;
  late final AnimationController _swapController;

  double _currentAngleDegrees = 0.0;
  double _lastSpinValue = 0.0;
  double _lastDecelValue = 0.0;
  bool _suppressControllerTicks = false;
  double _degreesSinceLastTick = 0.0;
  double _pendingSeekDegrees = 0.0;

  _DiskGestureMode _gestureMode = _DiskGestureMode.none;
  bool _isPanActive = false;
  Offset? _pointerDownPos;
  Duration? _pointerDownTime;
  Offset? _pointerUpPos;
  Duration? _pointerUpTime;
  Offset? _latestPointerPos;
  Duration? _latestPointerTime;
  Offset? _panOriginPos;
  Duration? _panOriginTime;
  double? _lastTouchAngleDeg;

  Timer? _skipHapticTimer;
  final GlobalKey _diskKey = GlobalKey();

  ImageProvider? _displayedArt;
  ImageProvider? _pendingArt;
  bool _swappedInCurrentTransition = false;
  int _lastSkipDirection = 0;

  @override
  void initState() {
    super.initState();
    _displayedArt = _resolveArtProvider(widget.albumArt, widget.albumArtUrl);

    _spinController = AnimationController(
      vsync: this,
      duration: _spinCycleDuration,
    )..addListener(_onSpinTick);

    _decelController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    )..addListener(_onDecelTick);

    _swapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 440),
    )..addListener(_onSwapTick);

    if (widget.isPlaying) {
      _startSpin();
    }
  }

  @override
  void didUpdateWidget(covariant VinylDisk oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.songId != widget.songId) {
      _pendingArt = _resolveArtProvider(widget.albumArt, widget.albumArtUrl);
      if (_swapController.isAnimating && _swapController.value < 0.5) {
        _swappedInCurrentTransition = false;
      } else if (_swapController.isAnimating && _swapController.value >= 0.5) {
        setState(() {
          _displayedArt = _pendingArt;
        });
      } else {
        _startSwapAnimation();
      }
    } else if (oldWidget.albumArt != widget.albumArt ||
        oldWidget.albumArtUrl != widget.albumArtUrl) {
      _displayedArt = _resolveArtProvider(widget.albumArt, widget.albumArtUrl);
    }

    if (oldWidget.isPlaying != widget.isPlaying && !_isPanActive) {
      if (widget.isPlaying) {
        _startSpin();
      } else {
        _torqueStop();
      }
    }
  }

  @override
  void dispose() {
    _skipHapticTimer?.cancel();
    _spinController.dispose();
    _decelController.dispose();
    _swapController.dispose();
    super.dispose();
  }

  static double _normalize360(double degrees) {
    final wrapped = degrees % 360.0;
    return wrapped < 0.0 ? wrapped + 360.0 : wrapped;
  }

  ImageProvider? _resolveArtProvider(ImageProvider? explicit, String? urlOrPath) {
    if (explicit != null) return explicit;
    final raw = urlOrPath?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return NetworkImage(raw);
    }
    final file = File(raw);
    if (file.existsSync()) {
      return FileImage(file);
    }
    return null;
  }

  void _startSpin() {
    _decelController.stop();
    _suppressControllerTicks = true;
    _spinController.value = 0.0;
    _lastSpinValue = 0.0;
    _suppressControllerTicks = false;
    _spinController.repeat();
  }

  void _torqueStop() {
    _spinController.stop();
    _suppressControllerTicks = true;
    _decelController.value = 0.0;
    _lastDecelValue = 0.0;
    _suppressControllerTicks = false;
    _decelController.forward();
  }

  void _startSwapAnimation() {
    _swappedInCurrentTransition = false;
    _swapController
      ..reset()
      ..forward();
  }

  void _applyRotationDelta(double deltaDegrees) {
    _currentAngleDegrees = _normalize360(_currentAngleDegrees + deltaDegrees);

    _degreesSinceLastTick += deltaDegrees.abs();
    while (_degreesSinceLastTick >= VinylDisk.degreesPerTick) {
      _degreesSinceLastTick -= VinylDisk.degreesPerTick;
      if (widget.hapticsEnabled) {
        unawaited(HapticFeedback.selectionClick());
      }
    }

    if (mounted) {
      setState(() {});
    }
  }

  void _onSpinTick() {
    if (_suppressControllerTicks || _isPanActive) return;
    final current = _spinController.value;
    var deltaNorm = current - _lastSpinValue;
    if (deltaNorm < 0.0) {
      deltaNorm += 1.0;
    }
    _lastSpinValue = current;

    final deltaDegrees = deltaNorm * 360.0;
    if (deltaDegrees > 0.0) {
      _applyRotationDelta(deltaDegrees);
    }
  }

  void _onDecelTick() {
    if (_suppressControllerTicks || _isPanActive) return;
    final eased = Curves.easeOutCubic.transform(_decelController.value);
    final deltaFraction = eased - _lastDecelValue;
    _lastDecelValue = eased;

    final deltaDegrees = deltaFraction * 9.5;
    if (deltaDegrees > 0.0) {
      _applyRotationDelta(deltaDegrees);
    }
  }

  void _onSwapTick() {
    if (!_swappedInCurrentTransition && _swapController.value >= 0.5) {
      _swappedInCurrentTransition = true;
      _displayedArt = _pendingArt;
    }
    setState(() {});
  }

  double _touchAngleDegrees(Offset globalPosition) {
    final renderBox =
        _diskKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return 0.0;
    final center = renderBox.localToGlobal(
      Offset(renderBox.size.width / 2.0, renderBox.size.height / 2.0),
    );
    final dx = globalPosition.dx - center.dx;
    final dy = globalPosition.dy - center.dy;
    return math.atan2(dy, dx) * 180.0 / math.pi;
  }

  void _fireTapHaptic() {
    if (!widget.hapticsEnabled) return;
    unawaited(HapticFeedback.mediumImpact());
  }

  void _fireSkipHaptic() {
    if (!widget.hapticsEnabled) return;
    unawaited(HapticFeedback.mediumImpact());
    _skipHapticTimer?.cancel();
    _skipHapticTimer = Timer(const Duration(milliseconds: 80), () {
      if (mounted && widget.hapticsEnabled) {
        unawaited(HapticFeedback.mediumImpact());
      }
    });
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pointerDownPos = event.position;
    _pointerDownTime = event.timeStamp;
    _pointerUpPos = null;
    _pointerUpTime = null;
    _latestPointerPos = event.position;
    _latestPointerTime = event.timeStamp;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    _latestPointerPos = event.position;
    _latestPointerTime = event.timeStamp;
  }

  void _handlePointerUp(PointerUpEvent event) {
    _pointerUpPos = event.position;
    _pointerUpTime = event.timeStamp;
    _latestPointerPos = event.position;
    _latestPointerTime = event.timeStamp;
  }

  void _handleTap() {
    final downPos = _pointerDownPos;
    final upPos = _pointerUpPos;
    final downTime = _pointerDownTime;
    final upTime = _pointerUpTime;

    if (downPos != null && upPos != null) {
      final movedDistance = (upPos - downPos).distance;
      if (movedDistance >= VinylDisk._panAcceptDistancePx) {
        return;
      }
    }
    if (downTime != null && upTime != null) {
      final heldMs = (upTime - downTime).inMilliseconds;
      if (heldMs > VinylDisk._tapMaxDurationMs) {
        return;
      }
    }

    _fireTapHaptic();
    widget.onTogglePlay?.call();
  }

  void _handlePanStart(DragStartDetails details) {
    _isPanActive = true;
    _gestureMode = _DiskGestureMode.undecided;
    _spinController.stop();
    _decelController.stop();

    _panOriginPos = _pointerDownPos ?? details.globalPosition;
    _panOriginTime = _pointerDownTime ?? details.sourceTimeStamp;
    _lastTouchAngleDeg = _touchAngleDegrees(_panOriginPos!);
    _pendingSeekDegrees = 0.0;
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!_isPanActive) return;

    if (_gestureMode == _DiskGestureMode.undecided) {
      final origin = _panOriginPos ?? details.globalPosition;
      final totalDelta = details.globalPosition - origin;
      if (totalDelta.distance < VinylDisk._disambiguationDistancePx) {
        return;
      }

      final originTime = _panOriginTime;
      final latestTime = details.sourceTimeStamp ?? _latestPointerTime;
      final elapsedUs = (originTime != null && latestTime != null)
          ? (latestTime - originTime).inMicroseconds
          : 0;
      final speedPxPerSec =
          elapsedUs > 0 ? totalDelta.distance / (elapsedUs / 1000000.0) : 0.0;
      final isDominantlyHorizontal =
          totalDelta.dx.abs() > totalDelta.dy.abs() * 1.35;

      if (isDominantlyHorizontal &&
          speedPxPerSec >= VinylDisk.swipeVelocityThreshold) {
        _gestureMode = _DiskGestureMode.swipe;
        return;
      }

      _gestureMode = _DiskGestureMode.rotate;
      _processRotateStep(details.globalPosition);
      return;
    }

    if (_gestureMode == _DiskGestureMode.rotate) {
      _processRotateStep(details.globalPosition);
    }
  }

  void _processRotateStep(Offset globalPosition) {
    final currentAngle = _touchAngleDegrees(globalPosition);
    final prevAngle = _lastTouchAngleDeg;
    _lastTouchAngleDeg = currentAngle;
    if (prevAngle == null) return;

    var deltaAngle = currentAngle - prevAngle;

    // Wraparound correction across the atan2 -180° / +180° seam:
    // Without normalizing deltaAngle into [-180°, +180°], crossing the 9 o'clock
    // boundary produces a ±355° spike that jumps ~30s or reverses scrub direction.
    if (deltaAngle > 180.0) deltaAngle -= 360.0;
    if (deltaAngle < -180.0) deltaAngle += 360.0;

    if (deltaAngle == 0.0) return;

    _applyRotationDelta(deltaAngle);

    // Map degrees to time via the shared degreesPerSecond constant (360° / 30s = 12°/s).
    _pendingSeekDegrees += deltaAngle;
    final deltaSeconds = _pendingSeekDegrees / VinylDisk.degreesPerSecond;
    final deltaMs = (deltaSeconds * 1000.0).round();
    if (deltaMs != 0) {
      _pendingSeekDegrees -= (deltaMs / 1000.0) * VinylDisk.degreesPerSecond;
      widget.onSeekRelative(Duration(milliseconds: deltaMs));
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    final mode = _gestureMode;
    final origin = _panOriginPos;
    final endPos = _latestPointerPos;
    final totalDelta =
        (origin != null && endPos != null) ? (endPos - origin) : Offset.zero;
    final isDominantlyHorizontal =
        totalDelta.dx.abs() > totalDelta.dy.abs() * 1.35;
    final vx = details.velocity.pixelsPerSecond.dx;

    if (mode == _DiskGestureMode.undecided &&
        !isDominantlyHorizontal &&
        endPos != null &&
        totalDelta.distance >= VinylDisk._panAcceptDistancePx) {
      _processRotateStep(endPos);
    }

    _endPanAndResumeSpin();

    final allowSwipe = mode == _DiskGestureMode.swipe ||
        (mode == _DiskGestureMode.undecided && isDominantlyHorizontal);

    if (allowSwipe) {
      if (vx < -VinylDisk.swipeVelocityThreshold) {
        _triggerSkip(isNext: true);
      } else if (vx > VinylDisk.swipeVelocityThreshold) {
        _triggerSkip(isNext: false);
      }
    }
  }

  void _handlePanCancel() {
    _endPanAndResumeSpin();
  }

  void _endPanAndResumeSpin() {
    if (!_isPanActive) return;
    _isPanActive = false;
    _gestureMode = _DiskGestureMode.none;
    _panOriginPos = null;
    _panOriginTime = null;
    _lastTouchAngleDeg = null;
    _pendingSeekDegrees = 0.0;

    if (widget.isPlaying) {
      _startSpin();
    }
  }

  void _triggerSkip({required bool isNext}) {
    _lastSkipDirection = isNext ? -1 : 1;
    _pendingArt = _displayedArt;
    _fireSkipHaptic();
    _startSwapAnimation();
    if (isNext) {
      widget.onSkipNext?.call();
    } else {
      widget.onSkipPrevious?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final platterSize = widget.size;
    final labelDiameter = platterSize * 0.45;

    // 440ms track-change swap animation with directional vinyl slide + zoom:
    // 0–220ms glides out (1.0 -> 0.82), 220–440ms settles in (0.82 -> 1.0).
    double swapScale = 1.0;
    double swapOpacity = 1.0;
    double swapOffsetX = 0.0;
    if (_swapController.isAnimating) {
      final t = _swapController.value;
      if (t < 0.5) {
        final outProgress = Curves.easeInCubic.transform(t * 2.0);
        swapScale = 1.0 - (0.18 * outProgress);
        swapOpacity = 1.0 - outProgress;
        swapOffsetX = _lastSkipDirection * 32.0 * outProgress;
      } else {
        final inProgress = Curves.easeOutCubic.transform((t - 0.5) * 2.0);
        swapScale = 0.82 + (0.18 * inProgress);
        swapOpacity = inProgress;
        swapOffsetX = -_lastSkipDirection * 32.0 * (1.0 - inProgress);
      }
    }

    return Semantics(
      label: 'Vinyl platter',
      value: formatDuration(widget.currentPosition),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            () => TapGestureRecognizer(debugOwner: this),
            (instance) {
              instance.onTap = _handleTap;
            },
          ),
          _VinylPanGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<_VinylPanGestureRecognizer>(
            () => _VinylPanGestureRecognizer(debugOwner: this),
            (instance) {
              instance
                ..onStart = _handlePanStart
                ..onUpdate = _handlePanUpdate
                ..onEnd = _handlePanEnd
                ..onCancel = _handlePanCancel;
            },
          ),
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerUp,
          child: SizedBox(
            key: _diskKey,
            width: platterSize,
            height: platterSize,
            child: Transform.translate(
              offset: Offset(swapOffsetX, 0),
              child: Transform.scale(
                scale: swapScale,
                child: Opacity(
                  opacity: swapOpacity.clamp(0.0, 1.0),
                  child: Container(
                  width: platterSize,
                  height: platterSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.9),
                        blurRadius: 26,
                        spreadRadius: 2,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Layer 1 (Rotating): pressed black vinyl micro-grooves + center LP label artwork.
                      Transform.rotate(
                        angle: _currentAngleDegrees * math.pi / 180.0,
                        child: SizedBox(
                          width: platterSize,
                          height: platterSize,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              CustomPaint(
                                size: Size(platterSize, platterSize),
                                painter: _VinylSurfacePainter(),
                              ),
                              SizedBox(
                                width: labelDiameter,
                                height: labelDiameter,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    ClipOval(
                                      child: _displayedArt != null
                                          ? Image(
                                              image: _displayedArt!,
                                              width: labelDiameter,
                                              height: labelDiameter,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) =>
                                                  _RealisticCenterLabelFallback(
                                                diameter: labelDiameter,
                                              ),
                                            )
                                          : _RealisticCenterLabelFallback(
                                              diameter: labelDiameter,
                                            ),
                                    ),
                                    IgnorePointer(
                                      child: CustomPaint(
                                        size: Size(labelDiameter, labelDiameter),
                                        painter: _LabelPressOverlayPainter(),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Layer 2 (Stationary): diagonal room-light bow-tie reflection on grooves.
                      IgnorePointer(
                        child: CustomPaint(
                          size: Size(platterSize, platterSize),
                          painter: _StationaryLightSheenPainter(),
                        ),
                      ),

                      // Layer 3 (Stationary): machined chrome center turntable spindle pin.
                      IgnorePointer(
                        child: CustomPaint(
                          size: const Size(24, 24),
                          painter: _MachinedSpindlePainter(),
                        ),
                      ),
                    ],
                  ),
                ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pressed black 12-inch vinyl LP surface with outer raised lip, multi-band
/// micro-grooves, glossy divider lands, and smooth dead-wax run-out ring.
class _VinylSurfacePainter extends CustomPainter {
  static final List<({double radiusFraction, double angleRad, double alpha})>
      _microSpecks = _buildSpecks();

  static List<({double radiusFraction, double angleRad, double alpha})>
      _buildSpecks() {
    final rng = math.Random(1984);
    return List.generate(90, (_) {
      return (
        radiusFraction: 0.50 + rng.nextDouble() * 0.46,
        angleRad: rng.nextDouble() * math.pi * 2.0,
        alpha: 0.03 + rng.nextDouble() * 0.04,
      );
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final radius = size.width / 2.0;

    // Base pressed black vinyl slab.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFF0A0A0A),
            Color(0xFF101010),
            Color(0xFF090909),
            Color(0xFF060606),
          ],
          stops: [0.42, 0.68, 0.90, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    // Glossy outer chamfer lip.
    canvas.drawCircle(
      center,
      radius - 1.2,
      Paint()
        ..color = const Color(0xFF282828)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(
      center,
      radius - 2.6,
      Paint()
        ..color = const Color(0xFF050505)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Concentric pressed micro-grooves separated by smoother track-divider lands.
    const dividerFractions = [0.855, 0.74, 0.625];
    const int grooveCount = 46;
    for (var i = 0; i < grooveCount; i++) {
      final frac = 0.525 + (i / (grooveCount - 1)) * 0.44;
      final nearDivider = dividerFractions.any((d) => (frac - d).abs() < 0.011);
      if (nearDivider) continue;

      final isHighlightWall = i % 3 == 0;
      canvas.drawCircle(
        center,
        radius * frac,
        Paint()
          ..color = isHighlightWall
              ? const Color(0xFF1C1C1C)
              : const Color(0xFF040404)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isHighlightWall ? 0.65 : 0.85,
      );
    }

    // Smooth glossy track-divider lands & run-out matrix ring near label.
    for (final d in dividerFractions) {
      canvas.drawCircle(
        center,
        radius * d,
        Paint()
          ..color = const Color(0xFF060606)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
    }

    // Dead-wax run-out glossy zone + faint run-out groove near label edge.
    canvas.drawCircle(
      center,
      radius * 0.485,
      Paint()
        ..color = const Color(0xFF1A1A1A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7,
    );

    // Technics-inspired machined strobe dots along the outer turntable rim so
    // constant 30s/rev motion reads with unmistakable precision.
    const int strobeDots = 60;
    final strobePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill;
    final strobeR = radius * 0.968;
    for (var i = 0; i < strobeDots; i++) {
      final theta = (i / strobeDots) * math.pi * 2.0;
      canvas.drawCircle(
        Offset(
          center.dx + strobeR * math.cos(theta),
          center.dy + strobeR * math.sin(theta),
        ),
        i % 5 == 0 ? 1.05 : 0.65,
        strobePaint,
      );
    }

    // Subtle rotational vinyl grain glints so 12°/s platter rotation stays visible.
    final glintPaint = Paint()..style = PaintingStyle.fill;
    for (final speck in _microSpecks) {
      glintPaint.color = Colors.white.withValues(alpha: speck.alpha);
      final r = radius * speck.radiusFraction;
      canvas.drawCircle(
        Offset(
          center.dx + r * math.cos(speck.angleRad),
          center.dy + r * math.sin(speck.angleRad),
        ),
        0.65,
        glintPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Center paper label fallback when a track has no embedded album artwork:
/// renders a classic Ox 33⅓ RPM center label with subtle asymmetric side marker.
class _RealisticCenterLabelFallback extends StatelessWidget {
  const _RealisticCenterLabelFallback({required this.diameter});

  final double diameter;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(diameter, diameter),
      painter: _FallbackLabelPainter(),
    );
  }
}

class _FallbackLabelPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final radius = size.width / 2.0;

    // Matte charcoal record label paper.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFF1E1E1E),
            Color(0xFF141414),
            Color(0xFF0E0E0E),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    // Accent crimson upper label header segment.
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, radius * 0.64),
      Paint()..color = OxColors.accent.withValues(alpha: 0.9),
    );
    canvas.restore();

    // Crisp horizontal dividing rule across the label.
    canvas.drawLine(
      Offset(0, radius * 0.64),
      Offset(size.width, radius * 0.64),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.55)
        ..strokeWidth = 1.2,
    );

    // Printed typography inside the upper & lower label halves.
    _paintCenteredText(
      canvas,
      text: 'OX',
      center: Offset(center.dx, radius * 0.36),
      style: TextStyle(
        color: OxColors.textPrimary,
        fontSize: (size.width * 0.14).clamp(9.0, 18.0),
        fontWeight: FontWeight.w800,
        letterSpacing: 2.0,
      ),
    );

    _paintCenteredText(
      canvas,
      text: '33⅓ RPM',
      center: Offset(center.dx, radius * 1.48),
      style: TextStyle(
        color: OxColors.textSecondary,
        fontSize: (size.width * 0.085).clamp(6.5, 11.0),
        fontWeight: FontWeight.w600,
        letterSpacing: 1.1,
      ),
    );

    // Asymmetric "SIDE A" marker dot to make rotation direction visually clear.
    canvas.drawCircle(
      Offset(center.dx + radius * 0.48, center.dy + radius * 0.12),
      (size.width * 0.032).clamp(2.5, 4.5),
      Paint()..color = OxColors.accent,
    );
  }

  void _paintCenteredText(
    Canvas canvas, {
    required String text,
    required Offset center,
    required TextStyle style,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2.0, center.dy - tp.height / 2.0),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Pressed concentric stamper indentation + matte paper trim over the center LP label.
class _LabelPressOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final radius = size.width / 2.0;

    // Classic vinyl stamper press ring around center area.
    canvas.drawCircle(
      center,
      radius * 0.64,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(
      center,
      radius * 0.64 + 1.1,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7,
    );

    // Matte outer paper border around artwork label.
    canvas.drawCircle(
      center,
      radius - 0.8,
      Paint()
        ..color = const Color(0xFF1F1F1F)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Stationary overhead studio lamp specular "bow-tie" sheen clipped cleanly to the
/// vinyl groove annulus so the center album-art label stays sharp and unwashed.
class _StationaryLightSheenPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final radius = size.width / 2.0;
    final outerRect = Rect.fromCircle(center: center, radius: radius * 0.985);
    final innerRect = Rect.fromCircle(center: center, radius: radius * 0.455);

    final annulus = Path()
      ..addOval(outerRect)
      ..addOval(innerRect)
      ..fillType = PathFillType.evenOdd;

    canvas.save();
    canvas.clipPath(annulus);

    // Iconic diagonal opposing anisotropic specular light fans across LP grooves.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = SweepGradient(
          transform: const GradientRotation(-0.62),
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.03),
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.12),
            Colors.white.withValues(alpha: 0.03),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.08, 0.16, 0.25, 0.50, 0.58, 0.66, 0.78],
        ).createShader(outerRect),
    );

    canvas.restore();

    // Subtle top-left rim bevel highlight on vinyl LP edge + warm lower rim glint.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 1.0),
      -math.pi * 0.88,
      math.pi * 0.62,
      false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 1.0),
      math.pi * 0.12,
      math.pi * 0.56,
      false,
      Paint()
        ..color = OxColors.accent.withValues(alpha: 0.10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Brushed steel turntable center spindle pin + recessed hole shadow.
class _MachinedSpindlePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2.0, size.height / 2.0);

    // Dark recessed center hole rim.
    canvas.drawCircle(
      center,
      8.2,
      Paint()..color = Colors.black.withValues(alpha: 0.82),
    );

    // Subtle spindle drop shadow onto label.
    canvas.drawCircle(
      center + const Offset(1.0, 1.3),
      5.6,
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );

    // Machined metallic aluminum/chrome spindle pin.
    final pinRect = Rect.fromCircle(center: center, radius: 5.4);
    canvas.drawCircle(
      center,
      5.4,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.35),
          colors: [
            Color(0xFFF0F0F0),
            Color(0xFFA0A0A0),
            Color(0xFF424242),
          ],
          stops: [0.0, 0.55, 1.0],
        ).createShader(pinRect),
    );

    canvas.drawCircle(
      center,
      5.4,
      Paint()
        ..color = const Color(0xFF1A1A1A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
