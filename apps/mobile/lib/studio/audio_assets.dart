import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The user asserts rights covering the recording and its use in a group
/// program. These categories are declarations, not independent legal checks.
enum AssetRights { original, licensed, permission, publicDomain }

class WavInfo {
  const WavInfo({required this.dataOffset, required this.frames});
  final int dataOffset;
  final int frames;
  static const sampleRate = 48000;
  Duration get duration => Duration(microseconds: (frames * 1000000) ~/ sampleRate);
}

const maxAudioAssetBytes = 32 * 1024 * 1024;
const maxAudioLibraryBytes = 256 * 1024 * 1024;
const maxAudioLibraryEntries = 128;

class AudioLibraryFull implements Exception {
  const AudioLibraryFull();
}

class AudioLibraryEntry {
  const AudioLibraryEntry(this.id, this.metadata);
  final String id;
  // Null includes orphan/incomplete, damaged and inaccessible entries.
  final AudioAsset? metadata;
}


String _chunkName(Uint8List bytes, [int offset = 0]) =>
    String.fromCharCodes(bytes.skip(offset).take(4));

/// Strict first-deck profile: standard RIFF WAV, mono PCM16 at 48 kHz.
/// Other codecs/rates need an explicit decoder/resampler later. No import
/// silently converts, downloads, or claims rights to a recording.
Future<WavInfo> inspectWav(File file) async {
  final length = await file.length();
  if (length < 44 || length > maxAudioAssetBytes) {
    throw const FormatException('WAV file size is outside the supported range');
  }
  final input = await file.open();
  try {
    final header = await input.read(12);
    if (header.length != 12 || _chunkName(header) != 'RIFF' || _chunkName(header, 8) != 'WAVE') {
      throw const FormatException('Expected RIFF WAVE audio');
    }
    final riffSize = ByteData.sublistView(header).getUint32(4, Endian.little);
    if (riffSize + 8 != length) throw const FormatException('Invalid RIFF length');
    var offset = 12, chunks = 0;
    var formatSeen = false;
    WavInfo? info;
    while (offset + 8 <= length) {
      if (++chunks > 4096) throw const FormatException('Too many WAV chunks');
      await input.setPosition(offset);
      final chunk = await input.read(8);
      if (chunk.length != 8) throw const FormatException('Truncated chunk');
      final name = _chunkName(chunk);
      final size = ByteData.sublistView(chunk).getUint32(4, Endian.little);
      final start = offset + 8;
      final next = start + size + (size.isOdd ? 1 : 0);
      if (next > length) throw const FormatException('Invalid chunk length');
      if (name == 'fmt ') {
        if (formatSeen || size < 16) throw const FormatException('Invalid format chunk');
        final bytes = await input.read(16);
        if (bytes.length != 16) throw const FormatException('Truncated format');
        final fmt = ByteData.sublistView(bytes);
        if (fmt.getUint16(0, Endian.little) != 1 ||
            fmt.getUint16(2, Endian.little) != 1 ||
            fmt.getUint32(4, Endian.little) != WavInfo.sampleRate ||
            fmt.getUint32(8, Endian.little) != 96000 ||
            fmt.getUint16(12, Endian.little) != 2 ||
            fmt.getUint16(14, Endian.little) != 16) {
          throw const FormatException('Only mono 48 kHz PCM16 WAV is supported');
        }
        formatSeen = true;
      } else if (name == 'data') {
        if (info != null || size == 0 || size.isOdd) {
          throw const FormatException('Invalid PCM data chunk');
        }
        info = WavInfo(dataOffset: start, frames: size ~/ 2);
      }
      offset = next;
    }
    if (offset != length || !formatSeen || info == null) {
      throw const FormatException('Missing or malformed WAV chunks');
    }
    return info;
  } finally {
    await input.close();
  }
}

bool _safeId(String id) => RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
String _assetId() {
  final random = Random.secure();
  return List<String>.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String _validatedText(String value, String field, int max) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.length > max ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
    throw FormatException('Invalid $field');
  }
  return trimmed;
}

class AudioAsset {
  const AudioAsset._({
    required this.id, required this.title, required this.rights, required this.rightsReference,
    required this.sha256Hex, required this.byteLength, required this.wav,
    required this.importedUtc,
  });
  final String id;
  final String title;
  final AssetRights rights;
  final String rightsReference;
  final String sha256Hex;
  final int byteLength;
  final WavInfo wav;
  final DateTime importedUtc;

  Map<String, dynamic> toJson() => {
    'version': 1, 'id': id, 'title': title, 'rights': rights.name,
    'rightsReference': rightsReference, 'sha256': sha256Hex,
    'byteLength': byteLength, 'dataOffset': wav.dataOffset, 'frames': wav.frames,
    'importedUtc': importedUtc.toIso8601String(),
  };

  factory AudioAsset.fromJson(Map<String, dynamic> data) {
    if (data['version'] != 1 || data['id'] is! String || !_safeId(data['id'] as String) ||
        data['title'] is! String || data['rightsReference'] is! String ||
        data['sha256'] is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(data['sha256'] as String) ||
        data['byteLength'] is! int || data['dataOffset'] is! int || data['frames'] is! int ||
        data['importedUtc'] is! String) {
      throw const FormatException('Invalid asset manifest');
    }
    final size = data['byteLength'] as int;
    final offset = data['dataOffset'] as int;
    final frames = data['frames'] as int;
    if (size < 44 || size > maxAudioAssetBytes || offset < 12 || frames < 1 ||
        offset + frames * 2 > size) throw const FormatException('Invalid asset bounds');
    final rights = AssetRights.values.where((value) => value.name == data['rights']);
    if (rights.isEmpty) throw const FormatException('Unknown rights declaration');
    return AudioAsset._(
      id: data['id'] as String,
      title: _validatedText(data['title'] as String, 'title', 120),
      rights: rights.first,
      rightsReference: _validatedText(data['rightsReference'] as String, 'rights reference', 240),
      sha256Hex: data['sha256'] as String,
      byteLength: size, wav: WavInfo(dataOffset: offset, frames: frames),
      importedUtc: DateTime.parse(data['importedUtc'] as String).toUtc(),
    );
  }
}

class VerifiedAudioAsset {
  const VerifiedAudioAsset._(this.metadata, this.file);
  final AudioAsset metadata;
  final File file;
}

/// Caller supplies an app-private storage directory. No network access or
/// arbitrary manifest paths are supported. Import never deletes the original.
class AuthorizedAudioStore {
  AuthorizedAudioStore(this.root);
  final Directory root;
  static final Set<String> _activeRoots = {};
  static final _ownedName = RegExp(r'^([a-f0-9]{32})\.(wav|json)(?:\.part)?$');

  Future<void> _requireNotLink() async {
    if (await FileSystemEntity.type(root.path, followLinks: false) == FileSystemEntityType.link) {
      throw const FormatException('Audio library is not a regular directory');
    }
  }

  Future<T> _write<T>(Future<T> Function() operation) async {
    await _requireNotLink();
    await root.create(recursive: true);
    final canonical = await root.resolveSymbolicLinks();
    if (!_activeRoots.add(canonical)) throw StateError('Audio library is busy');
    RandomAccessFile? lock;
    try {
      final file = File('${root.path}${Platform.pathSeparator}.writer-lock');
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) {
        throw const FormatException('Invalid audio library lock');
      }
      lock = await file.open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      return await operation();
    } finally {
      try { await lock?.close(); } finally { _activeRoots.remove(canonical); }
    }
  }

  Future<void> _requireCapacity(int addition) async {
    var bytes = 0;
    final ids = <String>{};
    await for (final item in root.list(followLinks: false)) {
      final filename = item.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final match = _ownedName.firstMatch(filename);
      if (match == null) continue;
      ids.add(match.group(1)!);
      if (item is File) bytes += await item.length();
      // Include orphan/partial files; reserve the new manifest's full bound.
      if (ids.length >= maxAudioLibraryEntries || bytes + addition + 8192 > maxAudioLibraryBytes) {
        throw const AudioLibraryFull();
      }
    }
  }

  Future<void> _requireRegular(File file) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) {
      throw const FormatException('Asset file missing or not regular');
    }
  }

  Stream<List<int>> _boundedRead(File file, int limit) async* {
    await _requireNotLink();
    await _requireRegular(file);
    var size = 0;
    await for (final chunk in file.openRead()) {
      size += chunk.length;
      if (size > limit) throw const FormatException('Asset exceeds size limit');
      yield chunk;
    }
  }

  File _wav(String id) {
    if (!_safeId(id)) throw const FormatException('Invalid asset ID');
    return File('${root.path}${Platform.pathSeparator}$id.wav');
  }

  File _manifest(String id) {
    if (!_safeId(id)) throw const FormatException('Invalid asset ID');
    return File('${root.path}${Platform.pathSeparator}$id.json');
  }

  Future<String> _hash(File file) async => (await sha256.bind(_boundedRead(file, maxAudioAssetBytes)).first).toString();

  Future<AudioAsset> importWav({
    required File source,
    required String title,
    required AssetRights rights,
    required String rightsReference,
    required bool rightsConfirmed,
  }) async {
    if (!rightsConfirmed) throw StateError('Explicit rights confirmation is required');
    return importWavStream(source: source.openRead, declaredLength: await source.length(),
      title: title, rights: rights, rightsReference: rightsReference,
      rightsConfirmed: rightsConfirmed);
  }

  /// Native file-selector integration streams only the user-picked file.
  /// A lazy reader is invoked after explicit rights confirmation; length is
  /// bounded while writing as well as before opening.
  Future<AudioAsset> importWavStream({
    required Stream<List<int>> Function() source,
    required int declaredLength,
    required String title,
    required AssetRights rights,
    required String rightsReference,
    required bool rightsConfirmed,
  }) async {
    if (!rightsConfirmed) throw StateError('Explicit rights confirmation is required');
    final cleanTitle = _validatedText(title, 'title', 120);
    final reference = _validatedText(rightsReference, 'rights reference', 240);
    if (declaredLength < 44 || declaredLength > maxAudioAssetBytes) {
      throw const FormatException('Audio file size outside the supported range');
    }
    return _write(() async {
      await _requireCapacity(declaredLength);
      final id = _assetId();
      final target = _wav(id);
      final manifest = _manifest(id);
      final stage = File('${target.path}.part');
      final metadataStage = File('${manifest.path}.part');
      if (await target.exists() || await manifest.exists() || await stage.exists() ||
          await metadataStage.exists()) {
        throw StateError('Asset storage identity collision');
      }
      var completed = false;
      try {
        var count = 0;
        final output = await stage.open(mode: FileMode.write);
        try {
          await for (final chunk in source()) {
            count += chunk.length;
            if (count > declaredLength) throw const FormatException('Audio source exceeds declared length');
            await output.writeFrom(chunk);
          }
          await output.flush();
        } finally {
          await output.close();
        }
        if (count != declaredLength) throw const FormatException('Audio source length changed');
        final info = await inspectWav(stage);
        final asset = AudioAsset._(
          id: id, title: cleanTitle, rights: rights, rightsReference: reference,
          sha256Hex: await _hash(stage), byteLength: count, wav: info,
          importedUtc: DateTime.now().toUtc(),
        );
        await metadataStage.writeAsString(jsonEncode(asset.toJson()), flush: true);
        await stage.rename(target.path);
        await metadataStage.rename(manifest.path);
        completed = true;
        return asset;
      } finally {
        if (!completed) {
          for (final file in [stage, metadataStage, target, manifest]) {
            if (await file.exists()) await file.delete();
          }
        }
      }
    });
  }

  Future<AudioAsset> metadata(String id) async {
    final file = _manifest(id);
    final bytes = <int>[];
    await for (final chunk in _boundedRead(file, 8192)) { bytes.addAll(chunk); }
    if (bytes.isEmpty) throw const FormatException('Invalid manifest size');
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) throw const FormatException('Invalid asset manifest');
    final asset = AudioAsset.fromJson(data);
    if (asset.id != id) throw const FormatException('Asset identity mismatch');
    return asset;
  }

  Future<List<AudioAsset>> list() async {
    if (!await root.exists()) return const [];
    await _requireNotLink();
    final assets = <AudioAsset>[];
    await for (final item in root.list(followLinks: false)) {
      if (item is! File) continue;
      final filename = item.uri.pathSegments.last;
      if (!filename.endsWith('.json')) continue;
      final id = filename.substring(0, filename.length - 5);
      if (!_safeId(id)) continue;
      try {
        assets.add(await metadata(id));
      } on FormatException { /* Invalid records are not listed as playable. */ }
      on FileSystemException { /* Concurrent deletion or inaccessible record. */ }
    }
    assets.sort((a, b) => b.importedUtc.compareTo(a.importedUtc));
    return List<AudioAsset>.unmodifiable(assets);
  }

  /// Recheck integrity immediately before loading into a program deck.
  Future<VerifiedAudioAsset> verify(String id) async {
    final asset = await metadata(id);
    final file = _wav(id);
    await _requireRegular(file);
    if (await file.length() != asset.byteLength || await _hash(file) != asset.sha256Hex) {
      throw const FormatException('Audio asset integrity check failed');
    }
    final wav = await inspectWav(file);
    if (wav.frames != asset.wav.frames || wav.dataOffset != asset.wav.dataOffset) {
      throw const FormatException('Audio asset format mismatch');
    }
    return VerifiedAudioAsset._(asset, file);
  }

  /// Inventory includes incomplete imports and damaged manifests, so
  /// operators can remove them without reading or trusting their contents.
  Future<List<AudioLibraryEntry>> inventory() async {
    if (!await root.exists()) return const [];
    await _requireNotLink();
    final ids = <String>{};
    await for (final item in root.list(followLinks: false)) {
      final match = _ownedName.firstMatch(item.uri.pathSegments.where((s) => s.isNotEmpty).last);
      if (match != null) ids.add(match.group(1)!);
    }
    final entries = <AudioLibraryEntry>[];
    for (final id in ids.toList()..sort()) {
      AudioAsset? asset;
      try {
        final candidate = await metadata(id);
        final file = _wav(id);
        await _requireRegular(file);
        if (await file.length() == candidate.byteLength) asset = candidate;
      } on FormatException { /* Removable damaged record. */ }
      on FileSystemException { /* Removable missing record. */ }
      entries.add(AudioLibraryEntry(id, asset));
    }
    return List.unmodifiable(entries);
  }

  /// Explicit rights withdrawal/storage removal. Saved route references
  /// remain, but their cue verification must fail closed until edited.
  /// Never delete the original picked file, nor follow symbolic links.
  Future<void> remove(String id) async {
    final files = [_manifest(id), _wav(id), File('${_manifest(id).path}.part'), File('${_wav(id).path}.part')];
    await _write(() async {
      final entries = <FileSystemEntity>[];
      for (final file in files) {
        final type = await FileSystemEntity.type(file.path, followLinks: false);
        if (type == FileSystemEntityType.link) { entries.add(Link(file.path)); }
        else if (type == FileSystemEntityType.file) { entries.add(file); }
        else if (type != FileSystemEntityType.notFound) { throw const FormatException('Unexpected audio entry type'); }
      }
      for (final entry in entries) { await entry.delete(); }
    });
  }
}
