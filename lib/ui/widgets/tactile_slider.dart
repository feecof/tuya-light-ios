import 'package:material_ui/material_ui.dart';

/// Thick, tactile, OLED-friendly horizontal slider for Brightness and Warmth.
class TactileSlider extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final safeMax = max <= min ? min + 1 : max;
    final clamped = value.clamp(min, safeMax);
    final fraction = (clamped - min) / (safeMax - min);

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
              Icon(icon, size: 17, color: activeColor),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE4E8F1),
                ),
              ),
              const Spacer(),
              Text(
                valueLabel,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: activeColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              void handleDrag(Offset localPos, {required bool isEnd}) {
                final t = (localPos.dx / width).clamp(0.0, 1.0);
                final next = min + t * (safeMax - min);
                if (isEnd) {
                  onChangeEnd(next);
                } else {
                  onChanged(next);
                }
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => handleDrag(d.localPosition, isEnd: true),
                onHorizontalDragStart: (d) =>
                    handleDrag(d.localPosition, isEnd: false),
                onHorizontalDragUpdate: (d) =>
                    handleDrag(d.localPosition, isEnd: false),
                onHorizontalDragEnd: (_) => onChangeEnd(clamped),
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
                          gradient: trackGradient,
                        ),
                      ),
                      if (trackGradient == null)
                        FractionallySizedBox(
                          widthFactor: fraction.clamp(0.04, 1.0),
                          child: Container(
                            height: 18,
                            decoration: BoxDecoration(
                              color: activeColor.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      Positioned(
                        left: (width - 24) * fraction,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFF6F7FB),
                            border: Border.all(
                              color: activeColor,
                              width: 2.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.55),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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
