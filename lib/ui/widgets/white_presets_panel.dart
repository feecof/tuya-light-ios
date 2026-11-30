import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../models/light_presets.dart';
import '../../models/light_state.dart';
import 'tactile_slider.dart';

/// Clean White Mode panel: warm-biased presets, warmth slider (0-65% default),
/// and unobtrusive "Unlock Cool Daylight" toggle.
class WhitePresetsPanel extends StatelessWidget {
  final LightState state;
  final ValueChanged<WhitePreset> onSelectPreset;
  final void Function(int cctPercent, {required bool isFinal}) onWarmthChanged;
  final ValueChanged<bool> onUnlockCoolChanged;

  const WhitePresetsPanel({
    super.key,
    required this.state,
    required this.onSelectPreset,
    required this.onWarmthChanged,
    required this.onUnlockCoolChanged,
  });

  @override
  Widget build(BuildContext context) {
    final maxWarmth = state.unlockCoolDaylight
        ? 100
        : LightPresets.defaultMaxWarmthPercent;

    final cctColor = LightColorMath.cctPreviewColor(state.cctPercent);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: LightPresets.whites.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 66,
          ),
          itemBuilder: (context, index) {
            final preset = LightPresets.whites[index];
            final isSelected = state.isOn &&
                state.mode == LightMode.white &&
                state.activePresetId == preset.id;

            return _WhitePresetCard(
              preset: preset,
              selected: isSelected,
              onTap: () {
                HapticFeedback.selectionClick();
                onSelectPreset(preset);
              },
            );
          },
        ),
        const SizedBox(height: 14),
        TactileSlider(
          label: 'Warmth',
          valueLabel: state.isCandleAssist
              ? '2000K · RGB'
              : '${LightColorMath.cctPercentToKelvin(state.cctPercent)}K (${state.cctPercent}%)',
          icon: Icons.thermostat_rounded,
          value: (state.isCandleAssist ? 0 : state.cctPercent)
              .clamp(0, maxWarmth)
              .toDouble(),
          min: 0,
          max: maxWarmth.toDouble(),
          activeColor: state.isCandleAssist
              ? const Color(0xFFFF9329)
              : cctColor,
          trackGradient: LinearGradient(
            colors: state.unlockCoolDaylight
                ? const [
                    Color(0xFFFF9B42),
                    Color(0xFFFFD8B0),
                    Color(0xFFD9E9FF),
                  ]
                : const [
                    Color(0xFFFF9B42),
                    Color(0xFFFFD8B0),
                    Color(0xFFFFF4E8),
                  ],
          ),
          onChanged: (v) => onWarmthChanged(v.round(), isFinal: false),
          onChangeEnd: (v) => onWarmthChanged(v.round(), isFinal: true),
        ),
        const SizedBox(height: 8),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: InkWell(
            onTap: () => onUnlockCoolChanged(!state.unlockCoolDaylight),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    state.unlockCoolDaylight
                        ? Icons.lock_open_rounded
                        : Icons.nightlight_round,
                    size: 14,
                    color: const Color(0xFF7D8596),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      state.unlockCoolDaylight
                          ? 'Cool Daylight unlocked (up to 6500K)'
                          : 'Unlock Cool Daylight (66%–100%)',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF7D8596),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 26,
                    child: Transform.scale(
                      scale: 0.78,
                      alignment: Alignment.centerRight,
                      child: Switch.adaptive(
                        value: state.unlockCoolDaylight,
                        onChanged: onUnlockCoolChanged,
                        activeTrackColor: const Color(0xFF3E4A63),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WhitePresetCard extends StatelessWidget {
  final WhitePreset preset;
  final bool selected;
  final VoidCallback onTap;

  const _WhitePresetCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? Color.alphaBlend(
                    preset.swatch.withValues(alpha: 0.16),
                    const Color(0xFF181B24),
                  )
                : const Color(0xFF14161D),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? preset.swatch.withValues(alpha: 0.72)
                  : Colors.white.withValues(alpha: 0.06),
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: preset.swatch,
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: preset.swatch.withValues(alpha: 0.5),
                            blurRadius: 10,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFF1F4FA),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${preset.kelvin}K',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF8A92A6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
