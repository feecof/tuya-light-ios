import 'package:material_ui/material_ui.dart';
import '../../models/light_state.dart';
import '../../services/light_controller.dart';
import '../../services/tuya_protocol_client.dart';

/// Collapsible "Diagnostics" card for the settings (Setup) screen — Phase 4.
///
/// Surfaces the already-parsed link details: connection status, active IP,
/// protocol version, detected bulb DP layout, last device retcode, last LAN
/// scan result, and the DP role→ID map. Read-only; rebuilds live off the
/// [LightController].
class DiagnosticsPanel extends StatefulWidget {
  final LightController controller;

  const DiagnosticsPanel({super.key, required this.controller});

  @override
  State<DiagnosticsPanel> createState() => _DiagnosticsPanelState();
}

class _DiagnosticsPanelState extends State<DiagnosticsPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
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
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.monitor_heart_rounded,
                      size: 16,
                      color: Color(0xFF8A92A6),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Diagnostics',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFFC8CEDB),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 19,
                      color: Color(0xFF8A92A6),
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
                    child: ListenableBuilder(
                      listenable: widget.controller,
                      builder: (context, _) => _buildRows(),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildRows() {
    final s = widget.controller.state;
    final cfg = widget.controller.config;
    final diag = widget.controller.clientDiagnostics;

    final dp = diag?.dpMap;
    final dpSummary = (dp == null || dp.isEmpty)
        ? '—'
        : dp.entries.map((e) => '${e.key}:${e.value}').join('  ');

    final rawDps = diag?.lastRawDps;
    final rawSummary = _formatRawDps(rawDps);
    final extraDps = _findExtraDpIds(rawDps, dp);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DiagRow(
          label: 'Connection',
          value: _statusLabel(s.connectionStatus, diag),
        ),
        _DiagRow(
          label: 'Active IP',
          value: s.activeIp.isEmpty ? (cfg?.ip ?? '—') : s.activeIp,
        ),
        _DiagRow(label: 'Protocol', value: cfg == null ? '—' : 'v${cfg.version}'),
        _DiagRow(label: 'Bulb type', value: s.bulbType ?? '—'),
        _DiagRow(
          label: 'Last retcode',
          value: diag?.lastRetcode?.toString() ?? '—',
        ),
        _DiagRow(label: 'Last LAN scan', value: s.lastScanResult ?? '—'),
        _DiagRow(label: 'DP map', value: dpSummary, stacked: true),
        _DiagRow(label: 'Raw DPS', value: rawSummary, stacked: true),
        if (extraDps.isNotEmpty)
          _DiagRow(
            label: 'Extra DPs',
            value: extraDps.join(', '),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => widget.controller.refreshStatus(
              allowDiscoveryFallback: true,
              force: true,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: const Text(
              'Refresh DPS',
              style: TextStyle(fontSize: 11.5),
            ),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF66A3FF),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
          ),
        ),
      ],
    );
  }

  static String _formatRawDps(Map<String, dynamic>? rawDps) {
    if (rawDps == null || rawDps.isEmpty) return '—';
    final keys = rawDps.keys.toList()
      ..sort((a, b) {
        final ai = int.tryParse(a);
        final bi = int.tryParse(b);
        if (ai != null && bi != null) return ai.compareTo(bi);
        return a.compareTo(b);
      });
    return keys.map((k) => '$k: ${rawDps[k]}').join('  ');
  }

  static List<String> _findExtraDpIds(
    Map<String, dynamic>? rawDps,
    Map<String, dynamic>? dpMap,
  ) {
    if (rawDps == null || rawDps.isEmpty) return const [];
    final mappedIds = <String>{
      if (dpMap != null)
        for (final entry in dpMap.entries)
          if (!entry.key.startsWith('value_') && entry.value != null)
            entry.value.toString(),
    };
    final extras = rawDps.keys.where((k) => !mappedIds.contains(k)).toList()
      ..sort((a, b) {
        final ai = int.tryParse(a);
        final bi = int.tryParse(b);
        if (ai != null && bi != null) return ai.compareTo(bi);
        return a.compareTo(b);
      });
    return extras;
  }

  static String _statusLabel(
    ConnectionStatus status,
    TuyaClientDiagnostics? diag,
  ) {
    final base = switch (status) {
      ConnectionStatus.disconnected => 'Disconnected',
      ConnectionStatus.connecting => 'Connecting…',
      ConnectionStatus.scanning => 'Scanning LAN…',
      ConnectionStatus.connected => 'Connected',
      ConnectionStatus.offline => 'Offline',
    };
    if (diag?.lastFailure == TuyaFailureKind.authFailed) {
      return '$base · Wrong local key';
    }
    return base;
  }
}

class _DiagRow extends StatelessWidget {
  final String label;
  final String value;

  /// Renders the value on its own wrapped line (used for long DP maps).
  final bool stacked;

  const _DiagRow({required this.label, required this.value, this.stacked = false});

  @override
  Widget build(BuildContext context) {
    if (stacked) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF7D8596),
              ),
            ),
            const SizedBox(height: 2),
            SelectableText(
              value,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFFD7DCE6),
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFF7D8596),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFFD7DCE6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}