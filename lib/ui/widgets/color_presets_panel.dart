import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../models/light_presets.dart';
import '../../models/light_state.dart';
import 'spectrum_pad.dart';

/// Night-safe RGB ambient presets + Spectrum Pad + Hex input + collapsible H/S/RGB sliders.
class ColorPresetsPanel extends StatefulWidget {
  final LightState state;
  final ValueChanged<RgbPreset> onSelectPreset;
  final void Function(Color color, {required bool isFinal}) onManualColor;

  const ColorPresetsPanel({
    super.key,
    required this.state,
    required this.onSelectPreset,
    required this.onManualColor,
  });

  @override
  State<ColorPresetsPanel> createState() => _ColorPresetsPanelState();
}

class _ColorPresetsPanelState extends State<ColorPresetsPanel> {
  late final TextEditingController _hexController;
  final FocusNode _hexFocus = FocusNode();
  bool _fineTuningExpanded = false;
  bool _hexError = false;

  @override
  void initState() {
    super.initState();
    _hexController = TextEditingController(text: widget.state.hexCode);
    _hexFocus.addListener(_onHexFocusChange);
  }

  void _onHexFocusChange() {
    if (!_hexFocus.hasFocus && mounted) {
      setState(() {
        _hexController.text = widget.state.hexCode;
        _hexError = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant ColorPresetsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hexFocus.hasFocus && oldWidget.state.hexCode != widget.state.hexCode) {
      _hexController.text = widget.state.hexCode;
      _hexError = false;
    }
  }

  @override
  void dispose() {
    _hexFocus.removeListener(_onHexFocusChange);
    _hexController.dispose();
    _hexFocus.dispose();
    super.dispose();
  }

  void _applyHexString(String value, {bool isFinal = true}) {
    final parsed = LightColorMath.tryParseHex(value);
    if (parsed == null) {
      setState(() => _hexError = value.trim().isNotEmpty);
      return;
    }
    setState(() => _hexError = false);
    widget.onManualColor(parsed, isFinal: isFinal);
  }

  Future<void> _copyHex() async {
    await Clipboard.setData(ClipboardData(text: widget.state.hexCode));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied ${widget.state.hexCode}'),
        duration: const Duration(milliseconds: 1100),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _pasteHex() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _hexController.text = text.startsWith('#') ? text : '#$text';
    _applyHexString(_hexController.text, isFinal: true);
  }

  @override
  Widget build(BuildContext context) {
    final hsv = widget.state.hsv;
    final r = (widget.state.baseColor.r * 255).round();
    final g = (widget.state.baseColor.g * 255).round();
    final b = (widget.state.baseColor.b * 255).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: LightPresets.nightSafeColors.map((preset) {
            final selected = widget.state.isOn &&
                widget.state.mode == LightMode.colour &&
                widget.state.activePresetId == preset.id;
            return _RgbPresetChip(
              preset: preset,
              selected: selected,
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onSelectPreset(preset);
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        SpectrumPad(
          selectedHsv: hsv,
          onColorChanged: (c) => widget.onManualColor(c, isFinal: false),
          onColorChangeEnd: (c) => widget.onManualColor(c, isFinal: true),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF14161D),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _hexError
                  ? const Color(0xFFE05D5D)
                  : Colors.white.withValues(alpha: 0.06),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: widget.state.baseColor,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white24),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _hexController,
                  focusNode: _hexFocus,
                  maxLength: 7,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.0,
                    color: Color(0xFFF1F4FA),
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    isDense: true,
                    counterText: '',
                    border: InputBorder.none,
                    hintText: '#FF6B2B',
                    hintStyle: TextStyle(color: Color(0xFF5D6475)),
                  ),
                  onChanged: (val) {
                    final clean = val.trim().replaceFirst('#', '');
                    if (clean.length == 6) {
                      _applyHexString(val, isFinal: true);
                    }
                  },
                  onSubmitted: (val) => _applyHexString(val, isFinal: true),
                ),
              ),
              IconButton(
                tooltip: 'Copy hex',
                icon: const Icon(Icons.copy_rounded, size: 17),
                color: const Color(0xFF9BA3B6),
                visualDensity: VisualDensity.compact,
                onPressed: _copyHex,
              ),
              IconButton(
                tooltip: 'Paste hex',
                icon: const Icon(Icons.paste_rounded, size: 17),
                color: const Color(0xFF9BA3B6),
                visualDensity: VisualDensity.compact,
                onPressed: _pasteHex,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFF14161D),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Column(
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () =>
                      setState(() => _fineTuningExpanded = !_fineTuningExpanded),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.tune_rounded,
                          size: 16,
                          color: Color(0xFF8A92A6),
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Hue / Saturation / RGB Fine Sliders',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFFC8CEDB),
                            ),
                          ),
                        ),
                        Icon(
                          _fineTuningExpanded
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
                child: _fineTuningExpanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                        child: Column(
                          children: [
                            _FineChannelRow(
                              label: 'H',
                              valueLabel: '${hsv.hue.round()}°',
                              value: hsv.hue,
                              max: 360,
                              activeColor: widget.state.baseColor,
                              onChanged: (v, isEnd) => widget.onManualColor(
                                hsv.withHue(v).withValue(1.0).toColor(),
                                isFinal: isEnd,
                              ),
                            ),
                            _FineChannelRow(
                              label: 'S',
                              valueLabel: '${(hsv.saturation * 100).round()}%',
                              value: hsv.saturation * 100,
                              max: 100,
                              activeColor: widget.state.baseColor,
                              onChanged: (v, isEnd) => widget.onManualColor(
                                hsv.withSaturation(v / 100).withValue(1.0).toColor(),
                                isFinal: isEnd,
                              ),
                            ),
                            const Divider(color: Color(0xFF222633), height: 14),
                            _FineChannelRow(
                              label: 'R',
                              valueLabel: '$r',
                              value: r.toDouble(),
                              max: 255,
                              activeColor: const Color(0xFFFF6B6B),
                              onChanged: (v, isEnd) => widget.onManualColor(
                                Color.fromARGB(255, v.round(), g, b),
                                isFinal: isEnd,
                              ),
                            ),
                            _FineChannelRow(
                              label: 'G',
                              valueLabel: '$g',
                              value: g.toDouble(),
                              max: 255,
                              activeColor: const Color(0xFF51CF66),
                              onChanged: (v, isEnd) => widget.onManualColor(
                                Color.fromARGB(255, r, v.round(), b),
                                isFinal: isEnd,
                              ),
                            ),
                            _FineChannelRow(
                              label: 'B',
                              valueLabel: '$b',
                              value: b.toDouble(),
                              max: 255,
                              activeColor: const Color(0xFF4DABF7),
                              onChanged: (v, isEnd) => widget.onManualColor(
                                Color.fromARGB(255, r, g, v.round()),
                                isFinal: isEnd,
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RgbPresetChip extends StatelessWidget {
  final RgbPreset preset;
  final bool selected;
  final VoidCallback onTap;

  const _RgbPresetChip({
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
          borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? Color.alphaBlend(
                    preset.color.withValues(alpha: 0.18),
                    const Color(0xFF181B24),
                  )
                : const Color(0xFF14161D),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? preset.color.withValues(alpha: 0.78)
                  : Colors.white.withValues(alpha: 0.06),
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: preset.color,
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: preset.color.withValues(alpha: 0.65),
                            blurRadius: 8,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                preset.name,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFECEFF6),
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

class _FineChannelRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final double value;
  final double max;
  final Color activeColor;
  final void Function(double value, bool isEnd) onChanged;

  const _FineChannelRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.max,
    required this.activeColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 18,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF8A92A6),
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: activeColor,
              inactiveTrackColor: const Color(0xFF222633),
              thumbColor: const Color(0xFFF5F7FA),
            ),
            child: Slider(
              value: value.clamp(0.0, max),
              min: 0,
              max: max,
              onChanged: (v) => onChanged(v, false),
              onChangeEnd: (v) => onChanged(v, true),
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            valueLabel,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 11.5,
              color: Color(0xFFC8CEDB),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
