import 'dart:async' show unawaited;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/custom_scene.dart';
import '../../models/light_state.dart';

/// Compact "My Scenes" strip on the Home screen for saving, applying, and
/// deleting user-defined scenes shared across UI, Windows Tray, and Siri.
class CustomScenesBar extends StatelessWidget {
  final List<CustomScene> scenes;
  final LightState state;
  final Future<void> Function(CustomScene scene) onApplyScene;
  final Future<void> Function(String name) onSaveCurrentScene;
  final Future<void> Function(String id) onDeleteScene;

  const CustomScenesBar({
    super.key,
    required this.scenes,
    required this.state,
    required this.onApplyScene,
    required this.onSaveCurrentScene,
    required this.onDeleteScene,
  });

  Future<void> _promptSaveScene(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _SaveSceneDialog(summary: _currentSummary()),
    );
    if (name != null && name.isNotEmpty) {
      await onSaveCurrentScene(name);
    }
  }

  String _currentSummary() {
    if (state.isCandleAssist) {
      return 'Candle Amber · ${state.brightness}%';
    }
    if (state.mode == LightMode.colour) {
      return '${state.hexCode} · ${state.brightness}%';
    }
    return '${state.activeKelvin}K · ${state.brightness}%';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF14161D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.bookmarks_outlined,
                size: 15,
                color: Color(0xFF8A92A6),
              ),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  'My Scenes',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFD4D8E2),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: () => unawaited(_promptSaveScene(context)),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text(
                  'Save Scene',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFFFC58A),
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
              ),
            ],
          ),
          if (scenes.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Save your favorite white shade or RGB look for 1-tap, Tray & Siri.',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF7D8596)),
              ),
            )
          else ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final scene in scenes)
                  _SceneChip(
                    scene: scene,
                    selected: state.isOn &&
                        state.activePresetId == scene.statePresetId,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      unawaited(onApplyScene(scene));
                    },
                    onDelete: () => unawaited(onDeleteScene(scene.id)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SceneChip extends StatelessWidget {
  final CustomScene scene;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _SceneChip({
    required this.scene,
    required this.selected,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final accent = scene.visualColor;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.16)
                : const Color(0xFF0E1016),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.72)
                  : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent,
                ),
              ),
              const SizedBox(width: 7),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    scene.name,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? const Color(0xFFF5F7FA)
                          : const Color(0xFFD7DCE6),
                    ),
                  ),
                  Text(
                    scene.subtitle,
                    style: const TextStyle(
                      fontSize: 10,
                      color: Color(0xFF7D8596),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: 'Delete ${scene.name}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onDelete,
                  child: const Padding(
                    padding: EdgeInsets.all(3),
                    child: Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: Color(0xFF7D8596),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SaveSceneDialog extends StatefulWidget {
  final String summary;

  const _SaveSceneDialog({required this.summary});

  @override
  State<_SaveSceneDialog> createState() => _SaveSceneDialogState();
}

class _SaveSceneDialogState extends State<_SaveSceneDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) {
      Navigator.of(context).pop(trimmed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF14161D),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      title: const Text(
        'Save Custom Scene',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: Color(0xFFF5F7FA),
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Saves the current light state (${widget.summary}) for 1-tap, Windows Tray, and Siri access.',
              style: const TextStyle(fontSize: 12, color: Color(0xFF8A92A6)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: const TextStyle(fontSize: 14, color: Color(0xFFF5F7FA)),
              decoration: InputDecoration(
                hintText: 'e.g. Movie Night, Late Coding',
                hintStyle: const TextStyle(color: Color(0xFF565D6E)),
                filled: true,
                fillColor: const Color(0xFF0E1016),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            'Cancel',
            style: TextStyle(color: Color(0xFF8A92A6)),
          ),
        ),
        FilledButton(
          onPressed: _submit,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFFFB26B),
            foregroundColor: const Color(0xFF0B0C10),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
