import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/light_device_config.dart';

/// Clean one-time onboarding / key import screen for the Room batten.
class SetupScreen extends StatefulWidget {
  final LightDeviceConfig? initialConfig;
  final bool canCancel;
  final Future<void> Function(LightDeviceConfig config) onSaveConfig;
  final Future<String?> Function(LightDeviceConfig config)? onScanIp;
  final Future<void> Function()? onClearConfig;
  final VoidCallback? onCancel;

  /// Optional Default Turn-On Mode card, shown when editing an existing config.
  final Widget? defaultTurnOn;

  /// Optional Diagnostics card (Phase 4), shown when editing an existing
  /// config. Built by the parent so the screen stays controller-agnostic.
  final Widget? diagnostics;

  const SetupScreen({
    super.key,
    this.initialConfig,
    this.canCancel = false,
    required this.onSaveConfig,
    this.onScanIp,
    this.onClearConfig,
    this.onCancel,
    this.defaultTurnOn,
    this.diagnostics,
  });

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late final TextEditingController _importController;
  late final TextEditingController _nameController;
  late final TextEditingController _deviceIdController;
  late final TextEditingController _ipController;
  late final TextEditingController _versionController;

  bool _showDetails = false;
  bool _saving = false;
  bool _scanningIp = false;
  String? _errorText;
  String? _scanFeedback;
  String? _loadedFileName;

  // Track which detail fields the user actually typed in, so importing a
  // tuyadevices.json never gets clobbered by prefilled placeholder values
  // (and vice-versa) when building the draft config.
  bool _nameEdited = false;
  bool _deviceIdEdited = false;
  bool _ipEdited = false;
  bool _versionEdited = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.initialConfig;
    _importController = TextEditingController(text: cfg?.localKey ?? '');
    _nameController = TextEditingController(
      text: cfg?.name ?? LightDeviceConfig.defaultDeviceName,
    );
    _deviceIdController = TextEditingController(
      text: cfg?.deviceId ?? LightDeviceConfig.defaultDeviceId,
    );
    _ipController = TextEditingController(
      text: cfg?.ip ?? LightDeviceConfig.defaultIp,
    );
    _versionController = TextEditingController(
      text: (cfg?.version ?? LightDeviceConfig.defaultVersion).toString(),
    );
  }

  @override
  void dispose() {
    _importController.dispose();
    _nameController.dispose();
    _deviceIdController.dispose();
    _ipController.dispose();
    _versionController.dispose();
    super.dispose();
  }

  void _populateFromParsed(LightDeviceConfig parsed) {
    _nameController.text = parsed.name;
    _deviceIdController.text = parsed.deviceId;
    _ipController.text = parsed.ip;
    _versionController.text = parsed.version.toString();
  }

  void _onImportTextChanged(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return;
    try {
      final parsed = LightDeviceConfig.parseImportInput(
        trimmed,
        preferredDeviceId: _deviceIdController.text.trim().isEmpty
            ? LightDeviceConfig.defaultDeviceId
            : _deviceIdController.text.trim(),
        fallbackIp: _ipController.text.trim(),
        fallbackVersion: double.tryParse(_versionController.text.trim()) ??
            LightDeviceConfig.defaultVersion,
      );
      setState(() {
        _errorText = null;
        _populateFromParsed(parsed);
      });
    } catch (_) {
      // User may still be typing/pasting partial JSON.
    }
  }

  Future<void> _pickJsonFile() async {
    setState(() {
      _errorText = null;
      _scanFeedback = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (file == null) return;
      final content = utf8.decode(await file.readAsBytes());

      final parsed = LightDeviceConfig.parseImportInput(
        content,
        preferredDeviceId: _deviceIdController.text.trim().isEmpty
            ? LightDeviceConfig.defaultDeviceId
            : _deviceIdController.text.trim(),
        fallbackIp: _ipController.text.trim(),
        fallbackVersion: double.tryParse(_versionController.text.trim()) ??
            LightDeviceConfig.defaultVersion,
      );

      setState(() {
        _loadedFileName = file.name;
        _importController.text = parsed.localKey;
        _populateFromParsed(parsed);
      });
    } catch (e) {
      setState(
        () => _errorText = e.toString().replaceFirst('FormatException: ', ''),
      );
    }
  }

  LightDeviceConfig _buildDraftConfig() {
    final raw = _importController.text.trim();
    final typedId = _deviceIdController.text.trim();
    final typedIp = _ipController.text.trim();
    final typedVersion = double.tryParse(_versionController.text.trim());
    final preferredId =
        typedId.isEmpty ? LightDeviceConfig.defaultDeviceId : typedId;
    final fallbackIp =
        typedIp.isEmpty ? LightDeviceConfig.defaultIp : typedIp;
    final fallbackVer = typedVersion ?? LightDeviceConfig.defaultVersion;

    final parsed = LightDeviceConfig.parseImportInput(
      raw,
      preferredDeviceId: preferredId,
      fallbackIp: fallbackIp,
      fallbackVersion: fallbackVer,
    );

    // Only override values that came from the import with detail fields the
    // user explicitly edited; parsed JSON values win otherwise.
    final typedName = _nameController.text.trim();
    return parsed.copyWith(
      name: _nameEdited && typedName.isNotEmpty ? typedName : parsed.name,
      deviceId:
          _deviceIdEdited && typedId.isNotEmpty ? typedId : parsed.deviceId,
      ip: _ipEdited && typedIp.isNotEmpty ? typedIp : parsed.ip,
      version: _versionEdited && typedVersion != null
          ? typedVersion
          : parsed.version,
    );
  }

  Future<void> _scanLanForIp() async {
    if (widget.onScanIp == null || _scanningIp || _saving) return;
    setState(() {
      _errorText = null;
      _scanFeedback = null;
      _scanningIp = true;
    });
    try {
      final draft = _buildDraftConfig();
      final foundIp = await widget.onScanIp!(draft);
      if (!mounted) return;
      if (foundIp != null && foundIp.isNotEmpty) {
        setState(() {
          _ipController.text = foundIp;
          _scanFeedback = 'Found light at $foundIp';
          _scanningIp = false;
        });
      } else {
        setState(() {
          _errorText =
              'Could not find device on LAN. Check Wi-Fi and wall switch power.';
          _scanningIp = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = e.toString().replaceFirst('FormatException: ', '');
        _scanningIp = false;
      });
    }
  }

  Future<void> _saveAndConnect() async {
    setState(() {
      _errorText = null;
      _scanFeedback = null;
      _saving = true;
    });

    try {
      final finalConfig = _buildDraftConfig();
      await widget.onSaveConfig(finalConfig);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = e.toString().replaceFirst('FormatException: ', '');
          _saving = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0C10),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1A1D26),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFFFFB26B)
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                          child: const Icon(
                            Icons.lightbulb_outline_rounded,
                            color: Color(0xFFFFB26B),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Local Light Setup',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFF5F7FA),
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                '100% LAN · Encrypted locally · Zero cloud',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF8A92A6),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.canCancel && widget.onCancel != null)
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            color: const Color(0xFF8A92A6),
                            onPressed: _saving ? null : widget.onCancel,
                          ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF14161D),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.07),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _saving ? null : _pickJsonFile,
                            icon: const Icon(Icons.file_open_rounded, size: 18),
                            label: Text(
                              _loadedFileName == null
                                  ? 'Import tuyadevices.json'
                                  : 'Imported $_loadedFileName',
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFFC58A),
                              side: BorderSide(
                                color: const Color(0xFFFFC58A)
                                    .withValues(alpha: 0.35),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Or paste tuyadevices.json / 16-char Local Key:',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF9BA3B6),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _importController,
                            maxLines: 3,
                            minLines: 1,
                            onChanged: _onImportTextChanged,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFFF1F4FA),
                            ),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: const Color(0xFF0E1016),
                              hintText: 'Paste local_key or JSON…',
                              hintStyle:
                                  const TextStyle(color: Color(0xFF565D6E)),
                              contentPadding: const EdgeInsets.all(12),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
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
                              onTap: () =>
                                  setState(() => _showDetails = !_showDetails),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.memory_rounded,
                                      size: 16,
                                      color: Color(0xFF8A92A6),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: ListenableBuilder(
                                        listenable: Listenable.merge([
                                          _nameController,
                                          _ipController,
                                        ]),
                                        builder: (context, _) => Text(
                                          'Device Details · ${_nameController.text} (${_ipController.text})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFFC8CEDB),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      _showDetails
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
                            child: _showDetails
                                ? Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        14, 0, 14, 14),
                                    child: Column(
                                      children: [
                                        _SmallField(
                                          label: 'Name',
                                          controller: _nameController,
                                          onChanged: () => setState(
                                              () => _nameEdited = true),
                                        ),
                                        const SizedBox(height: 8),
                                        _SmallField(
                                          label: 'Device ID',
                                          controller: _deviceIdController,
                                          onChanged: () => setState(
                                              () => _deviceIdEdited = true),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              flex: 2,
                                              child: _SmallField(
                                                label: 'LAN IP',
                                                controller: _ipController,
                                                onChanged: () => setState(
                                                    () => _ipEdited = true),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: _SmallField(
                                                label: 'Version',
                                                controller:
                                                    _versionController,
                                                onChanged: () => setState(
                                                    () => _versionEdited =
                                                        true),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (widget.onScanIp != null) ...[
                                          const SizedBox(height: 10),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: TextButton.icon(
                                              onPressed: (_scanningIp || _saving)
                                                  ? null
                                                  : _scanLanForIp,
                                              icon: _scanningIp
                                                  ? const SizedBox(
                                                      width: 14,
                                                      height: 14,
                                                      child:
                                                          CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color:
                                                            Color(0xFF66A3FF),
                                                      ),
                                                    )
                                                  : const Icon(
                                                      Icons.radar_rounded,
                                                      size: 16,
                                                    ),
                                              label: Text(
                                                _scanningIp
                                                    ? 'Scanning LAN…'
                                                    : 'Auto-Find Light IP on LAN',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                ),
                                              ),
                                              style: TextButton.styleFrom(
                                                foregroundColor:
                                                    const Color(0xFF66A3FF),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                    if (widget.defaultTurnOn != null) ...[
                      const SizedBox(height: 12),
                      widget.defaultTurnOn!,
                    ],
                    if (widget.diagnostics != null) ...[
                      const SizedBox(height: 12),
                      widget.diagnostics!,
                    ],
                    if (_scanFeedback != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10241C),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFF3FD08F)
                                .withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          _scanFeedback!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF9DF0C8),
                          ),
                        ),
                      ),
                    ],
                    if (_errorText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2B1418),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFFE05D5D)
                                .withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          _errorText!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFFFB4B4),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _saving ? null : _saveAndConnect,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFFFB26B),
                        foregroundColor: const Color(0xFF0B0C10),
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _saving
                          ? const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  height: 16,
                                  width: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF0B0C10),
                                  ),
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'Connecting & Scanning LAN…',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            )
                          : const Text(
                              'Save & Connect',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                    if (widget.canCancel && widget.onClearConfig != null) ...[
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: _saving ? null : widget.onClearConfig,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF7D8596),
                        ),
                        child: const Text(
                          'Forget Saved Key',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SmallField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final VoidCallback? onChanged;

  const _SmallField({
    required this.label,
    required this.controller,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: (_) => onChanged?.call(),
      style: const TextStyle(fontSize: 12.5, color: Color(0xFFE4E8F1)),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 11.5, color: Color(0xFF8A92A6)),
        isDense: true,
        filled: true,
        fillColor: const Color(0xFF0E1016),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
    );
  }
}
