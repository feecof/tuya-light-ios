import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Interactive 2D Hue (horizontal) + Saturation (vertical) Spectrum Pad.
class SpectrumPad extends StatefulWidget {
  final HSVColor selectedHsv;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<Color> onColorChangeEnd;

  const SpectrumPad({
    super.key,
    required this.selectedHsv,
    required this.onColorChanged,
    required this.onColorChangeEnd,
  });

  @override
  State<SpectrumPad> createState() => _SpectrumPadState();
}

class _SpectrumPadState extends State<SpectrumPad> {
  bool _dragging = false;
  Color? _lastDragColor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 300.0;
        final size = Size(width, 168);

        Color colorAt(Offset pos) {
          final dx = (pos.dx / size.width).clamp(0.0, 1.0);
          final dy = (pos.dy / size.height).clamp(0.0, 1.0);
          final hue = dx * 360.0;
          final sat = 1.0 - dy;
          return HSVColor.fromAHSV(1.0, hue, sat, 1.0).toColor();
        }

        final dotX =
            (widget.selectedHsv.hue / 360.0).clamp(0.0, 1.0) * size.width;
        final dotY =
            (1.0 - widget.selectedHsv.saturation).clamp(0.0, 1.0) * size.height;
        final maxLeft = math.max(2.0, size.width - 24.0);
        final maxTop = math.max(2.0, size.height - 24.0);
        final previewColor = widget.selectedHsv.withValue(1.0).toColor();

        return MouseRegion(
          cursor: SystemMouseCursors.precise,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              HapticFeedback.selectionClick();
              final c = colorAt(d.localPosition);
              _lastDragColor = c;
              widget.onColorChangeEnd(c);
            },
            onPanStart: (d) {
              HapticFeedback.selectionClick();
              final c = colorAt(d.localPosition);
              setState(() => _dragging = true);
              _lastDragColor = c;
              widget.onColorChanged(c);
            },
            onPanUpdate: (d) {
              final c = colorAt(d.localPosition);
              _lastDragColor = c;
              widget.onColorChanged(c);
            },
            onPanEnd: (_) {
              final finalColor = _lastDragColor ?? previewColor;
              setState(() => _dragging = false);
              _lastDragColor = null;
              widget.onColorChangeEnd(finalColor);
            },
            onPanCancel: () {
              final finalColor = _lastDragColor ?? previewColor;
              setState(() => _dragging = false);
              _lastDragColor = null;
              widget.onColorChangeEnd(finalColor);
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: Stack(
                  children: [
                    CustomPaint(
                      size: size,
                      painter: const _SpectrumPainter(),
                    ),
                    Positioned(
                      left: (dotX - 11).clamp(2.0, maxLeft),
                      top: (dotY - 11).clamp(2.0, maxTop),
                      child: AnimatedScale(
                        scale: _dragging ? 1.16 : 1.0,
                        duration: const Duration(milliseconds: 120),
                        curve: Curves.easeOutCubic,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: previewColor,
                            border: Border.all(
                              color: Colors.white,
                              width: 2.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.65),
                                blurRadius: _dragging ? 12 : 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  const _SpectrumPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    const hueColors = [
      Color(0xFFFF0000),
      Color(0xFFFFFF00),
      Color(0xFF00FF00),
      Color(0xFF00FFFF),
      Color(0xFF0000FF),
      Color(0xFFFF00FF),
      Color(0xFFFF0000),
    ];

    final huePaint = Paint()
      ..shader = const LinearGradient(
        colors: hueColors,
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ).createShader(rect);
    canvas.drawRect(rect, huePaint);

    final satPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(rect);
    canvas.drawRect(rect, satPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
