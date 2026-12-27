// Compatibility bridge for the current Flutter Material migration.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'domain.dart';
import 'dev/lan_spike_screen.dart';
import 'dev/pilot_workspace_screen.dart';
import 'dev/room_session_screen.dart';
import 'dev/online_room_screen.dart';
import 'dev/studio_config_screen.dart';
import 'dev/scene_route_screen.dart';
import 'dev/route_preparation_screen.dart';

void main() => runApp(const TourExperienceStudio());

class TourExperienceStudio extends StatelessWidget {
  const TourExperienceStudio({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tour Experience Studio',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF146A62),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const bool.fromEnvironment('TES_ENABLE_INTEGRATED_TOUR')
          ? const RoomSessionScreen(enableVisual: true, enableCoordination: true, enableTour: true)
          : const bool.fromEnvironment('TES_ENABLE_PILOT')
          ? const PilotWorkspaceScreen()
          : const bool.fromEnvironment('TES_ENABLE_ONLINE_ROOM')
          ? const OnlineRoomScreen()
          : const bool.fromEnvironment('TES_ENABLE_COORDINATION')
          ? const RoomSessionScreen(enableVisual: true, enableCoordination: true)
          : const bool.fromEnvironment('TES_ENABLE_VISUAL_STUDIO')
          ? const RoomSessionScreen(enableVisual: true)
          : const bool.fromEnvironment('TES_ENABLE_ROUTE_PREPARATION')
          ? const RoutePreparationScreen()
          : const bool.fromEnvironment('TES_ENABLE_ROUTE_STUDIO')
          ? const SceneRouteScreen()
          : const bool.fromEnvironment('TES_ENABLE_AUDIO_STUDIO')
          ? const StudioConfigScreen()
          : const bool.fromEnvironment('TES_ENABLE_LAN_ROOM')
              ? const RoomSessionScreen()
          : const bool.fromEnvironment('TES_ENABLE_LAN_SPIKE')
              ? const LanSpikeScreen()
              : const FoundationScreen(),
    );
  }
}

class FoundationScreen extends StatelessWidget {
  const FoundationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tour Experience Studio')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('Choose your role',
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 8),
            const Text('Foundation preview — live sessions are not connected.'),
            const SizedBox(height: 24),
            for (final role in SessionRole.values)
              Card(
                child: ListTile(
                  leading: Icon(_roleIcon(role)),
                  title: Text(roleLabel(role)),
                  subtitle: Text(_roleDescription(role)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  IconData _roleIcon(SessionRole role) => switch (role) {
    SessionRole.director => Icons.mic_none_outlined,
    SessionRole.contributor => Icons.videocam_outlined,
    SessionRole.guest => Icons.headphones_outlined,
  };

  String _roleDescription(SessionRole role) => switch (role) {
    SessionRole.director => 'Direct narration, scenes and program sources.',
    SessionRole.contributor => 'Request permission to contribute a camera.',
    SessionRole.guest => 'Listen or watch approved tour content.',
  };
}
