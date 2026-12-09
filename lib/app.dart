import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'services/desktop_tray_service.dart';
import 'services/light_controller.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/setup_screen.dart';
import 'ui/widgets/default_turn_on_panel.dart';
import 'ui/widgets/diagnostics_panel.dart';

class TuyaLightApp extends StatefulWidget {
  final LightController controller;
  final DesktopTrayService? trayService;

  const TuyaLightApp({
    super.key,
    required this.controller,
    this.trayService,
  });

  @override
  State<TuyaLightApp> createState() => _TuyaLightAppState();
}

class _TuyaLightAppState extends State<TuyaLightApp> with WidgetsBindingObserver {
  bool _editingConfig = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.controller.hasConfig) {
      // Quietly reconcile & trigger Zero-Touch IP Relocation on iOS/Windows wake.
      unawaited(
        widget.controller.refreshStatus(
          allowDiscoveryFallback: true,
          quiet: true,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Room · Tuya Light',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0B0C10),
        colorScheme: const ColorScheme.dark(
          surface: Color(0xFF14161D),
          primary: Color(0xFFFFB26B),
          onPrimary: Color(0xFF0B0C10),
          secondary: Color(0xFFFF9329),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: const Color(0xFF1D202A),
          contentTextStyle: const TextStyle(color: Color(0xFFF1F4FA)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      home: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final showSetup = !widget.controller.hasConfig || _editingConfig;
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: showSetup
                ? SetupScreen(
                    key: const ValueKey('setup_screen'),
                    initialConfig: widget.controller.config,
                    canCancel: widget.controller.hasConfig,
                    defaultTurnOn: widget.controller.hasConfig
                        ? DefaultTurnOnPanel(
                            controller: widget.controller,
                          )
                        : null,
                    diagnostics: widget.controller.hasConfig
                        ? DiagnosticsPanel(
                            controller: widget.controller,
                          )
                        : null,
                    onCancel: () => setState(() => _editingConfig = false),
                    onScanIp: widget.controller.scanLanForIp,
                    onClearConfig: () async {
                      await widget.controller.clearDeviceConfig();
                      if (mounted) {
                        setState(() => _editingConfig = false);
                      }
                    },
                    onSaveConfig: (cfg) async {
                      await widget.controller.applyDeviceConfig(cfg);
                      if (mounted) {
                        setState(() => _editingConfig = false);
                      }
                    },
                  )
                : HomeScreen(
                    key: const ValueKey('home_screen'),
                    controller: widget.controller,
                    onOpenSettings: () => setState(() => _editingConfig = true),
                    onHideToTray: widget.trayService == null
                        ? null
                        : () => widget.trayService!.hideToTray(),
                  ),
          );
        },
      ),
    );
  }
}
