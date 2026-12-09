import 'dart:async' show unawaited;
import 'package:material_ui/material_ui.dart';
import '../../models/default_turn_on_config.dart';
import '../../models/light_presets.dart';
import '../../models/light_state.dart';
import '../../services/light_controller.dart';

/// Collapsible settings card to configure the Default Turn-On Mode applied when
/// the light recovers from a physical wall-switch power cycle.
class DefaultTurnOnPanel extends StatefulWidget {
  final LightController controller;

  const DefaultTurnOnPanel({super.key, required this.controller});

  @override
  State<DefaultTurnOnPanel> createState() => _DefaultTurnOnPanelState();
}

class _DefaultTurnOnPanelState extends State<DefaultTurnOnPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final cfg = widget.controller.defaultTurnOn;
        final subtitle = cfg.enabled ? cfg.summaryLabel : 'Off';

        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF14161D),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.06),
            ),
          ),
          child: Column(
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: cfg.enabled
                                ? cfg.visualColor
                                : const Color(0xFF2B3040),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.2),
                            ),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Default Turn-On Mode',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Color(0xFFC8CEDB),
                                ),
                              ),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cfg.enabled
                                      ? const Color(0xFFFFC58A)
                                      : const Color(0xFF7D8596),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          _expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 19,
                          color: const Color(0xFF8A92A6),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _expanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                        child: _buildBody(cfg),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody(DefaultTurnOnConfig cfg) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1, color: Color(0xFF222634)),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Apply on wall-switch power-on',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFE4E8F1),
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Overrides the bulb when it reconnects after going offline.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Color(0xFF7D8596),
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: cfg.enabled,
              activeThumbColor: const Color(0xFFFFB26B),
              onChanged: (val) => unawaited(
                widget.controller.updateDefaultTurnOn(
                  cfg.copyWith(enabled: val),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final captured = DefaultTurnOnConfig.fromLightState(
                    widget.controller.state,
                    enabled: true,
                    onlyAtNight: cfg.onlyAtNight,
                    nightStartHour: cfg.nightStartHour,
                    nightEndHour: cfg.nightEndHour,
                  );
                  unawaited(widget.controller.updateDefaultTurnOn(captured));
                },
                icon: const Icon(Icons.colorize_rounded, size: 15),
                label: const Text(
                  'Use Current Light',
                  style: TextStyle(fontSize: 11.5),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFFC58A),
                  side: BorderSide(
                    color: const Color(0xFFFFC58A).withValues(alpha: 0.35),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () => unawaited(widget.controller.applyDefaultTurnOn()),
              icon: const Icon(Icons.play_arrow_rounded, size: 16),
              label: const Text(
                'Test',
                style: TextStyle(fontSize: 11.5),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF66A3FF),
                side: BorderSide(
                  color: const Color(0xFF66A3FF).withValues(alpha: 0.35),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Quick Preset',
          style: TextStyle(fontSize: 11, color: Color(0xFF7D8596)),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final w in LightPresets.whites)
              _PresetChip(
                label: w.name,
                swatch: w.swatch,
                selected: cfg.mode == LightMode.white &&
                    ((w.isRgbAssist && cfg.isCandleAssist) ||
                        (!w.isRgbAssist &&
                            !cfg.isCandleAssist &&
                            cfg.cctPercent == w.cctPercent)),
                onTap: () => unawaited(
                  widget.controller.updateDefaultTurnOn(
                    DefaultTurnOnConfig.fromWhitePreset(
                      w,
                      enabled: true,
                      brightness: cfg.brightness,
                      onlyAtNight: cfg.onlyAtNight,
                      nightStartHour: cfg.nightStartHour,
                      nightEndHour: cfg.nightEndHour,
                    ),
                  ),
                ),
              ),
            for (final c in LightPresets.nightSafeColors)
              _PresetChip(
                label: c.name,
                swatch: c.color,
                selected: cfg.mode == LightMode.colour &&
                    (cfg.presetId == c.id ||
                        LightColorMath.colorToHex(cfg.color) == c.hexCode),
                onTap: () => unawaited(
                  widget.controller.updateDefaultTurnOn(
                    DefaultTurnOnConfig.fromRgbPreset(
                      c,
                      enabled: true,
                      brightness: cfg.brightness,
                      onlyAtNight: cfg.onlyAtNight,
                      nightStartHour: cfg.nightStartHour,
                      nightEndHour: cfg.nightEndHour,
                    ),
                  ),
                ),
              ),
            for (final scene in widget.controller.customScenes)
              _PresetChip(
                label: scene.name,
                swatch: scene.visualColor,
                selected: cfg.presetId == scene.statePresetId,
                onTap: () => unawaited(
                  widget.controller.updateDefaultTurnOn(
                    DefaultTurnOnConfig(
                      enabled: true,
                      mode: scene.mode,
                      brightness: scene.brightness,
                      cctPercent: scene.cctPercent,
                      isCandleAssist: scene.isCandleAssist,
                      color: scene.color,
                      presetId: scene.statePresetId,
                      onlyAtNight: cfg.onlyAtNight,
                      nightStartHour: cfg.nightStartHour,
                      nightEndHour: cfg.nightEndHour,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text(
              'Turn-on brightness',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF9BA3B6)),
            ),
            const Spacer(),
            Text(
              '${cfg.brightness}%',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFFE4E8F1),
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: cfg.visualColor,
            thumbColor: cfg.visualColor,
            inactiveTrackColor: const Color(0xFF232735),
          ),
          child: Slider(
            value: cfg.brightness.toDouble(),
            min: 1,
            max: 100,
            onChanged: (val) => unawaited(
              widget.controller.updateDefaultTurnOn(
                cfg.copyWith(brightness: val.round()),
              ),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'Only at night (${_formatHour(cfg.nightStartHour)} – ${_formatHour(cfg.nightEndHour)})',
                style: const TextStyle(fontSize: 12, color: Color(0xFFC8CEDB)),
              ),
            ),
            Switch(
              value: cfg.onlyAtNight,
              activeThumbColor: const Color(0xFFFFB26B),
              onChanged: (val) => unawaited(
                widget.controller.updateDefaultTurnOn(
                  cfg.copyWith(onlyAtNight: val),
                ),
              ),
            ),
          ],
        ),
        if (cfg.onlyAtNight)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                _HourStepper(
                  label: 'From',
                  hour: cfg.nightStartHour,
                  onChanged: (h) => unawaited(
                    widget.controller.updateDefaultTurnOn(
                      cfg.copyWith(nightStartHour: h),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _HourStepper(
                  label: 'Until',
                  hour: cfg.nightEndHour,
                  onChanged: (h) => unawaited(
                    widget.controller.updateDefaultTurnOn(
                      cfg.copyWith(nightEndHour: h),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _formatHour(int hour) {
    final h = hour % 24;
    if (h == 0) return '12 AM';
    if (h < 12) return '$h AM';
    if (h == 12) return '12 PM';
    return '${h - 12} PM';
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final Color swatch;
  final bool selected;
  final VoidCallback onTap;

  const _PresetChip({
    required this.label,
    required this.swatch,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? swatch.withValues(alpha: 0.16)
                : const Color(0xFF0E1016),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? swatch.withValues(alpha: 0.7)
                  : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: swatch,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: selected
                      ? const Color(0xFFF5F7FA)
                      : const Color(0xFF9BA3B6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HourStepper extends StatelessWidget {
  final String label;
  final int hour;
  final ValueChanged<int> onChanged;

  const _HourStepper({
    required this.label,
    required this.hour,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF0E1016),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF7D8596)),
            ),
            const Spacer(),
            InkWell(
              onTap: () => onChanged((hour + 23) % 24),
              child: const Icon(
                Icons.chevron_left_rounded,
                size: 18,
                color: Color(0xFF9BA3B6),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                _DefaultTurnOnPanelState._formatHour(hour),
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFFE4E8F1),
                ),
              ),
            ),
            InkWell(
              onTap: () => onChanged((hour + 1) % 24),
              child: const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: Color(0xFF9BA3B6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
