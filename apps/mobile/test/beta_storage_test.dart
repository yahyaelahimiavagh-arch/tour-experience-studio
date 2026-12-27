import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/routes/demo_route.dart';
import 'package:tour_experience_studio/routes/local_route_store.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';
import 'package:tour_experience_studio/routes/route_workspace.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';
import 'audio_assets_test.dart' show wavFixture;

void main() {
  late Directory temp;
  late RouteWorkspace workspace;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tes-beta-');
    workspace = RouteWorkspace(Directory('${temp.path}/workspace'));
  });
  tearDown(() async { await temp.delete(recursive: true); });

  Future<AudioAsset> importSilence({AuthorizedAudioStore? store}) {
    final bytes = wavFixture();
    return (store ?? workspace.audio).importWavStream(source: () => Stream.value(bytes),
      declaredLength: bytes.length, title: 'Synthetic silence', rights: AssetRights.original,
      rightsReference: 'Synthetic fixture', rightsConfirmed: true);
  }

  test('explicit route erasure removes all revisions and stages, even damaged head; no unrelated deletion', () async {
    final first = await workspace.routes.save(syntheticDemoDraft());
    await workspace.routes.save(first.toDraft());
    final root = workspace.routesRoot.path;
    final head = File('$root/${first.id}.v000002.json');
    await head.writeAsString('damaged');
    final stage = File('$root/${first.id}.v000003.json.ab12.part');
    await stage.writeAsString('partial');
    final other = await workspace.routes.save(RouteDraft(id: 'other-route', baseVersion: 0,
      title: 'Other', stops: first.stops));
    final unrelated = File('$root/${first.id}-other.txt');
    await unrelated.writeAsString('unrelated');
    final asset = await importSilence();
    await expectLater(workspace.routes.deleteRoute(first.id, expectedVersion: 1),
      throwsA(isA<RouteRevisionConflict>()));
    expect(await head.exists(), true);
    await expectLater(workspace.routes.deleteRoute('../outside', expectedVersion: 2), throwsFormatException);
    await workspace.routes.deleteRoute(first.id, expectedVersion: 2);
    expect(await workspace.routes.versions(first.id), isEmpty);
    expect(await stage.exists(), false);
    expect(await unrelated.exists(), true);
    expect((await workspace.routes.catalog()).single.id, other.id);
    expect((await workspace.audio.verify(asset.id)).metadata.id, asset.id);
    await expectLater(workspace.routes.save(first.toDraft()), throwsA(isA<RouteRevisionConflict>()));
  });

  test('route erasure unlinks a symbolic link rather than deleting target', () async {
    final route = await workspace.routes.save(syntheticDemoDraft());
    final target = File('${temp.path}/outside.txt');
    await target.writeAsString('keep');
    final head = File('${workspace.routesRoot.path}/${route.id}.v000001.json');
    await head.delete();
    await Link(head.path).create(target.path);
    expect((await workspace.routes.catalog()).single.damaged, true);
    await workspace.routes.deleteRoute(route.id, expectedVersion: 1);
    expect(await target.readAsString(), 'keep');
    expect(await FileSystemEntity.type(head.path, followLinks: false), FileSystemEntityType.notFound);
  });

  test('route library quota rejects a new revision before writing', () async {
    final first = await workspace.routes.save(syntheticDemoDraft());
    final stage = File('${workspace.routesRoot.path}/${first.id}.v000002.json.ab12.part');
    final handle = await stage.open(mode: FileMode.write);
    await handle.truncate(maxRouteLibraryBytes);
    await handle.close();
    await expectLater(workspace.routes.save(first.toDraft()), throwsA(isA<RouteLibraryFull>()));
    expect(await workspace.routes.versions(first.id), [1]);
    await workspace.routes.deleteRoute(first.id, expectedVersion: 1);
    expect(await stage.exists(), false);
  });

  test('rights withdrawal removes local copy and record; existing route cue fails closed', () async {
    final asset = await importSilence();
    final stop = PreparedStop(id: 's', title: 'Scene', latitude: 0, longitude: 0,
      soundtrack: RouteSoundtrack.fromAsset(asset));
    final route = await workspace.routes.save(RouteDraft(id: 'r', baseVersion: 0, title: 'Tour', stops: [stop]));
    final partial = File('${workspace.audio.root.path}/${asset.id}.wav.part');
    await partial.writeAsString('partial');
    await workspace.audio.remove(asset.id);
    expect(await workspace.audio.inventory(), isEmpty);
    expect(await partial.exists(), false);
    expect((await workspace.routes.load(route.id, route.version)).stops.single.soundtrack?.assetId, asset.id);
    await expectLater(workspace.routes.verifyAssets(route), throwsA(isA<RouteAssetUnavailable>()));
  });

  test('audio inventory exposes damaged and orphan copies for removal, not playback', () async {
    final asset = await importSilence();
    final root = workspace.audio.root.path;
    final orphanId = 'a' * 32;
    final orphan = File('$root/$orphanId.wav.part');
    await orphan.writeAsString('non-audio');
    final manifest = File('$root/${asset.id}.json');
    await manifest.writeAsString('damaged');
    final entries = await workspace.audio.inventory();
    expect(entries.map((entry) => entry.id), unorderedEquals([orphanId, asset.id]));
    expect(entries.map((entry) => entry.metadata), everyElement(isNull));
    expect(await workspace.audio.list(), isEmpty);
    await workspace.audio.remove(orphanId);
    await workspace.audio.remove(asset.id);
    expect(await workspace.audio.inventory(), isEmpty);
  });

  test('audio integrity and removal never follow manifest or waveform symlink', () async {
    final asset = await importSilence();
    final outside = File('${temp.path}/outside.wav');
    await outside.writeAsBytes(wavFixture());
    final wave = File('${workspace.audio.root.path}/${asset.id}.wav');
    await wave.delete();
    await Link(wave.path).create(outside.path);
    await expectLater(workspace.audio.verify(asset.id), throwsFormatException);
    expect((await workspace.audio.inventory()).single.metadata, isNull);
    await workspace.audio.remove(asset.id);
    expect(await outside.exists(), true);
    expect(await FileSystemEntity.type(wave.path, followLinks: false), FileSystemEntityType.notFound);
  });

  test('audio storage quota includes interrupted writes and rejects before reading source', () async {
    await workspace.audio.root.create(recursive: true);
    final partial = File('${workspace.audio.root.path}/${'b' * 32}.wav.part');
    final handle = await partial.open(mode: FileMode.write);
    await handle.truncate(maxAudioLibraryBytes);
    await handle.close();
    var reads = 0;
    final bytes = wavFixture();
    await expectLater(workspace.audio.importWavStream(source: () {
      reads++; return Stream.value(bytes);
    }, declaredLength: bytes.length, title: 'Fixture', rights: AssetRights.original,
      rightsReference: 'Test', rightsConfirmed: true), throwsA(isA<AudioLibraryFull>()));
    expect(reads, 0);
    await workspace.audio.remove('b' * 32);
    expect((await importSilence()).byteLength, bytes.length);
  });

  test('audio concurrent mutation refuses second writer while import in flight', () async {
    final opened = Completer<void>(), finish = Completer<List<int>>();
    final bytes = wavFixture();
    final pending = workspace.audio.importWavStream(source: () {
      opened.complete(); return Stream.fromFuture(finish.future);
    }, declaredLength: bytes.length, title: 'Fixture', rights: AssetRights.original,
      rightsReference: 'Test', rightsConfirmed: true);
    await opened.future;
    try {
      final reopened = AuthorizedAudioStore(workspace.audio.root);
      await expectLater(importSilence(store: reopened), throwsStateError);
      await expectLater(reopened.remove('a' * 32), throwsStateError);
    } finally { finish.complete(bytes); await pending; }
    expect((await workspace.audio.inventory()).length, 1);
  });
}
