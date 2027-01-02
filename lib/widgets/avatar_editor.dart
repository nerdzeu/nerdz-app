import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:provider/provider.dart';

/// The user's own avatar, or the one of a project they own, with a pencil: a tap changes or removes it.
class AvatarEditor extends StatefulWidget {
  const new({super.key, required this.info, this.url, this.size = 72, this.onChanged});

  final Info info;

  /// The address of the picture, when it is not the one of [info]: see [Avatar.url].
  final String? url;
  final double size;

  /// Called once the picture changed: after [AppState.refreshMe], when it is the user's.
  final Future<void> Function()? onChanged;

  @override
  State<AvatarEditor> createState() => _AvatarEditorState();
}

class _AvatarEditorState extends State<AvatarEditor> {
  bool _busy = false;

  int? get _project => widget.info.isProject ? widget.info.id : null;

  /// A project without a picture has no address at all.
  bool get _removable => widget.info.isProject ? widget.info.image.isNotEmpty : !widget.info.hasDefaultAvatar;

  Future<void> _menu() async {
    final remove = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_outlined),
              title: const Text('Change picture'),
              onTap: () => Navigator.of(context).pop(false),
            ),
            if (_removable)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Remove picture'),
                onTap: () => Navigator.of(context).pop(true),
              ),
          ],
        ),
      ),
    );
    if (remove == null || !mounted) return;
    final api = context.read<NerdzApi>();
    await _run(remove ? () => api.removeAvatar(project: _project) : () => _pick(api));
  }

  /// False when the user picked nothing.
  Future<bool> _pick(NerdzApi api) async {
    final file = await FilePicker.pickFile(type: FileType.image);
    if (file == null) return false;
    final length = await file.length() ?? 0;
    if (length > maxImageBytes) {
      throw ApiException(413, '${file.name}: too large (max ${maxImageBytes ~/ (1024 * 1024)} MB)');
    }
    await api.setAvatar(file.name, length, file.readAsByteStream, project: _project);
    return true;
  }

  Future<void> _run(Future<Object?> Function() change) async {
    final app = context.read<AppState>();
    setState(() => _busy = true);
    try {
      if (await change() == false) return;
      if (_project == null) await app.refreshMe();
      await widget.onChanged?.call();
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.info.isProject ? 'Change the picture of the project' : 'Change your profile picture',
      child: Stack(
        alignment: Alignment.center,
        children: [
          Avatar(info: widget.info, url: widget.url, size: widget.size, onTap: _busy ? null : () => unawaited(_menu())),
          if (_busy) const CircularProgressIndicator(strokeWidth: 3),
          Positioned(
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 2),
                ),
                child: Icon(Icons.edit, size: 13, color: scheme.onPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
