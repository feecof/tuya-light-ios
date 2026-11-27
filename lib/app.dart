import 'package:material_ui/material_ui.dart';
import 'services/desktop_tray_service.dart';
import 'services/light_controller.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/setup_screen.dart';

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

class _TuyaLightAppState extends State<TuyaLightApp> {
  bool _editingConfig = false;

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
          if (showSetup) {
            return SetupScreen(
              initialConfig: widget.controller.config,
              canCancel: widget.controller.hasConfig,
              onCancel: () => setState(() => _editingConfig = false),
              onSaveConfig: (cfg) async {
                await widget.controller.applyDeviceConfig(cfg);
                if (mounted) {
                  setState(() => _editingConfig = false);
                }
              },
            );
          }

          return HomeScreen(
            controller: widget.controller,
            onOpenSettings: () => setState(() => _editingConfig = true),
            onHideToTray: widget.trayService == null
                ? null
                : () => widget.trayService!.hideToTray(),
          );
        },
      ),
    );
  }
}
