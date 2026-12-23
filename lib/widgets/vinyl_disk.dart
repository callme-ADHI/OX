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

/// Standalone, reusable vintage vinyl turntable platter widget for Ox.
///
/// Gesture-driven and decoupled from `PlayerService`:
/// - **Tap (<10px, <=220ms)**: emits [onTogglePlay] + single medium haptic pulse.
/// - **Fast horizontal swipe (>300 px/s)**: emits [onSkipNext] (left) or
///   [onSkipPrevious] (right) + 400ms platter swap animation + double medium haptic.
/// - **Rotational drag**: tracks finger angle relative to platter center using
///   wraparound-corrected `atan2` deltas, rotating the platter 1:1 with the
///   finger and emitting [onSeekRelative] using the shared [degreesPerSecond] rate.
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
    this.onTogglePlay,
    this.onSkipNext,
    this.onSkipPrevious,
    this.hapticsEnabled = true,
    this.albumArt,
    this.albumArtUrl,
    this.size = 290,
    this.showTonearm = true,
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

  /// Unique key for the active track, used to detect track changes.
  final String songId;

  /// Whether playback is currently active.
  final bool isPlaying;

  /// Current playback position of the active track.
  final Duration currentPosition;

  /// Optional explicit image provider for album art.
  final ImageProvider? albumArt;

  /// Optional file path or HTTP/HTTPS URL for album art when [albumArt] is omitted.
  final String? albumArtUrl;

  /// Emitted during manual rotation drag. Positive = forward (clockwise).
  final ValueChanged<Duration> onSeekRelative;

  /// Emitted on single tap inside the disk.
  final VoidCallback? onTogglePlay;

  /// Emitted on fast horizontal swipe left (`vx < -300 px/s`).
  final VoidCallback? onSkipNext;

  /// Emitted on fast horizontal swipe right (`vx > +300 px/s`).
  final VoidCallback? onSkipPrevious;

  /// Mirrors `profileProvider.hapticsEnabled`. Disables all disk haptics when false.
  final bool hapticsEnabled;

  /// Diameter of the vinyl platter in logical pixels.
  final double size;

  /// Whether to draw the decorative static tonearm at the upper-right edge.
  final bool showTonearm;

  @override
  State<VinylDisk> createState() => _VinylDiskState();
}

class _VinylDiskState extends State<VinylDisk> with TickerProviderStateMixin {
  /// Spin duration derived directly from [VinylDisk.degreesPerSecond] (30s / 360°).
  static final Duration _spinCycleDuration = Duration(
    milliseconds: ((360.0 / VinylDisk.degreesPerSecond) * 1000.0).round(),
  );

  late final AnimationController _spinController;
  late final AnimationController _decelController;
  late final AnimationController _swapController;

  /// Canonical platter angle in degrees [0, 360), shared between visual rendering,
  /// automatic playback rotation, pause deceleration, and manual seek math.
  double _currentAngleDegrees = 0.0;
  double _lastSpinValue = 0.0;
  double _lastDecelValue = 0.0;
  bool _suppressControllerTicks = false;

  /// Remainder-preserving counter accumulating rotated degrees across both spin and drag.
  double _degreesSinceLastTick = 0.0;

  /// Sub-millisecond residual seek degrees preserved across dense touch frames.
  double _pendingSeekDegrees = 0.0;

  // Gesture state machine fields.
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
      duration: const Duration(milliseconds: 400),
    )..addListener(_onDecelTick);

    _swapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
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
      // If a swipe gesture already kicked off the swap-out phase, let it continue
      // smoothly into the new art without snapping back to frame 0.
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
    // Keep _currentAngleDegrees untouched so spin resumes seamlessly from the
    // exact angle where pause or manual drag left off.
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

    // Track magnitude regardless of spin direction and fire one tick every 6°,
    // preserving the remainder so ticks stay evenly spaced across varying speeds.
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
      // Handle linear controller repeat cycle wraparound (1.0 -> 0.0).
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
    final eased = Curves.easeOut.transform(_decelController.value);
    final deltaFraction = eased - _lastDecelValue;
    _lastDecelValue = eased;

    // Smooth ~6° inertia coast over 400ms simulating turntable platter mass.
    final deltaDegrees = deltaFraction * 6.0;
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

  /// Computes touch point angle relative to disk center in degrees (-180..+180].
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
        // Fast horizontal gesture across the disk -> commit exclusively to swipe skip.
        _gestureMode = _DiskGestureMode.swipe;
        return;
      }

      // Tangential / circular or slow drag -> commit exclusively to rotational seeking.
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

    // Rotate disk visuals 1:1 with the finger and emit 6° tick haptics.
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

    // Handle short tangential micro-drags (10px–22px) cleanly on lift if undecided.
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

    // 400ms track-change swap animation: 0–200ms out (1.0 -> 0.8), 200–400ms in (0.8 -> 1.0).
    double swapScale = 1.0;
    double swapOpacity = 1.0;
    if (_swapController.isAnimating) {
      final t = _swapController.value;
      if (t < 0.5) {
        final outProgress = Curves.easeInCubic.transform(t * 2.0);
        swapScale = 1.0 - (0.2 * outProgress);
        swapOpacity = 1.0 - outProgress;
      } else {
        final inProgress = Curves.easeOutCubic.transform((t - 0.5) * 2.0);
        swapScale = 0.8 + (0.2 * inProgress);
        swapOpacity = inProgress;
      }
    }

    return Semantics(
      label: 'Vinyl platter',
      value: formatDuration(widget.currentPosition),
      child: SizedBox(
        width: platterSize + 36,
        height: platterSize + 18,
        child: Stack(
          alignment: Alignment.center,
          children: [
            RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                TapGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  () => TapGestureRecognizer(debugOwner: this),
                  (instance) {
                    instance.onTap = _handleTap;
                  },
                ),
                _VinylPanGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                    _VinylPanGestureRecognizer>(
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
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Rotating platter: art + groove rings + subtle grain.
                      Transform.rotate(
                        angle: _currentAngleDegrees * math.pi / 180.0,
                        child: Transform.scale(
                          scale: swapScale,
                          child: Opacity(
                            opacity: swapOpacity.clamp(0.0, 1.0),
                            child: SizedBox(
                              width: platterSize,
                              height: platterSize,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  ClipOval(
                                    child: _displayedArt != null
                                        ? Image(
                                            image: _displayedArt!,
                                            width: platterSize,
                                            height: platterSize,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, _, _) =>
                                                _FallbackVinylArt(
                                              size: platterSize,
                                            ),
                                          )
                                        : _FallbackVinylArt(size: platterSize),
                                  ),
                                  IgnorePointer(
                                    child: CustomPaint(
                                      size: Size(platterSize, platterSize),
                                      painter: _VinylGroovesPainter(),
                                    ),
                                  ),
                                  IgnorePointer(
                                    child: ClipOval(
                                      child: CustomPaint(
                                        size: Size(platterSize, platterSize),
                                        painter: _GrainOverlayPainter(),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Stationary turntable spindle & center label (#0D0D0D + #E43415 ring).
                      IgnorePointer(
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: OxColors.surface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: OxColors.accent,
                              width: 1.6,
                            ),
                          ),
                          child: Center(
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: const BoxDecoration(
                                color: OxColors.textPrimary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Decorative static tonearm resting at upper-right platter edge.
            if (widget.showTonearm)
              Positioned(
                top: 2,
                right: 4,
                child: IgnorePointer(
                  child: CustomPaint(
                    size: const Size(74, 152),
                    painter: _TonearmPainter(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FallbackVinylArt extends StatelessWidget {
  const _FallbackVinylArt({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: [
            Color(0xFF23110D),
            Color(0xFF110A08),
            Color(0xFF0A0A0A),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.album_outlined,
          size: size * 0.38,
          color: OxColors.accent.withValues(alpha: 0.72),
        ),
      ),
    );
  }
}

class _VinylGroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    canvas.drawCircle(
      center,
      radius - 0.8,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    const fractions = [0.88, 0.72, 0.56, 0.40];
    for (final f in fractions) {
      canvas.drawCircle(
        center,
        radius * f,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.34)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
      canvas.drawCircle(
        center,
        (radius * f) - 1.2,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.06)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GrainOverlayPainter extends CustomPainter {
  static final List<Offset> _specks = _generateSpecks();

  static List<Offset> _generateSpecks() {
    final rng = math.Random(42);
    return List<Offset>.generate(
      280,
      (_) => Offset(rng.nextDouble(), rng.nextDouble()),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final lightPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 1.0;
    final darkPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.065)
      ..strokeWidth = 1.0;

    for (var i = 0; i < _specks.length; i++) {
      final pt = Offset(
        _specks[i].dx * size.width,
        _specks[i].dy * size.height,
      );
      canvas.drawCircle(pt, 0.7, i.isEven ? lightPaint : darkPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _TonearmPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Offset(size.width - 18, 18);
    final elbow = Offset(size.width - 28, size.height * 0.68);
    final headEnd = Offset(18, size.height - 16);

    canvas.drawCircle(
      pivot,
      12,
      Paint()..color = const Color(0xFF1A1A1A),
    );
    canvas.drawCircle(
      pivot,
      12,
      Paint()
        ..color = const Color(0xFF333333)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(
      pivot,
      4.5,
      Paint()..color = const Color(0xFF6B6B6B),
    );

    final armPath = Path()
      ..moveTo(pivot.dx, pivot.dy)
      ..lineTo(elbow.dx, elbow.dy)
      ..lineTo(headEnd.dx, headEnd.dy);

    canvas.drawPath(
      armPath,
      Paint()
        ..color = const Color(0xFF7D7D7D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.save();
    canvas.translate(headEnd.dx, headEnd.dy);
    canvas.rotate(-0.48);
    final cartRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-6, -4, 14, 9),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(cartRect, Paint()..color = const Color(0xFF242424));
    canvas.drawCircle(
      const Offset(-3, 2),
      1.6,
      Paint()..color = OxColors.accent,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
