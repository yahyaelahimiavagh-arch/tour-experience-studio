// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../routes/route_manifest.dart';
import '../studio/audio_assets.dart';

class RouteStopEditor extends StatefulWidget {
  const RouteStopEditor({super.key, this.stop, required this.assets});
  final PreparedStop? stop;
  final List<AudioAsset> assets;
  @override
  State<RouteStopEditor> createState() => _RouteStopEditorState();
}

class _RouteStopEditorState extends State<RouteStopEditor> {
  late final Map<String, TextEditingController> _fields;
  RouteSoundtrack? _soundtrack;
  bool _repeatable = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final stop = widget.stop;
    _fields = {
      'Title': TextEditingController(text: stop?.title ?? ''),
      'Guest note': TextEditingController(text: stop?.guestNote ?? ''),
      'Latitude': TextEditingController(text: stop?.latitude.toString() ?? ''),
      'Longitude': TextEditingController(text: stop?.longitude.toString() ?? ''),
      'Entry radius (m)': TextEditingController(text: (stop?.enterRadiusMeters ?? 40).toString()),
      'Exit radius (m)': TextEditingController(text: (stop?.exitRadiusMeters ?? 65).toString()),
      'Dwell (ms)': TextEditingController(text: (stop?.dwellMs ?? 4000).toString()),
      'Cooldown (ms)': TextEditingController(text: (stop?.cooldownMs ?? 60000).toString()),
      'Priority': TextEditingController(text: (stop?.priority ?? 0).toString()),
    };
    _soundtrack = stop?.soundtrack;
    _repeatable = stop?.repeatable ?? false;
  }

  @override
  void dispose() {
    for (final field in _fields.values) { field.dispose(); }
    super.dispose();
  }

  String _value(String field) => _fields[field]!.text.trim();
  Widget _field(String label, {bool numeric = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(key: ValueKey('stop-field-$label'), controller: _fields[label],
      keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true, signed: true) : TextInputType.text,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
  );

  void _submit() {
    try {
      final stop = PreparedStop(id: widget.stop?.id ?? newRouteId(),
        title: _value('Title'), guestNote: _value('Guest note'),
        latitude: double.parse(_value('Latitude')), longitude: double.parse(_value('Longitude')),
        enterRadiusMeters: double.parse(_value('Entry radius (m)')),
        exitRadiusMeters: double.parse(_value('Exit radius (m)')),
        dwellMs: int.parse(_value('Dwell (ms)')), cooldownMs: int.parse(_value('Cooldown (ms)')),
        priority: int.parse(_value('Priority')), repeatable: _repeatable, soundtrack: _soundtrack);
      Navigator.pop<PreparedStop>(context, stop);
    } on FormatException {
      setState(() => _error = 'Check title, coordinates, trigger bounds and timing values.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentId = _soundtrack?.assetId;
    final known = widget.assets.any((a) => a.id == currentId);
    return AlertDialog(
      title: Text(widget.stop == null ? 'Add stop' : 'Edit stop'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _field('Title'), _field('Guest note'),
          _field('Latitude', numeric: true), _field('Longitude', numeric: true),
          Text('Soundtrack', style: Theme.of(context).textTheme.titleMedium),
          DropdownButton<String>(isExpanded: true, value: currentId ?? '',
            items: [
              const DropdownMenuItem(value: '', child: Text('Narration only')),
              if (currentId != null && !known)
                DropdownMenuItem(value: currentId, child: const Text('Missing local asset')),
              for (final asset in widget.assets)
                DropdownMenuItem(value: asset.id, child: Text(asset.title, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (id) {
              if (id == null) return;
              if (id.isEmpty) { setState(() => _soundtrack = null); return; }
              for (final asset in widget.assets) {
                if (asset.id == id) { setState(() => _soundtrack = RouteSoundtrack.fromAsset(asset)); return; }
              }
            },
          ),
          const SizedBox(height: 12),
          _field('Entry radius (m)', numeric: true), _field('Exit radius (m)', numeric: true),
          _field('Dwell (ms)', numeric: true), _field('Cooldown (ms)', numeric: true),
          _field('Priority', numeric: true),
          SwitchListTile(title: const Text('Repeat after exit and cooldown'),
            contentPadding: EdgeInsets.zero, value: _repeatable,
            onChanged: (value) => setState(() => _repeatable = value)),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop<PreparedStop>(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Save stop')),
      ],
    );
  }
}
