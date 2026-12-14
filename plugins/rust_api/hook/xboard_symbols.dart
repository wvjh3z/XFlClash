/// Record the actual Native Assets output, including Windows short-temp paths.
/// Companions are private build inputs, never additional app assets.
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';
import 'package:path/path.dart' as p;

/// Link-time identifiers must survive AGP stripping and match private DWARF.
Map<String, String> xboardRustSymbolEnvironment(OS target, {Map<String, String> remapped = const {}}) {
  final env = Map.of(remapped);
  if (target == OS.macOS) env['CARGO_PROFILE_RELEASE_SPLIT_DEBUGINFO'] = 'packed';
  if (target == OS.android) {
    // Cargo uses only one rustflags source; add the build ID to the one
    // carrying the path remaps, even when the checkout contains spaces.
    final key = env.keys.firstWhere((key) => key.endsWith('_RUSTFLAGS'), orElse: () => 'RUSTFLAGS');
    final previous = env[key];
    final separator = key == 'CARGO_ENCODED_RUSTFLAGS' ? '\x1f' : ' ';
    env[key] = [if (previous != null && previous.isNotEmpty) previous, '-Clink-arg=-Wl,--build-id=sha1'].join(separator);
  }
  return env;
}

Future<bool> _sameFile(File left, File right) async {
  final a = await left.open();
  RandomAccessFile? b;
  try {
    b = await right.open();
    if (await a.length() != await b.length()) return false;
    while (true) {
      final first = await a.read(64 * 1024);
      final second = await b.read(64 * 1024);
      if (first.length != second.length) return false;
      if (first.isEmpty) return true;
      for (var i = 0; i < first.length; i++) {
        if (first[i] != second[i]) return false;
      }
    }
  } finally {
    await a.close();
    await b?.close();
  }
}

Stream<(String, FileSystemEntity)> _entries(Directory directory) async* {
  final prefix = directory.path.replaceFirst(RegExp(r'[/\\]+$'), '');
  await for (final entry in directory.list(
    recursive: true,
    followLinks: false,
  )) {
    yield (entry.path.substring(prefix.length + 1), entry);
  }
}

Future<Map<String, FileSystemEntity>> _inventory(Directory directory) async => {
  await for (final (relative, entry) in _entries(directory)) relative: entry,
};

Future<bool> _sameCapture(
  Map<String, FileSystemEntity> expected,
  Directory destination,
) async {
  if (FileSystemEntity.typeSync(destination.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    return false;
  }
  final actual = await _inventory(destination);
  if (expected.length != actual.length) return false;
  for (final key in expected.keys) {
    final source = expected[key];
    final current = actual[key];
    if (source is Directory && current is Directory) continue;
    if (source is! File ||
        current is! File ||
        !await _sameFile(source, current)) {
      return false;
    }
  }
  return true;
}

Future<void> captureXboardNativeSymbols(
  BuildInput input,
  BuildOutputBuilder output,
) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final platform = code.targetOS.name;
  if (!const {'android', 'linux', 'windows', 'macos'}.contains(platform)) {
    return;
  }
  final assets = output
      .build()
      .assets
      .code
      .where((asset) => asset.file != null)
      .toList();
  if (assets.length != 1) {
    throw StateError('Rust symbol capture requires exactly one native asset');
  }
  final binary = File.fromUri(assets.single.file!);
  if (!await binary.exists() || await binary.length() == 0) {
    throw StateError('Native Assets Rust output is missing');
  }
  final name = binary.uri.pathSegments.last;
  final root = input.packageRoot.resolve('../../');
  final destination = Directory.fromUri(
    root.resolve(
      'build/sentry-hook-inputs/$platform/${code.targetArchitecture.name}/',
    ),
  );
  await destination.parent.create(recursive: true);
  final staged = await destination.parent.createTemp('.rust-symbols-');
  try {
    await binary.copy('${staged.path}/$name');
    final companions = <String>[];
    if (platform == 'windows') {
      final pdb = File.fromUri(binary.uri.resolve('rust_api.pdb'));
      if (!await pdb.exists()) {
        throw StateError('Native Assets Rust PDB is missing');
      }
      await pdb.copy('${staged.path}/rust_api.pdb');
      companions.add('rust_api.pdb');
    }
    if (platform == 'macos') {
      final dsym = Directory('${binary.path}.dSYM');
      if (!await dsym.exists()) {
        throw StateError('Native Assets Rust dSYM is missing');
      }
      final copied = Directory('${staged.path}/$name.dSYM');
      await copied.create();
      await for (final (relative, entry) in _entries(dsym)) {
        final path = '${copied.path}/$relative';
        if (entry is Directory) {
          await Directory(path).create(recursive: true);
        } else if (entry is File) {
          await File(path).parent.create(recursive: true);
          await entry.copy(path);
        } else {
          throw StateError('Unexpected link inside Rust debug companion');
        }
      }
      companions.add('$name.dSYM');
    }
    await File('${staged.path}/manifest.json').writeAsString(
      jsonEncode({
        'schema_version': 1,
        'platform': platform,
        'architecture': code.targetArchitecture.name,
        'binary': name,
        'companions': companions,
      }),
    );
    // Both an exact match and a directory rename publish this same file set.
    final inventory = await _inventory(staged);
    // A newly generated dependency may need one conservative hook recheck.
    // Keep identical captures untouched so that recheck can settle; rewriting
    // their mtimes on every run otherwise invalidates the cache forever.
    if (!await _sameCapture(inventory, destination)) {
      if (await destination.exists()) await destination.delete(recursive: true);
      await staged.rename(destination.path);
    }
    output.dependencies.add(destination.uri);
    // Each directory hashes only immediate names. Track every level for new
    // entries, and files for edits. Never publish the staging directory URI.
    for (final entry in inventory.entries) {
      final path = p.join(destination.path, entry.key);
      output.dependencies.add(
        entry.value is Directory ? Directory(path).uri : File(path).uri,
      );
    }
  } finally {
    if (await staged.exists()) await staged.delete(recursive: true);
  }
}
