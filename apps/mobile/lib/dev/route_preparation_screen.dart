// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import '../routes/demo_route.dart';
import '../routes/guest_route_context.dart';
import '../routes/local_route_store.dart';
import '../routes/route_manifest.dart';
import '../routes/route_cue_preflight.dart';
import '../routes/route_workspace.dart';
import '../studio/audio_assets.dart';
import 'asset_import_dialog.dart';
import 'audio_library_screen.dart';
import 'route_stop_editor.dart';
import 'scene_route_screen.dart';

/// Opt-in source UI. No live session or program audio is started here.
class RoutePreparationScreen extends StatefulWidget {
  const RoutePreparationScreen({super.key, this.workspace});
  final RouteWorkspace? workspace;
  @override
  State<RoutePreparationScreen> createState() => _RoutePreparationScreenState();
}

class _RoutePreparationScreenState extends State<RoutePreparationScreen> {
  RouteWorkspace? _workspace;
  List<RouteCatalogEntry> _catalog = const [];
  bool _loading = true;
  String? _error, _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final workspace = _workspace ?? widget.workspace ?? await RouteWorkspace.open();
      final catalog = await workspace.routes.catalog();
      if (mounted) setState(() { _workspace = workspace; _catalog = catalog; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _error = 'Private route storage is unavailable.'; _loading = false; });
    }
  }

  Future<void> _edit(RouteDraft draft) async {
    final workspace = _workspace;
    if (workspace == null) return;
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => RouteDraftEditor(workspace: workspace, draft: draft)));
    if (mounted) await _load();
  }

  Future<void> _history(RouteCatalogEntry entry) async {
    final workspace = _workspace;
    if (workspace == null) return;
    try {
      final versions = await workspace.routes.versions(entry.id);
      if (!mounted) return;
      final version = await showDialog<int>(context: context, builder: (context) => SimpleDialog(
        title: const Text('Read-only saved versions'),
        children: [for (final version in versions)
          SimpleDialogOption(onPressed: () => Navigator.pop<int>(context, version), child: Text('Version $version'))],
      ));
      if (version == null) return;
      final route = await workspace.routes.load(entry.id, version);
      if (mounted) await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => GuestRoutePreview(route: route.guestContext())));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This revision could not be read. No older version substituted.')));
    }
  }

  Future<void> _delete(RouteCatalogEntry entry) async {
    final workspace = _workspace;
    if (workspace == null || _loading) return;
    final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Delete all route versions?'),
      content: const Text('Every saved revision of this route, including earlier notes and stop locations, will be removed from the local library. Imported audio is separate and remains. This cannot be undone in the app.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete all versions')),
      ],
    ));
    if (!mounted || confirm != true) return;
    setState(() { _loading = true; _notice = null; });
    var notice = 'All saved versions removed.';
    try { await workspace.routes.deleteRoute(entry.id, expectedVersion: entry.version); }
    on RouteRevisionConflict { notice = 'Route changed. Review the current version before deleting.'; }
    catch (_) { notice = 'Deletion incomplete or unavailable. Review the refreshed list and retry.'; }
    if (mounted) {
      setState(() => _notice = notice);
      await _load();
    }
  }

  Future<void> _audioLibrary() async {
    final workspace = _workspace;
    if (workspace == null || _loading) return;
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => AudioLibraryScreen(store: workspace.audio)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Route preparation')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Local route library · source preview. Use no personal traveler details.'),
      if (_notice != null) Semantics(liveRegion: true, child: Text(_notice!)),
      const SizedBox(height: 14),
      if (_loading) const Center(child: CircularProgressIndicator())
      else if (_error != null) ...[
        Text(_error!), OutlinedButton(onPressed: _load, child: const Text('Retry')),
      ] else ...[
        FilledButton.icon(onPressed: () => _edit(RouteDraft(id: newRouteId(), baseVersion: 0,
          title: '', stops: const [])), icon: const Icon(Icons.add), label: const Text('New route')),
        OutlinedButton.icon(onPressed: () => _edit(syntheticDemoDraft()),
          icon: const Icon(Icons.route_outlined), label: const Text('Create sample route')),
        OutlinedButton.icon(onPressed: _audioLibrary, icon: const Icon(Icons.library_music_outlined),
          label: const Text('Manage local audio')),
        const SizedBox(height: 16),
        if (_catalog.isEmpty) const Text('No saved routes yet.'),
        for (final entry in _catalog) Card(child: ListTile(
          title: Text(entry.manifest?.title ?? 'Damaged route revision'),
          subtitle: Text('Version ${entry.version}${entry.damaged ? ' · unavailable' : ' · ${entry.manifest!.stops.length} stops'}'),
          onTap: entry.manifest == null ? null : () => _edit(entry.manifest!.toDraft()),
          trailing: PopupMenuButton<String>(
            tooltip: 'Route actions',
            onSelected: (value) {
              if (value == 'history') { _history(entry); }
              else if (value == 'delete') { _delete(entry); }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'history', child: Text('Version history')),
              PopupMenuItem(value: 'delete', child: Text('Delete all versions')),
            ]),
        )),
      ],
    ]),
  );
}

class RouteDraftEditor extends StatefulWidget {
  const RouteDraftEditor({super.key, required this.workspace, required this.draft});
  final RouteWorkspace workspace;
  final RouteDraft draft;
  @override
  State<RouteDraftEditor> createState() => _RouteDraftEditorState();
}

class _RouteDraftEditorState extends State<RouteDraftEditor> {
  late final TextEditingController _title;
  late List<PreparedStop> _stops;
  late int _baseVersion;
  List<AudioAsset> _assets = const [];
  RouteManifest? _saved;
  bool _busy = false, _dirty = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.draft.title);
    _stops = List<PreparedStop>.of(widget.draft.stops);
    _baseVersion = widget.draft.baseVersion;
    _dirty = _baseVersion == 0;
    _loadAssets();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _loadAssets() async {
    try {
      final assets = await widget.workspace.audio.list();
      if (mounted) setState(() => _assets = assets);
    } catch (_) {
      if (mounted) setState(() => _message = 'Local audio library unavailable.');
    }
  }

  void _changed() { _dirty = true; _saved = null; _message = null; }

  Future<void> _editStop([int? index]) async {
    final result = await showDialog<PreparedStop>(context: context, builder: (_) =>
      RouteStopEditor(stop: index == null ? null : _stops[index], assets: _assets));
    if (!mounted || result == null) return;
    setState(() {
      if (index == null) { _stops.add(result); }
      else { _stops[index] = result; }
      _changed();
    });
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _stops.length) return;
    setState(() { final stop = _stops.removeAt(from); _stops.insert(to, stop); _changed(); });
  }

  Future<void> _importAudio() async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'WAV audio', extensions: ['wav'],
          mimeTypes: ['audio/wav', 'audio/x-wav'], uniformTypeIdentifiers: ['com.microsoft.waveform-audio']),
      ]);
      if (!mounted || file == null) return;
      final asset = await showDialog<AudioAsset>(context: context, barrierDismissible: false,
        builder: (_) => AssetImportDialog(file: file, store: widget.workspace.audio));
      if (mounted && asset != null) {
        await _loadAssets();
        if (mounted) setState(() => _message = 'Track imported. Assign it to a stop.');
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'File selection unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_dirty) return;
    setState(() { _busy = true; _message = null; });
    try {
      final route = await widget.workspace.routes.save(RouteDraft(id: widget.draft.id,
        baseVersion: _baseVersion, title: _title.text, stops: _stops));
      if (mounted) setState(() {
        _saved = route; _baseVersion = route.version; _dirty = false;
        _message = 'Saved version ${route.version}.';
      });
    } on RouteRevisionConflict {
      if (mounted) setState(() => _message = 'Version conflict. Reopen the latest saved route before editing.');
    } on RouteLibraryFull {
      if (mounted) setState(() => _message = 'Route library limit reached. Delete an unneeded route and its history from the route library.');
    } on RouteAssetUnavailable catch (error) {
      if (mounted) setState(() => _message = 'Soundtrack missing or changed at stop: ${_stops.firstWhere((s) => s.id == error.stopId).title}.');
    } on FormatException {
      if (mounted) setState(() => _message = 'Enter a route title and at least one valid stop.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not save the route. Existing versions are unchanged.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPreview({required bool director}) async {
    if (_dirty || _baseVersion == 0 || _busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final route = _saved ?? await widget.workspace.routes.load(widget.draft.id, _baseVersion);
      if (director) await widget.workspace.routes.verifyAssets(route);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => director ? SceneRouteScreen(route: route.toView(),
          verifyCue: (cue) async {
            await verifyCandidateCue(route: route, suggestion: cue, audio: widget.workspace.audio);
          }) : GuestRoutePreview(route: route.guestContext())));
    } on RouteAssetUnavailable {
      if (mounted) setState(() => _message = 'A soundtrack is missing or changed. Edit the route first.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Saved revision unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    if (_busy) return;
    if (!_dirty) { Navigator.pop<void>(context); return; }
    final discard = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Discard unsaved changes?'),
      content: const Text('Saved route versions will not be affected.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop<bool>(context, false), child: const Text('Keep editing')),
        FilledButton(onPressed: () => Navigator.pop<bool>(context, true), child: const Text('Discard')),
      ],
    ));
    if (mounted && discard == true) Navigator.pop<void>(context);
  }

  String _soundtrackLabel(PreparedStop stop) {
    final ref = stop.soundtrack;
    if (ref == null) return 'Narration only';
    for (final asset in _assets) {
      if (asset.id == ref.assetId && asset.sha256Hex == ref.sha256Hex) return asset.title;
    }
    return 'Missing or changed soundtrack';
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_dirty && !_busy,
    onPopInvokedWithResult: (didPop, _) { if (!didPop && !_busy) _leave(); },
    child: Scaffold(appBar: AppBar(title: const Text('Route editor')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        TextField(controller: _title, enabled: !_busy, decoration: const InputDecoration(
          labelText: 'Route title', border: OutlineInputBorder()),
          onChanged: (_) => setState(_changed)),
        const SizedBox(height: 8),
        Text(_dirty ? 'Unsaved draft · base version $_baseVersion' : 'Saved version $_baseVersion'),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: _busy || _stops.length >= maxRouteStops ? null : () => _editStop(),
            icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Add stop')),
          OutlinedButton.icon(onPressed: _busy ? null : _importAudio,
            icon: const Icon(Icons.library_music_outlined), label: const Text('Import WAV')),
        ]),
        const SizedBox(height: 12),
        for (var i = 0; i < _stops.length; i++) Card(child: Padding(
          padding: const EdgeInsets.all(10), child: Column(children: [
            ListTile(contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Text('${i + 1}')),
              title: Text(_stops[i].title),
              subtitle: Text(_soundtrackLabel(_stops[i])),
              onTap: _busy ? null : () => _editStop(i),
              trailing: IconButton(tooltip: 'Edit stop', icon: const Icon(Icons.edit_outlined),
                onPressed: _busy ? null : () => _editStop(i))),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              IconButton(tooltip: 'Move earlier', icon: const Icon(Icons.arrow_upward),
                onPressed: _busy || i == 0 ? null : () => _move(i, i - 1)),
              IconButton(tooltip: 'Move later', icon: const Icon(Icons.arrow_downward),
                onPressed: _busy || i == _stops.length - 1 ? null : () => _move(i, i + 1)),
              IconButton(tooltip: 'Remove from draft', icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => setState(() { _stops.removeAt(i); _changed(); })),
            ]),
          ]),
        )),
        if (_message != null) Padding(padding: const EdgeInsets.all(8), child: Text(_message!)),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy || !_dirty ? null : _save,
          child: Text(_busy ? 'Working…' : 'Save route version')),
        OutlinedButton(onPressed: _busy || _dirty ? null : () => _openPreview(director: true), child: const Text('Open director route')),
        OutlinedButton(onPressed: _busy || _dirty ? null : () => _openPreview(director: false), child: const Text('Preview guest itinerary')),
      ]),
    ));
}

class GuestRoutePreview extends StatelessWidget {
  const GuestRoutePreview({super.key, required this.route});
  final GuestRouteContext route;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Guest itinerary')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      Text(route.title, style: Theme.of(context).textTheme.headlineSmall),
      Text('Route version ${route.routeVersion} · local preview'),
      const SizedBox(height: 16),
      for (var i = 0; i < route.stops.length; i++) Card(child: ListTile(
        leading: CircleAvatar(child: Text('${i + 1}')),
        title: Text(route.stops[i].title),
        subtitle: route.stops[i].note.isEmpty ? null : Text(route.stops[i].note),
      )),
    ]),
  );
}
