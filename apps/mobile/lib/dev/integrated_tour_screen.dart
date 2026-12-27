// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../domain.dart';
import '../pilot/pilot_evidence.dart';
import 'beta_readiness_screen.dart';
import 'pilot_evidence_screen.dart';
import 'room_session_screen.dart';
import 'route_preparation_screen.dart';

/// Passive entry to one local pilot role. Selecting a role does not start a
/// session, request permission, detect the network or grant authority.
class IntegratedTourScreen extends StatefulWidget {
  const IntegratedTourScreen({super.key, this.evidence});
  final PilotEvidence? evidence;
  @override
  State<IntegratedTourScreen> createState() => _IntegratedTourScreenState();
}

class _IntegratedTourScreenState extends State<IntegratedTourScreen> {
  late final PilotEvidence _evidence = widget.evidence ?? PilotEvidence();

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) setState(() {});
  }

  Future<void> _role(SessionRole role) => _open(RoomSessionScreen(
    role: role, enableTour: true, enableVisual: true, enableCoordination: true,
  ));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tour Experience Studio')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
      Text('Local tour', style: Theme.of(context).textTheme.headlineMedium),
      const Text('Source pilot · authorized test phones on trusted Wi-Fi. No production release.'),
      const SizedBox(height: 20),
      _RoleCard(icon: Icons.mic_none_outlined, title: 'Guide studio',
        description: 'Choose a route, invite the group, direct narration and approved content.',
        onTap: () => _role(SessionRole.director)),
      _RoleCard(icon: Icons.headphones_outlined, title: 'Listen to tour',
        description: 'Join with the guide invitation. Listen and view approved tour content.',
        onTap: () => _role(SessionRole.guest)),
      _RoleCard(icon: Icons.videocam_outlined, title: 'Assistant camera',
        description: 'Use a separate invitation and wait for the guide’s approval.',
        onTap: () => _role(SessionRole.contributor)),
      const SizedBox(height: 20),
      OutlinedButton.icon(icon: const Icon(Icons.route_outlined),
        onPressed: () => _open(const RoutePreparationScreen()), label: const Text('Prepare routes and audio')),
      const Divider(height: 32),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Field evidence'),
        subtitle: Text('${_evidence.observed} / ${PilotCase.values.length} observations · ${_evidence.issues} issues'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(PilotEvidenceScreen(evidence: _evidence))),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Readiness and support'),
        subtitle: const Text('Package not authorized · physical tests pending'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(const BetaReadinessScreen())),
      const Text('Local route schematic, not a street basemap. Online voice is a separate development trial.'),
    ])),
  );
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({required this.icon, required this.title, required this.description, required this.onTap});
  final IconData icon;
  final String title, description;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      leading: Icon(icon, size: 32),
      title: Text(title, style: Theme.of(context).textTheme.titleLarge),
      subtitle: Text(description),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}
