import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/light_device_config.dart';

/// Clean one-time onboarding / key import screen for the Room batten.
class SetupScreen extends StatefulWidget {
  final LightDeviceConfig? initialConfig;
  final bool canCancel;
  final Future<void> Function(LightDeviceConfig config) onSaveConfig;
  final VoidCallback? onCancel;

  const SetupScreen({
    super.key,
    this.initialConfig,
    this.canCancel = false,
    required this.onSaveConfig,
    this.onCancel,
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
  String? _errorText;
  String? _loadedFileName;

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

  Future<void> _pickJsonFile() async {
    setState(() => _errorText = null);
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
        _nameController.text = parsed.name;
        _deviceIdController.text = parsed.deviceId;
        _ipController.text = parsed.ip;
        _versionController.text = parsed.version.toString();
      });
    } catch (e) {
      setState(() => _errorText = e.toString().replaceFirst('FormatException: ', ''));
    }
  }

  Future<void> _saveAndConnect() async {
    setState(() {
      _errorText = null;
      _saving = true;
    });

    try {
      final raw = _importController.text.trim();
      final preferredId = _deviceIdController.text.trim().isEmpty
          ? LightDeviceConfig.defaultDeviceId
          : _deviceIdController.text.trim();
      final fallbackIp = _ipController.text.trim().isEmpty
          ? LightDeviceConfig.defaultIp
          : _ipController.text.trim();
      final fallbackVer = double.tryParse(_versionController.text.trim()) ??
          LightDeviceConfig.defaultVersion;

      final parsed = LightDeviceConfig.parseImportInput(
        raw,
        preferredDeviceId: preferredId,
        fallbackIp: fallbackIp,
        fallbackVersion: fallbackVer,
      );

      final finalConfig = parsed.copyWith(
        name: _nameController.text.trim().isEmpty
            ? parsed.name
            : _nameController.text.trim(),
        deviceId: raw.startsWith('{') || raw.startsWith('[')
            ? parsed.deviceId
            : preferredId,
        ip: raw.startsWith('{') || raw.startsWith('[') ? parsed.ip : fallbackIp,
        version: raw.startsWith('{') || raw.startsWith('[')
            ? parsed.version
            : fallbackVer,
      );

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
    return Scaffold(
      backgroundColor: const Color(0xFF0B0C10),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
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
                            color: const Color(0xFFFFB26B).withValues(alpha: 0.4),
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
                          onPressed: widget.onCancel,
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
                        InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () =>
                              setState(() => _showDetails = !_showDetails),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.memory_rounded,
                                  size: 16,
                                  color: Color(0xFF8A92A6),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Device Details · ${_nameController.text} (${_ipController.text})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0xFFC8CEDB),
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
                        if (_showDetails)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                            child: Column(
                              children: [
                                _SmallField(
                                  label: 'Name',
                                  controller: _nameController,
                                ),
                                const SizedBox(height: 8),
                                _SmallField(
                                  label: 'Device ID',
                                  controller: _deviceIdController,
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 2,
                                      child: _SmallField(
                                        label: 'LAN IP',
                                        controller: _ipController,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _SmallField(
                                        label: 'Version',
                                        controller: _versionController,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_errorText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2B1418),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(0xFFE05D5D).withValues(alpha: 0.4),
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
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF0B0C10),
                            ),
                          )
                        : const Text(
                            'Save & Connect',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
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

class _SmallField extends StatelessWidget {
  final String label;
  final TextEditingController controller;

  const _SmallField({required this.label, required this.controller});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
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
