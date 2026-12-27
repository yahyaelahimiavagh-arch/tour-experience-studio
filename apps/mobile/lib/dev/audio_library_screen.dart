// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../studio/audio_assets.dart';

/// Accessible only outside the source trial room. Destructive actions need an
/// explicit confirmation. No upload, export or playback of the library.
class AudioLibraryScreen extends StatefulWidget {
  const AudioLibraryScreen({super.key, required this.store});
  final AuthorizedAudioStore store;

  @override
  State<AudioLibraryScreen> createState() => _AudioLibraryScreenState();
}

class _AudioLibraryScreenState extends State<AudioLibraryScreen> {
  List<AudioLibraryEntry> _entries = const [];
  bool _busy = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? message}) async {
    if (mounted) setState(() { _busy = true; _message = message; });
    try {
      final entries = await widget.store.inventory();
      if (mounted) setState(() => _entries = entries);
    } catch (_) {
      if (mounted) setState(() { _entries = const []; _message = 'Library could not be read. Retry.'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(AudioLibraryEntry entry) async {
    if (_busy) return;
    final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Remove local soundtrack?'),
      content: const Text('This removes the app’s copy and rights record, including incomplete copies. The original file stays unchanged. Saved routes that reference this soundtrack will fail audio preflight until edited. This cannot be undone in the app.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove copy')),
      ],
    ));
    if (!mounted || confirm != true) return;
    setState(() { _busy = true; _message = null; });
    var message = 'Local soundtrack and rights record removed.';
    try { await widget.store.remove(entry.id); }
    catch (_) { message = 'Removal incomplete or unavailable. Check the refreshed library and retry.'; }
    if (mounted) await _load(message: message);
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy,
    child: Scaffold(appBar: AppBar(title: const Text('Local audio library')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Imported audio and rights declarations remain in app-private storage. Remove a copy if permission ends or you no longer need it. No automatic backup or upload is implemented; device backups are not verified.'),
        const Text('New imports: up to 32 MiB per track, 256 MiB and 128 entries for the library.'),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Semantics(liveRegion: true, child: Text(_message!)),
        if (!_busy && _entries.isEmpty) const Text('No readable local entries.'),
        for (final entry in _entries) Card(child: ListTile(
          title: Text(entry.metadata?.title ?? 'Incomplete or damaged copy'),
          subtitle: Text(entry.metadata == null ? 'Not ready for playback' : 'Rights declared: ${entry.metadata!.rights.name} · integrity checked at cue time'),
          trailing: IconButton(tooltip: 'Remove local copy', icon: const Icon(Icons.delete_outline),
            onPressed: _busy ? null : () => _remove(entry)),
        )),
        OutlinedButton(onPressed: _busy ? null : () => _load(), child: const Text('Refresh library')),
      ]))));
}
