import 'package:flutter/services.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../pilot/pilot_evidence.dart';
import 'online_room_screen.dart';
import 'beta_readiness_screen.dart';
import 'room_session_screen.dart';
import 'route_preparation_screen.dart';
import 'scene_route_screen.dart';
import 'studio_config_screen.dart';

/// Explicit source pilot navigation. The independent development surfaces
/// are not yet an integrated tour runtime; no permission or network on entry.
class PilotWorkspaceScreen extends StatefulWidget {
  const PilotWorkspaceScreen({super.key});
  @override
  State<PilotWorkspaceScreen> createState() => _PilotWorkspaceScreenState();
}
class _PilotWorkspaceScreenState extends State<PilotWorkspaceScreen> {
  final _evidence = PilotEvidence();

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tour pilot workspace')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
      Text('Controlled field trial', style: Theme.of(context).textTheme.headlineSmall),
      const Text('Local integrated route and room controls plus independent online/configuration tools. Native outgoing soundtrack and device proof still unavailable. Use only authorized test phones on a trusted network.'),
      const SizedBox(height: 16),
      FilledButton(onPressed: () => _open(const RoomSessionScreen(enableVisual: true, enableCoordination: true, enableTour: true)),
        child: const Text('Local voice, visual & group room')),
      OutlinedButton(onPressed: () => _open(const OnlineRoomScreen()),
        child: const Text('Separate online voice trial')),
      OutlinedButton(onPressed: () => _open(const RoutePreparationScreen()), child: const Text('Prepare route')),
      OutlinedButton(onPressed: () => _open(const SceneRouteScreen()), child: const Text('Route cue trial')),
      OutlinedButton(onPressed: () => _open(const StudioConfigScreen()), child: const Text('Audio studio configuration')),
      const Divider(),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Field evidence'),
        subtitle: Text('${_evidence.observed} / ${PilotCase.values.length} observations; ${_evidence.issues} issues. Not release-ready.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(PilotEvidenceScreen(evidence: _evidence)),
      ),
      ListTile(contentPadding: EdgeInsets.zero,
        title: const Text('Beta readiness & support'),
        subtitle: const Text('Packaging blocked · privacy and issue summary'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(const BetaReadinessScreen())),
    ])),
  );
}

class PilotEvidenceScreen extends StatefulWidget {
  const PilotEvidenceScreen({super.key, required this.evidence});
  final PilotEvidence evidence;
  @override
  State<PilotEvidenceScreen> createState() => _PilotEvidenceScreenState();
}
class _PilotEvidenceScreenState extends State<PilotEvidenceScreen> {
  final _invalid = <PilotMetric>{};
  late final Map<PilotMetric, TextEditingController> _inputs;
  PilotEvidence get evidence => widget.evidence;

  @override
  void initState() {
    super.initState();
    _inputs = {for (final metric in PilotMetric.values)
      metric: TextEditingController(text: evidence.value(metric)?.toString() ?? '')};
  }
  @override
  void dispose() {
    for (final input in _inputs.values) { input.dispose(); }
    super.dispose();
  }
  String _label(PilotOutcome outcome) => switch (outcome) {
    PilotOutcome.untested => 'Untested',
    PilotOutcome.observedPass => 'Observed pass',
    PilotOutcome.observedIssue => 'Observed issue',
  };
  void _measure(PilotMetric metric, String raw) {
    setState(() {
      try { evidence.measure(metric, raw); _invalid.remove(metric); }
      on FormatException { evidence.measure(metric, ''); _invalid.add(metric); }
    });
  }
  Future<void> _copy() async {
    if (_invalid.isNotEmpty) return;
    await Clipboard.setData(ClipboardData(text: evidence.exportJson()));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unverified observations copied')));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Field evidence')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Enter only observations made on physical test phones. All items start untested. Leave measurements blank until independently measured. Do not enter personal or location data.'),
      for (final test in PilotCase.values) ...[
        const SizedBox(height: 16),
        Text(test.label),
        DropdownButton<PilotOutcome>(
          isExpanded: true,
          value: evidence.outcome(test),
          items: [for (final outcome in PilotOutcome.values)
            DropdownMenuItem(value: outcome, child: Text(_label(outcome)))],
          onChanged: (value) { if (value != null) setState(() => evidence.record(test, value)); },
        ),
      ],
      const Divider(),
      for (final metric in PilotMetric.values) ...[
        const SizedBox(height: 12),
        Text(metric.label),
        TextField(controller: _inputs[metric],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(hintText: 'Unmeasured', errorText: _invalid.contains(metric) ? 'Invalid measurement' : null),
          onChanged: (raw) => _measure(metric, raw)),
      ],
      const SizedBox(height: 20),
      FilledButton(onPressed: _invalid.isEmpty ? _copy : null, child: const Text('Copy unverified evidence JSON')),
      TextButton(onPressed: () {
        setState(() {
          evidence.clear(); _invalid.clear();
          for (final input in _inputs.values) { input.clear(); }
        });
      }, child: const Text('Clear all observations')),
      const Text('In memory only. Closing the workspace clears the record. Release readiness requires independent evidence and review.'),
    ])),
  );
}
