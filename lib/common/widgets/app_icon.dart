import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import 'app_icon_paths.dart';

/// The app's vector artwork, with the same sizing and semantics as [Icon].
class AppIcon extends Icon {
  const AppIcon(
    super.icon, {
    super.key,
    super.size,
    super.fill,
    super.weight,
    super.grade,
    super.opticalSize,
    super.color,
    super.shadows,
    super.semanticLabel,
    super.textDirection,
    super.applyTextScaling,
    super.blendMode,
    super.fontWeight,
  });

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace('lib/common/widgets/app_icon.dart::AppIcon.build');
    assert(textDirection != null || debugCheckHasDirectionality(context));
    final direction = textDirection ?? Directionality.of(context);
    final theme = IconTheme.of(context);
    final tentativeSize = size ?? theme.size ?? kDefaultFontSize;
    final iconSize = (applyTextScaling ?? theme.applyTextScaling ?? false)
        ? MediaQuery.textScalerOf(context).scale(tentativeSize)
        : tentativeSize;
    final data = icon;
    if (data == null) {
      return Semantics(
        label: semanticLabel,
        child: SizedBox.square(dimension: iconSize),
      );
    }
    final iconColor = color ?? theme.color!;
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: iconSize,
          child: Center(
            child: SizedBox.square(
              dimension: iconSize,
              child: _VectorIcon(
                icon: data,
                color: iconColor.withValues(
                  alpha: iconColor.a * (theme.opacity ?? 1),
                ),
                shadows: shadows ?? theme.shadows,
                blendMode: blendMode ?? BlendMode.srcOver,
                mirrored:
                    data.matchTextDirection && direction == TextDirection.rtl,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final _pathCache = <IconData, List<Path>>{};

List<Path> _pathsFor(IconData icon) {
  AppLog.instance.trace('lib/common/widgets/app_icon.dart::_pathsFor');
  final cached = _pathCache[icon];
  if (cached != null) return cached;
  final geometry = appIconPaths[icon];
  assert(geometry != null, 'Missing AppIcon vector geometry for $icon');
  final paths = <Path>[];
  for (final commands in geometry!) {
    final path = Path();
    var i = 0;
    while (i < commands.length) {
      switch (commands[i++].toInt()) {
        case 0:
          path.moveTo(commands[i++], commands[i++]);
        case 1:
          path.lineTo(commands[i++], commands[i++]);
        case 2:
          path.cubicTo(
            commands[i++],
            commands[i++],
            commands[i++],
            commands[i++],
            commands[i++],
            commands[i++],
          );
        case 3:
          path.quadraticBezierTo(
            commands[i++],
            commands[i++],
            commands[i++],
            commands[i++],
          );
        case 4:
          final end = Offset(commands[i++], commands[i++]);
          final radius = Radius.elliptical(commands[i++], commands[i++]);
          final rotation = commands[i++];
          final largeArc = commands[i++] != 0;
          final clockwise = commands[i++] != 0;
          path.arcToPoint(
            end,
            radius: radius,
            rotation: rotation,
            largeArc: largeArc,
            clockwise: clockwise,
          );
        case 5:
          path.close();
        case 6:
          final cx = commands[i++];
          final cy = commands[i++];
          final rx = commands[i++];
          final ry = commands[i++];
          path.addOval(
            Rect.fromCenter(
              center: Offset(cx, cy),
              width: rx * 2,
              height: ry * 2,
            ),
          );
        case 7:
          final rect = Rect.fromLTWH(
            commands[i++],
            commands[i++],
            commands[i++],
            commands[i++],
          );
          path.addRRect(
            RRect.fromRectAndRadius(
              rect,
              Radius.elliptical(commands[i++], commands[i++]),
            ),
          );
        default:
          throw StateError('Unknown AppIcon vector opcode: ${commands[i - 1]}');
      }
    }
    paths.add(path);
  }
  return _pathCache[icon] = paths;
}

bool? _pausedShape(IconData icon) {
  AppLog.instance.trace('lib/common/widgets/app_icon.dart::_pausedShape');
  return switch (icon) {
    Icons.play_arrow ||
    Icons.play_arrow_rounded ||
    Icons.play_arrow_outlined ||
    Icons.play_arrow_sharp => false,
    Icons.pause ||
    Icons.pause_rounded ||
    Icons.pause_outlined ||
    Icons.pause_sharp => true,
    _ => null,
  };
}

class _VectorIcon extends StatefulWidget {
  const _VectorIcon({
    required this.icon,
    required this.color,
    required this.shadows,
    required this.blendMode,
    required this.mirrored,
  });

  final IconData icon;
  final Color color;
  final List<Shadow>? shadows;
  final BlendMode blendMode;
  final bool mirrored;

  @override
  State<_VectorIcon> createState() {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIcon.createState',
    );
    return _VectorIconState();
  }
}

class _VectorIconState extends State<_VectorIcon>
    with TickerProviderStateMixin {
  late final AnimationController _press;
  late final AnimationController _shape;
  late final Listenable _motion;
  final _pointers = <int>{};
  final _playbackPaths = <Path>[Path(), Path()];
  bool _reduceMotion = false;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState.initState',
    );
    super.initState();
    _press = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
    );
    _shape = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: _pausedShape(widget.icon) == true ? 1 : 0,
    );
    _motion = Listenable.merge([_press, _shape]);
  }

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState.didChangeDependencies',
    );
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _press.value = 0;
      _shape.value = _pausedShape(widget.icon) == true ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(covariant _VectorIcon oldWidget) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState.didUpdateWidget',
    );
    super.didUpdateWidget(oldWidget);
    final next = _pausedShape(widget.icon);
    if (next == null || oldWidget.icon == widget.icon) return;
    final value = next ? 1.0 : 0.0;
    if (_reduceMotion || _pausedShape(oldWidget.icon) == null) {
      _shape.value = value;
    } else {
      _shape.animateTo(value, curve: Curves.easeInOutCubic);
    }
  }

  void _pointerDown(PointerDownEvent event) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState._pointerDown',
    );
    _pointers.add(event.pointer);
    if (!_reduceMotion) _press.animateTo(1, curve: Curves.easeOutCubic);
  }

  void _pointerEnd(PointerEvent event) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState._pointerEnd',
    );
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty && !_reduceMotion) {
      _press.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState.dispose',
    );
    _press.dispose();
    _shape.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconState.build',
    );
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _pointerDown,
      onPointerUp: _pointerEnd,
      onPointerCancel: _pointerEnd,
      child: CustomPaint(
        painter: _VectorIconPainter(
          paths: _pathsFor(widget.icon),
          playback: _pausedShape(widget.icon) != null,
          playbackPaths: _playbackPaths,
          color: widget.color,
          shadows: widget.shadows,
          blendMode: widget.blendMode,
          mirrored: widget.mirrored,
          press: _press,
          shape: _shape,
          motion: _motion,
        ),
      ),
    );
  }
}

class _VectorIconPainter extends CustomPainter {
  _VectorIconPainter({
    required this.paths,
    required this.playback,
    required this.playbackPaths,
    required this.color,
    required this.shadows,
    required this.blendMode,
    required this.mirrored,
    required this.press,
    required this.shape,
    required Listenable motion,
  }) : super(repaint: motion) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconPainter.new',
    );
    _paint
      ..color = color
      ..blendMode = blendMode
      ..style = playback ? PaintingStyle.fill : PaintingStyle.stroke;
    if (shadows != null) {
      for (final shadow in shadows!) {
        _shadowPaints.add(
          Paint()
            ..color = shadow.color
            ..style = _paint.style
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
  }

  final List<Path> paths;
  final bool playback;
  final List<Path> playbackPaths;
  final Color color;
  final List<Shadow>? shadows;
  final BlendMode blendMode;
  final bool mirrored;
  final Animation<double> press;
  final Animation<double> shape;
  final _paint = Paint()
    ..strokeWidth = 1.8
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final _shadowPaints = <Paint>[];
  double? _shadowUnit;

  // Matching four-corner silhouettes let both halves morph as actual paths.
  static const _play = <List<double>>[
    [8, 5, 12, 7.67, 12, 16.33, 8, 19],
    [12, 7.67, 18.5, 12, 18.5, 12, 12, 16.33],
  ];
  static const _pause = <List<double>>[
    [7, 5, 10, 5, 10, 19, 7, 19],
    [14, 5, 17, 5, 17, 19, 14, 19],
  ];

  void _interpolatePlayback(double t) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconPainter._interpolatePlayback',
    );
    final rounding = .12 * t;
    for (var part = 0; part < 2; part++) {
      final path = playbackPaths[part]..reset();
      final a = _play[part];
      final b = _pause[part];
      for (var corner = 0; corner < 4; corner++) {
        final i = corner * 2;
        final previous = (i + 6) % 8;
        final next = (i + 2) % 8;
        final x = a[i] + (b[i] - a[i]) * t;
        final y = a[i + 1] + (b[i + 1] - a[i + 1]) * t;
        final px = a[previous] + (b[previous] - a[previous]) * t;
        final py = a[previous + 1] + (b[previous + 1] - a[previous + 1]) * t;
        final nx = a[next] + (b[next] - a[next]) * t;
        final ny = a[next + 1] + (b[next + 1] - a[next + 1]) * t;
        if (corner == 0) {
          path.moveTo(x + (px - x) * rounding, y + (py - y) * rounding);
        } else {
          path.lineTo(x + (px - x) * rounding, y + (py - y) * rounding);
        }
        path.quadraticBezierTo(
          x,
          y,
          x + (nx - x) * rounding,
          y + (ny - y) * rounding,
        );
      }
      path.close();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconPainter.paint',
    );
    if (size.isEmpty) return;
    final unit = math.min(size.width, size.height) / 24;
    final t = shape.value;
    if (playback) _interpolatePlayback(t);
    final artwork = playback ? playbackPaths : paths;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    final pressScale = 1 - .045 * press.value;
    canvas.scale(unit * pressScale * (mirrored ? -1 : 1), unit * pressScale);
    if (playback) canvas.rotate(math.sin(t * math.pi) * .045);
    canvas.translate(-12, -12);
    for (var i = 0; i < _shadowPaints.length; i++) {
      final shadow = shadows![i];
      final paint = _shadowPaints[i];
      if (_shadowUnit != unit) {
        paint.maskFilter = shadow.blurRadius == 0
            ? null
            : MaskFilter.blur(
                BlurStyle.normal,
                Shadow.convertRadiusToSigma(shadow.blurRadius) / unit,
              );
      }
      canvas.save();
      canvas.translate(shadow.offset.dx / unit, shadow.offset.dy / unit);
      for (final path in artwork) {
        canvas.drawPath(path, paint);
      }
      canvas.restore();
    }
    _shadowUnit = unit;
    for (final path in artwork) {
      canvas.drawPath(path, _paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VectorIconPainter oldDelegate) {
    AppLog.instance.trace(
      'lib/common/widgets/app_icon.dart::_VectorIconPainter.shouldRepaint',
    );
    return oldDelegate.paths != paths ||
        oldDelegate.playback != playback ||
        oldDelegate.color != color ||
        oldDelegate.shadows != shadows ||
        oldDelegate.blendMode != blendMode ||
        oldDelegate.mirrored != mirrored;
  }
}
