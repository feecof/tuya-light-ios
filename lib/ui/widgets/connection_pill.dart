import 'package:material_ui/material_ui.dart';
import '../../models/light_state.dart';

/// Subtle LAN status indicator pill with tap-to-reconnect.
class ConnectionPill extends StatelessWidget {
  final ConnectionStatus status;
  final String activeIp;
  final VoidCallback onTap;

  const ConnectionPill({
    super.key,
    required this.status,
    required this.activeIp,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (Color dotColor, String label, bool animate) = switch (status) {
      ConnectionStatus.connected => (
          const Color(0xFF3FD08F),
          'Connected · ${activeIp.isEmpty ? "LAN" : activeIp}',
          false,
        ),
      ConnectionStatus.connecting => (
          const Color(0xFFFFB347),
          'Connecting…',
          true,
        ),
      ConnectionStatus.scanning => (
          const Color(0xFF66A3FF),
          'Scanning…',
          true,
        ),
      ConnectionStatus.offline => (
          const Color(0xFFE05D5D),
          'Offline · Retry',
          false,
        ),
      ConnectionStatus.disconnected => (
          const Color(0xFF7D8596),
          'Not connected',
          false,
        ),
    };

    return Tooltip(
      message: 'Tap to refresh / reconnect on LAN',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF14161D),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.07),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (animate)
                    SizedBox(
                      width: 9,
                      height: 9,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.7,
                        valueColor: AlwaysStoppedAnimation<Color>(dotColor),
                      ),
                    )
                  else
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        boxShadow: status == ConnectionStatus.connected
                            ? [
                                BoxShadow(
                                  color: dotColor.withValues(alpha: 0.5),
                                  blurRadius: 6,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFFD4D8E2),
                        letterSpacing: 0.1,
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
