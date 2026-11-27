import 'package:material_ui/material_ui.dart';

/// Pitch-black OLED Night Mode canvas (`#0B0C10`) with a subtle radial ambient
/// glow at the top reflecting the active light color and brightness.
class AmbientGlowCanvas extends StatelessWidget {
  final Color activeColor;
  final double glowStrength; // 0.0 when off, 0.25..1.0 when on
  final Widget child;

  const AmbientGlowCanvas({
    super.key,
    required this.activeColor,
    required this.glowStrength,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveOpacity = (glowStrength.clamp(0.0, 1.0) * 0.24);

    return ColoredBox(
      color: const Color(0xFF0B0C10),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.0, -0.78),
                    radius: 1.05,
                    colors: [
                      activeColor.withValues(alpha: effectiveOpacity),
                      activeColor.withValues(alpha: effectiveOpacity * 0.35),
                      const Color(0x000B0C10),
                    ],
                    stops: const [0.0, 0.42, 1.0],
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
