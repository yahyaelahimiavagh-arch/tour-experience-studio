// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../pilot/pilot_evidence.dart';
import 'online_room_screen.dart';
import 'beta_readiness_screen.dart';
import 'integrated_tour_screen.dart';
import 'pilot_evidence_screen.dart';
import 'route_preparation_screen.dart';
import 'scene_route_screen.dart';
import 'studio_config_screen.dart';

/// Explicit source pilot navigation. No permission/network on entry.
/// The integrated local role workspace shares live room controllers.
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
      const Text('Local integrated route and room controls plus independent online/configuration tools. Android program audio is an opt-in source candidate; physical proof is pending. Use only authorized test phones on a trusted network.'),
      const SizedBox(height: 16),
      FilledButton(onPressed: () => _open(IntegratedTourScreen(evidence: _evidence)),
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

