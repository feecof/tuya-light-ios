import 'dart:async' show unawaited;
import 'package:material_ui/material_ui.dart';
import 'app.dart';
import 'services/desktop_tray_service.dart';
import 'services/ios_platform_bridge.dart';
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

  if (IosPlatformBridge.isSupported) {
    final pendingQuickAction = await IosPlatformBridge.initialize(
      onQuickAction: controller.handleQuickAction,
    );
    if (pendingQuickAction != null && pendingQuickAction.isNotEmpty) {
      unawaited(controller.handleQuickAction(pendingQuickAction));
    }
  }

  runApp(
    TuyaLightApp(
      controller: controller,
      trayService: trayService,
    ),
  );
}
