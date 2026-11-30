import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Large, instant one-touch ON / OFF master hero toggle.
class PowerHeroButton extends StatefulWidget {
  final bool isOn;
  final Color activeColor;
  final String subtitle;
  final VoidCallback onToggle;

  const PowerHeroButton({
    super.key,
    required this.isOn,
    required this.activeColor,
    required this.subtitle,
    required this.onToggle,
  });

  @override
  State<PowerHeroButton> createState() => _PowerHeroButtonState();
}

class _PowerHeroButtonState extends State<PowerHeroButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final isOn = widget.isOn;
    final activeColor = widget.activeColor;

    final surfaceColor = isOn
        ? Color.alphaBlend(
            activeColor.withValues(alpha: 0.16),
            const Color(0xFF161922),
          )
        : const Color(0xFF14161D);

    final borderColor = isOn
        ? activeColor.withValues(alpha: 0.52)
        : Colors.white.withValues(alpha: 0.08);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: AnimatedScale(
        scale: _pressed ? 0.985 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onToggle();
            },
            borderRadius: BorderRadius.circular(22),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: BoxDecoration(
                color: surfaceColor,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: borderColor, width: 1.2),
                boxShadow: isOn
                    ? [
                        BoxShadow(
                          color: activeColor.withValues(alpha: 0.18),
                          blurRadius: 24,
                          spreadRadius: -4,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isOn
                          ? activeColor.withValues(alpha: 0.92)
                          : const Color(0xFF1E222D),
                      boxShadow: isOn
                          ? [
                              BoxShadow(
                                color: activeColor.withValues(alpha: 0.45),
                                blurRadius: 18,
                              ),
                            ]
                          : null,
                    ),
                    child: Icon(
                      Icons.power_settings_new_rounded,
                      size: 28,
                      color: isOn
                          ? const Color(0xFF0B0C10)
                          : const Color(0xFF8A92A6),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isOn ? 'Light On' : 'Light Off',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: isOn
                                ? const Color(0xFFF5F7FA)
                                : const Color(0xFFAEB6C7),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF8A92A6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: isOn
                          ? activeColor.withValues(alpha: 0.22)
                          : const Color(0xFF1D202A),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      isOn ? 'ON' : 'OFF',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: isOn ? activeColor : const Color(0xFF7D8596),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
