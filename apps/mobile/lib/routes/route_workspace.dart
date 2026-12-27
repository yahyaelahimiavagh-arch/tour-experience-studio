import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../studio/audio_assets.dart';
import 'local_route_store.dart';

/// Same app-private persistent root for route revisions and authorized assets.
/// Native path provider requires final mobile runners; host tests inject roots.
class RouteWorkspace {
  RouteWorkspace(Directory root)
      : audio = AuthorizedAudioStore(Directory('${root.path}${Platform.pathSeparator}audio')),
        routesRoot = Directory('${root.path}${Platform.pathSeparator}routes') {
    routes = LocalRouteStore(root: routesRoot, audio: audio);
  }
  final AuthorizedAudioStore audio;
  final Directory routesRoot;
  late final LocalRouteStore routes;

  static Future<RouteWorkspace> open() async {
    final support = await getApplicationSupportDirectory();
    return RouteWorkspace(Directory('${support.path}${Platform.pathSeparator}tour-studio'));
  }
}
