import 'dart:convert';
import 'dart:io';
import '../studio/audio_assets.dart';
import 'route_manifest.dart';

const maxSavedRouteRevisions = 256;
const maxRouteLibraryBytes = 32 * 1024 * 1024;

class RouteLibraryFull implements Exception {
  const RouteLibraryFull();
}

class RouteRevisionConflict implements Exception {
  const RouteRevisionConflict();
}
class RouteAssetUnavailable implements Exception {
  const RouteAssetUnavailable(this.stopId);
  final String stopId;
}
class RouteCatalogEntry {
  const RouteCatalogEntry({required this.id, required this.version, this.manifest});
  final String id;
  final int version;
  final RouteManifest? manifest;
  bool get damaged => manifest == null;
}

/// Store immutable revisions in an app-private directory. One writer service
/// on the app isolate; an isolate-local canonical-root guard protects multiple instances; an exclusive file lock also coordinates separate processes.
/// No network requests, location history, implicit deletion or arbitrary paths.
class LocalRouteStore {
  LocalRouteStore({required this.root, required this.audio});
  final Directory root;
  final AuthorizedAudioStore audio;
  bool _saving = false;
  static final Set<String> _activeRoots = <String>{};
  final _revisionName = RegExp(r'^([a-z0-9][a-z0-9_-]{0,63})\.v([0-9]{6})\.json$');

  String _name(String id, int version) {
    if (!validRouteId(id) || version < 1 || version > maxRouteRevision) {
      throw const FormatException('Invalid route revision');
    }
    return '$id.v${version.toString().padLeft(6, '0')}.json';
  }
  File _file(String id, int version) => File('${root.path}${Platform.pathSeparator}${_name(id, version)}');

  Future<Map<String, List<int>>> _index() async {
    final index = <String, List<int>>{};
    if (!await root.exists()) return index;
    await _requireNotLink();
    await for (final entry in root.list(followLinks: false)) {
      final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final match = _revisionName.firstMatch(name);
      if (match == null) continue;
      final version = int.parse(match.group(2)!);
      if (version < 1 || version > maxRouteRevision) continue;
      (index[match.group(1)!] ??= []).add(version);
    }
    for (final versions in index.values) { versions.sort((a, b) => b.compareTo(a)); }
    return index;
  }

  Future<List<int>> versions(String id) async {
    if (!validRouteId(id)) throw const FormatException('Invalid route ID');
    return List<int>.unmodifiable((await _index())[id] ?? <int>[]);
  }

  Future<void> _requireNotLink() async {
    if (await FileSystemEntity.type(root.path, followLinks: false) == FileSystemEntityType.link) {
      throw const FormatException('Route library is not a regular directory');
    }
  }

  Future<RouteManifest> load(String id, int version) async {
    await _requireNotLink();
    final file = _file(id, version);
    if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) {
      throw const FormatException('Route revision missing or not a regular file');
    }
    final length = await file.length();
    if (length < 1 || length > maxRouteBytes) throw const FormatException('Invalid route size');
    // Bound the read even if a file changes after length inspection.
    final bytes = <int>[];
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > maxRouteBytes) throw const FormatException('Route too large');
      bytes.addAll(chunk);
    }
    final raw = jsonDecode(utf8.decode(bytes));
    if (raw is! Map<String, dynamic>) throw const FormatException('Invalid route JSON');
    final manifest = RouteManifest.fromJson(raw);
    if (manifest.id != id || manifest.version != version) throw const FormatException('Route identity mismatch');
    return manifest;
  }

  /// Explicitly report damaged head revisions instead of silently loading old
  /// versions. Old versions are still accessible by exact revision.
  Future<List<RouteCatalogEntry>> catalog() async {
    final result = <RouteCatalogEntry>[];
    final index = await _index();
    final ids = index.keys.toList()..sort();
    for (final id in ids) {
      final latest = index[id]!.first;
      RouteManifest? route;
      try { route = await load(id, latest); }
      on FormatException { /* Report damaged entry. */ }
      on FileSystemException { /* Report inaccessible entry. */ }
      result.add(RouteCatalogEntry(id: id, version: latest, manifest: route));
    }
    return List.unmodifiable(result);
  }

  /// Validate every exact soundtrack reference before storing a new revision.
  /// Verify again at actual cue time (a local file may change after save).
  Future<void> verifyAssets(RouteManifest manifest) async {
    final verified = <String, String>{};
    for (final stop in manifest.stops) {
      final ref = stop.soundtrack;
      if (ref == null) continue;
      try {
        final actual = verified[ref.assetId] ??
            (await audio.verify(ref.assetId)).metadata.sha256Hex;
        if (actual != ref.sha256Hex) throw const FormatException('Soundtrack hash mismatch');
        verified[ref.assetId] = actual;
      } on FormatException {
        throw RouteAssetUnavailable(stop.id);
      } on FileSystemException {
        throw RouteAssetUnavailable(stop.id);
      }
    }
  }

  Future<T> _write<T>(Future<T> Function() operation) async {
    if (_saving) throw const RouteRevisionConflict();
    _saving = true;
    RandomAccessFile? lock;
    String? acquiredRoot;
    try {
      await _requireNotLink();
      await root.create(recursive: true);
      final canonicalRoot = await root.resolveSymbolicLinks();
      if (!_activeRoots.add(canonicalRoot)) throw const RouteRevisionConflict();
      acquiredRoot = canonicalRoot;
      final lockFile = File('${root.path}${Platform.pathSeparator}.writer-lock');
      final type = await FileSystemEntity.type(lockFile.path, followLinks: false);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) {
        throw const FormatException('Invalid route library lock');
      }
      lock = await lockFile.open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      return await operation();
    } finally {
      try { await lock?.close(); } finally {
        if (acquiredRoot != null) _activeRoots.remove(acquiredRoot);
        _saving = false;
      }
    }
  }

  Future<void> _requireCapacity(int addition) async {
    var count = 0, bytes = 0;
    final stageName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}\.v[0-9]{6}\.json\.[a-z0-9_-]{1,64}\.part$');
    await for (final item in root.list(followLinks: false)) {
      final name = item.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (!_revisionName.hasMatch(name) && !stageName.hasMatch(name)) continue;
      count++;
      if (item is File) bytes += await item.length();
      if (count >= maxSavedRouteRevisions || bytes + addition > maxRouteLibraryBytes) {
        throw const RouteLibraryFull();
      }
    }
  }

  Future<RouteManifest> save(RouteDraft draft) async {
    final candidate = RouteManifest(id: draft.id, version: draft.baseVersion + 1,
      title: draft.title, stops: draft.stops);
    final bytes = utf8.encode(jsonEncode(candidate.toJson()));
    if (bytes.length > maxRouteBytes) throw const FormatException('Route too large');
    return _write(() async {
      File? stage;
      try {
        final existing = await versions(draft.id);
        if ((existing.isEmpty ? 0 : existing.first) != draft.baseVersion) {
          throw const RouteRevisionConflict();
        }
        if (existing.isNotEmpty) await load(draft.id, existing.first);
        await _requireCapacity(bytes.length);
        await verifyAssets(candidate);
        final target = _file(candidate.id, candidate.version);
        if (await FileSystemEntity.type(target.path, followLinks: false) != FileSystemEntityType.notFound) {
          throw const RouteRevisionConflict();
        }
        stage = File('${target.path}.${newRouteId()}.part');
        await stage.create(exclusive: true);
        await stage.writeAsBytes(bytes, flush: true);
        await stage.rename(target.path);
        stage = null;
        return candidate;
      } finally {
        if (stage != null && await stage.exists()) await stage.delete();
      }
    });
  }

  /// Owner-requested erasure of all revisions (including a damaged head),
  /// not a rollback. Recheck the exact head under the same writer lock.
  /// Remove only owned route files/stages, never linked targets or audio.
  /// An I/O failure may leave a partial deletion; callers must reload/retry.
  Future<void> deleteRoute(String id, {required int expectedVersion}) async {
    _name(id, expectedVersion);
    await _write(() async {
      final existing = await versions(id);
      if (existing.isEmpty || existing.first != expectedVersion) {
        throw const RouteRevisionConflict();
      }
      final prefix = RegExp('^' + RegExp.escape(id) + r'\.v[0-9]{6}\.json(?:\.[a-z0-9_-]{1,64}\.part)?$');
      final entries = <FileSystemEntity>[];
      await for (final item in root.list(followLinks: false)) {
        final name = item.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (!prefix.hasMatch(name)) continue;
        if (item is! File && item is! Link) throw const FormatException('Unexpected route entry type');
        entries.add(item);
      }
      // Validate the set before deleting any file. Do not traverse links.
      for (final item in entries) {
        await item.delete();
      }
    });
  }
}
