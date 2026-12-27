// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import '../studio/audio_assets.dart';

/// User must choose their own local file and make a rights declaration.
/// No fetching or downloading recordings; imported files remain private.
class AssetImportDialog extends StatefulWidget {
  const AssetImportDialog({super.key, required this.file, required this.store});
  final XFile file;
  final AuthorizedAudioStore store;
  @override
  State<AssetImportDialog> createState() => _AssetImportDialogState();
}

class _AssetImportDialogState extends State<AssetImportDialog> {
  late final TextEditingController _title;
  final _rightsRef = TextEditingController();
  AssetRights _rights = AssetRights.original;
  bool _confirmed = false, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.file.name);
  }
  @override
  void dispose() {
    _title.dispose();
    _rightsRef.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    if (!_confirmed || _busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final asset = await widget.store.importWavStream(
        source: widget.file.openRead, declaredLength: await widget.file.length(),
        title: _title.text, rights: _rights, rightsReference: _rightsRef.text,
        rightsConfirmed: _confirmed,
      );
      if (mounted) Navigator.pop<AudioAsset>(context, asset);
    } on AudioLibraryFull {
      if (mounted) setState(() {
        _busy = false; _error = 'Local audio library is full. Remove unneeded copies in Manage local audio.';
      });
    } catch (_) {
      if (mounted) setState(() {
        _busy = false; _error = 'Import failed. Use a 48 kHz mono PCM16 WAV (up to 32 MiB) and complete the rights fields.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy,
    child: AlertDialog(title: const Text('Import authorized audio'),
      content: SizedBox(width: 400, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _title, enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Track title')),
          const SizedBox(height: 12),
          DropdownButton<AssetRights>(isExpanded: true, value: _rights,
            items: [for (final rights in AssetRights.values)
              DropdownMenuItem(value: rights, child: Text(switch (rights) {
                AssetRights.original => 'My original recording and work',
                AssetRights.licensed => 'Licensed for tour use',
                AssetRights.permission => 'Permission from rights holders',
                AssetRights.publicDomain => 'Public-domain work and recording',
              }, overflow: TextOverflow.ellipsis))],
            onChanged: _busy ? null : (value) { if (value != null) setState(() => _rights = value); },
          ),
          TextField(controller: _rightsRef, enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Rights reference (private)', helperText: 'Do not include names, credentials or documents.')),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: _confirmed,
            title: const Text('I confirm rights to the work, recording and use in this group tour.'),
            onChanged: _busy ? null : (value) => setState(() => _confirmed = value ?? false)),
          const Text('Local file only. WAV 48 kHz, mono PCM16. No recording is supplied by the app.'),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ))),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop<AudioAsset>(context), child: const Text('Cancel')),
        FilledButton(onPressed: _confirmed && !_busy ? _import : null,
          child: Text(_busy ? 'Importing…' : 'Import')),
      ],
    ));
}
