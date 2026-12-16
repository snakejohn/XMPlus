import 'package:flutter/material.dart';

import '../../services/app_log.dart';

/// The XMPlus waveform, drawn in the same 24-unit grid as the action icons.
class AppBrandMark extends StatelessWidget {
  const AppBrandMark({
    super.key,
    this.size = 24,
    this.color,
    this.semanticLabel,
  });

  final double size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/app_brand_mark.dart::AppBrandMark.build',
    );
    return Semantics(
      label: semanticLabel,
      image: semanticLabel != null,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _BrandPainter(
            color ?? Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter(this.color);

  final Color color;

  static final _wave = Path()
    ..moveTo(4, 12)
    ..lineTo(5.5, 12)
    ..cubicTo(6.5, 12, 6.5, 10, 7.5, 10)
    ..cubicTo(8.5, 10, 8.5, 14, 9.5, 14)
    ..cubicTo(10.5, 14, 10.5, 8, 12, 8)
    ..cubicTo(13.5, 8, 13.5, 14, 14.5, 14)
    ..cubicTo(15.5, 14, 15.5, 11, 16.5, 11)
    ..cubicTo(17.5, 11, 17.5, 12, 18.5, 12)
    ..lineTo(20, 12);

  @override
  void paint(Canvas canvas, Size size) {
    AppLog.instance.trace(
      'lib/common/widgets/app_brand_mark.dart::_BrandPainter.paint',
    );
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      _wave,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrandPainter oldDelegate) {
    AppLog.instance.trace(
      'lib/common/widgets/app_brand_mark.dart::_BrandPainter.shouldRepaint',
    );
    return color != oldDelegate.color;
  }
}
