import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/light_state.dart';
import '../../services/light_controller.dart';
import '../widgets/ambient_glow_canvas.dart';
import '../widgets/color_presets_panel.dart';
import '../widgets/connection_pill.dart';
import '../widgets/custom_scenes_bar.dart';
import '../widgets/power_hero_button.dart';
import '../widgets/tactile_slider.dart';
import '../widgets/white_presets_panel.dart';

/// Main OLED Night Mode control screen with responsive mobile + desktop layout.
class HomeScreen extends StatelessWidget {
  final LightController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback? onHideToTray;

  const HomeScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.onHideToTray,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.state;
        final deviceName = controller.config?.name ?? 'Room';
        final activeColor = s.activeVisualColor;
        final isDesktop = !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.linux);

        final modeDetails = s.mode == LightMode.colour
            ? 'Color · ${s.hexCode} · ${s.brightness}%'
            : (s.isCandleAssist
                ? 'Candle Amber · 2000K · ${s.brightness}%'
                : 'White · ${s.activeKelvin}K · ${s.brightness}%');
        final subtitle = s.isOn ? modeDetails : 'Standby · $modeDetails';

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Scaffold(
            backgroundColor: const Color(0xFF0B0C10),
            body: AmbientGlowCanvas(
              activeColor: activeColor,
              glowStrength: s.ambientGlowStrength,
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wideDesktop = constraints.maxWidth >= 700;
                    return Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: wideDesktop ? 820 : 480,
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _TopHeaderBar(
                                title: deviceName,
                                state: s,
                                isDesktop: isDesktop,
                                onReconnect: () => controller.refreshStatus(
                                  allowDiscoveryFallback: true,
                                  force: true,
                                ),
                                onOpenSettings: onOpenSettings,
                                onHideToTray: onHideToTray,
                              ),
                              _StatusBanner(
                                status: s.connectionStatus,
                                message: s.statusMessage,
                                onRetry: () => controller.refreshStatus(
                                  allowDiscoveryFallback: true,
                                  force: true,
                                ),
                              ),
                              const SizedBox(height: 14),
                              PowerHeroButton(
                                isOn: s.isOn,
                                activeColor: activeColor,
                                subtitle: subtitle,
                                onToggle: controller.togglePower,
                              ),
                              const SizedBox(height: 12),
                              TactileSlider(
                                label: 'Brightness',
                                valueLabel: '${s.brightness}%',
                                icon: Icons.wb_sunny_rounded,
                                value: s.brightness.toDouble(),
                                min: 1,
                                max: 100,
                                activeColor: activeColor,
                                onChanged: (v) => controller.updateBrightness(
                                  v.round(),
                                  isFinal: false,
                                ),
                                onChangeEnd: (v) => controller.updateBrightness(
                                  v.round(),
                                  isFinal: true,
                                ),
                              ),
                              const SizedBox(height: 12),
                              CustomScenesBar(
                                scenes: controller.customScenes,
                                state: s,
                                onApplyScene: controller.applyCustomScene,
                                onSaveCurrentScene:
                                    controller.saveCurrentAsScene,
                                onDeleteScene: controller.deleteCustomScene,
                              ),
                              const SizedBox(height: 16),
                              if (wideDesktop)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: _SectionCard(
                                        title: 'Whites',
                                        child: WhitePresetsPanel(
                                          state: s,
                                          onSelectPreset:
                                              controller.applyWhitePreset,
                                          onWarmthChanged: (v,
                                                  {required isFinal}) =>
                                              controller.updateWarmth(
                                            v,
                                            isFinal: isFinal,
                                          ),
                                          onUnlockCoolChanged: controller
                                              .setCoolDaylightUnlocked,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: _SectionCard(
                                        title: 'Colors',
                                        child: ColorPresetsPanel(
                                          state: s,
                                          onSelectPreset:
                                              controller.applyRgbPreset,
                                          onManualColor: (c,
                                                  {required isFinal}) =>
                                              controller.updateManualColor(
                                            c,
                                            isFinal: isFinal,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              else ...[
                                _ModeSegmentedControl(
                                  mode: s.mode,
                                  activeColor: activeColor,
                                  onChanged: controller.setTabMode,
                                ),
                                const SizedBox(height: 14),
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 200),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  child: s.mode == LightMode.white
                                      ? WhitePresetsPanel(
                                          key: const ValueKey('whites_tab'),
                                          state: s,
                                          onSelectPreset:
                                              controller.applyWhitePreset,
                                          onWarmthChanged: (v,
                                                  {required isFinal}) =>
                                              controller.updateWarmth(
                                            v,
                                            isFinal: isFinal,
                                          ),
                                          onUnlockCoolChanged: controller
                                              .setCoolDaylightUnlocked,
                                        )
                                      : ColorPresetsPanel(
                                          key: const ValueKey('colors_tab'),
                                          state: s,
                                          onSelectPreset:
                                              controller.applyRgbPreset,
                                          onManualColor: (c,
                                                  {required isFinal}) =>
                                              controller.updateManualColor(
                                            c,
                                            isFinal: isFinal,
                                          ),
                                        ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TopHeaderBar extends StatelessWidget {
  final String title;
  final LightState state;
  final bool isDesktop;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;
  final VoidCallback? onHideToTray;

  const _TopHeaderBar({
    required this.title,
    required this.state,
    required this.isDesktop,
    required this.onReconnect,
    required this.onOpenSettings,
    this.onHideToTray,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: Color(0xFFF5F7FA),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: ConnectionPill(
                  status: state.connectionStatus,
                  activeIp: state.activeIp,
                  onTap: onReconnect,
                ),
              ),
            ],
          ),
        ),
        if (isDesktop && onHideToTray != null)
          IconButton(
            tooltip: 'Minimize to system tray',
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
            color: const Color(0xFF8A92A6),
            visualDensity: VisualDensity.compact,
            onPressed: onHideToTray,
          ),
        IconButton(
          tooltip: 'Device setup & key',
          icon: const Icon(Icons.settings_outlined, size: 20),
          color: const Color(0xFF8A92A6),
          visualDensity: VisualDensity.compact,
          onPressed: onOpenSettings,
        ),
      ],
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final ConnectionStatus status;
  final String? message;
  final VoidCallback onRetry;

  const _StatusBanner({
    required this.status,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final show = (status == ConnectionStatus.scanning ||
            status == ConnectionStatus.offline) &&
        message != null &&
        message!.isNotEmpty;

    final isScanning = status == ConnectionStatus.scanning;
    final accent =
        isScanning ? const Color(0xFF66A3FF) : const Color(0xFFE05D5D);

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: show
          ? Padding(
              padding: const EdgeInsets.only(top: 10),
              child: InkWell(
                onTap: isScanning ? null : onRetry,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (isScanning)
                        SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            valueColor: AlwaysStoppedAnimation<Color>(accent),
                          ),
                        )
                      else
                        Icon(Icons.wifi_off_rounded, size: 15, color: accent),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          message!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFDCE1EC),
                          ),
                        ),
                      ),
                      if (!isScanning)
                        Text(
                          'Scan LAN',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

class _ModeSegmentedControl extends StatelessWidget {
  final LightMode mode;
  final Color activeColor;
  final ValueChanged<LightMode> onChanged;

  const _ModeSegmentedControl({
    required this.mode,
    required this.activeColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF14161D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              label: 'Whites',
              icon: Icons.wb_incandescent_rounded,
              selected: mode == LightMode.white,
              activeColor: activeColor,
              onTap: () => onChanged(LightMode.white),
            ),
          ),
          Expanded(
            child: _SegmentButton(
              label: 'Colors',
              icon: Icons.palette_outlined,
              selected: mode == LightMode.colour,
              activeColor: activeColor,
              onTap: () => onChanged(LightMode.colour),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;

  const _SegmentButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF202430) : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? activeColor : const Color(0xFF7D8596),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? const Color(0xFFF5F7FA)
                      : const Color(0xFF8A92A6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;

  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFFD4D8E2),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
