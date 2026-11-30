import 'package:material_ui/material_ui.dart';
import 'app.dart';
import 'services/desktop_tray_service.dart';
import 'services/light_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final controller = LightController();
  await controller.initialize(waitForInitialConnect: false);

  DesktopTrayService? trayService;
  if (DesktopTrayService.isSupported) {
    trayService = DesktopTrayService(controller: controller);
    await trayService.initialize();
  }

  runApp(
    TuyaLightApp(
      controller: controller,
      trayService: trayService,
    ),
  );
}
