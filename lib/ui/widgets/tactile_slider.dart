import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Thick, tactile, OLED-friendly horizontal slider for Brightness and Warmth.
class TactileSlider extends StatefulWidget {
  final String label;
  final String valueLabel;
  final IconData icon;
  final double value;
  final double min;
  final double max;
  final Color activeColor;
  final Gradient? trackGradient;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const TactileSlider({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.icon,
    required this.value,
    required this.min,
    required this.max,
    required this.activeColor,
    this.trackGradient,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  State<TactileSlider> createState() => _TactileSliderState();
}

class _TactileSliderState extends State<TactileSlider> {
  bool _dragging = false;
  double? _lastDragValue;

  @override
  Widget build(BuildContext context) {
    final safeMax = widget.max <= widget.min ? widget.min + 1 : widget.max;
    final clamped = widget.value.clamp(widget.min, safeMax);
    final fraction = (clamped - widget.min) / (safeMax - widget.min);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF14161D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(widget.icon, size: 17, color: widget.activeColor),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE4E8F1),
                ),
              ),
              const Spacer(),
              Text(
                widget.valueLabel,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: widget.activeColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final trackWidth = width > 24 ? width - 24 : 0.0;

              // The 24 px thumb travels over `width - 24`, so pointer input
              // must be mapped over the same travel space or taps land at a
              // different value than where the thumb visually sits.
              double valueFor(Offset localPos) {
                final travel = width - 24;
                if (travel <= 0) return clamped;
                final t = ((localPos.dx - 12) / travel).clamp(0.0, 1.0);
                return widget.min + t * (safeMax - widget.min);
              }

              final thumbLeft = trackWidth * fraction;
              final fillWidth = (12.0 + thumbLeft).clamp(18.0, width > 18 ? width : 18.0);

              return MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    HapticFeedback.selectionClick();
                    final next = valueFor(d.localPosition);
                    _lastDragValue = next;
                    widget.onChangeEnd(next);
                  },
                  onHorizontalDragStart: (d) {
                    HapticFeedback.selectionClick();
                    final next = valueFor(d.localPosition);
                    setState(() => _dragging = true);
                    _lastDragValue = next;
                    widget.onChanged(next);
                  },
                  onHorizontalDragUpdate: (d) {
                    final next = valueFor(d.localPosition);
                    _lastDragValue = next;
                    widget.onChanged(next);
                  },
                  onHorizontalDragEnd: (_) {
                    final finalVal = _lastDragValue ?? clamped;
                    setState(() => _dragging = false);
                    _lastDragValue = null;
                    widget.onChangeEnd(finalVal);
                  },
                  onHorizontalDragCancel: () {
                    final finalVal = _lastDragValue ?? clamped;
                    setState(() => _dragging = false);
                    _lastDragValue = null;
                    widget.onChangeEnd(finalVal);
                  },
                  child: SizedBox(
                    height: 34,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: 18,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1D202A),
                            borderRadius: BorderRadius.circular(10),
                            gradient: widget.trackGradient,
                          ),
                        ),
                        if (widget.trackGradient == null)
                          SizedBox(
                            width: fillWidth,
                            height: 18,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: widget.activeColor.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        Positioned(
                          left: thumbLeft,
                          child: AnimatedScale(
                            scale: _dragging ? 1.15 : 1.0,
                            duration: const Duration(milliseconds: 120),
                            curve: Curves.easeOutCubic,
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFF6F7FB),
                                border: Border.all(
                                  color: widget.activeColor,
                                  width: 2.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: _dragging
                                        ? widget.activeColor
                                            .withValues(alpha: 0.45)
                                        : Colors.black.withValues(alpha: 0.55),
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
              );
            },
          ),
        ],
      ),
    );
  }
}
