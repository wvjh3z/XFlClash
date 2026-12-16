import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'build_cache.dart';
import 'fingerprint.dart';
import 'options.dart';
import 'target.dart';
import 'util.dart';
import 'xboard_symbols.dart';

final _log = Logger('go_builder');

class GoBuilder {
  GoBuilder({
    required this.rootDir,
    required this.config,
    required this.cache,
    required this.notice,
    this.harnessInputs = const [],
  });

  final String rootDir;
  final BuildConfig config;
  final BuildCache cache;
  final BuildNotice notice;
  final List<String> harnessInputs;

  static const _mainPackage = './cmd/core';

  String get _corePath => p.join(rootDir, config.coreDir);
  String get _outputPath => p.join(rootDir, config.outputDir);

  Future<BuildExecution> build(Target target) async {
    final outDir = p.join(_outputPath, target.platformDir);
    ensureDir(outDir);

    final fileName = '${config.coreName}${target.executableExtension}';
    final outFile = p.join(outDir, fileName);

    final result = await cache.run(
      key: '${target.platformDir}-${target.goarch}-core',
      fingerprint: () => _calculateFingerprint(target),
      primaryOutput: outFile,
      notice: notice,
      verifyOutputContent: true,
      build: () async {
        final env = _buildEnvironment(target);
        _log.info('Building Go core: $target');

        // A failed build must not destroy the previous artifacts.
        final stagingDir = Directory(
          p.join(outDir, '.staging-${target.goarch}-$pid'),
        );
        final staged = p.join(stagingDir.path, fileName);
        try {
          await runCommandStream(
            'go',
            _buildArguments(target, outFile: staged),
            workingDirectory: _corePath,
            environment: env,
          );
          final symbols = await prepareGoSymbols(
            rootDir: rootDir,
            binary: staged,
            output: outFile,
            target: target,
          );
          replaceFile(staged, outFile);

          _log.info('Built: $outFile');
          return [outFile, ...symbols];
        } finally {
          if (stagingDir.existsSync()) {
            stagingDir.deleteSync(recursive: true);
          }
        }
      },
    );
    // buildPlatform writes the manifest after the helper. Only the outer hook
    // should watch it: a damaged manifest does not require recompiling Go.
    return result.withOutputsAsInputs(
      extraInputs: [
        ..._configDependencies(),
        if (target.hasHelper) p.join(outDir, coreManifestName),
      ],
    );
  }

  List<String> _configDependencies() {
    final path = p.join(rootDir, 'build_config.yaml');
    if (File(path).existsSync()) return [path];

    // hooks_runner marks a missing file as modified during every run. Watching
    // the whole root also picks up hook.log writes. A dangling file link has
    // a stable missing hash and starts hashing the YAML as soon as it appears.
    final dir = p.join(cache.cacheDir, 'optional');
    final link = Link(p.join(dir, 'build_config.yaml'));
    if (!link.existsSync()) {
      try {
        link.createSync(p.relative(path, from: dir), recursive: true);
      } on FileSystemException {
        // Another target may have created the shared watch concurrently.
        // Windows without symlink privileges and linkless filesystems must
        // still build. A missing direct dependency costs an outer recheck;
        // the inner content cache can still reuse the compiled outputs.
        if (!link.existsSync()) return [path];
      }
    }
    if (!p.equals(p.join(dir, link.targetSync()), p.absolute(path))) {
      throw FileSystemException('Unexpected build config link', link.path);
    }
    // Also invalidate if the watch itself is removed with the inner cache.
    return [link.path, '$dir${p.separator}'];
  }

  Map<String, String> _buildEnvironment(Target target) => {
    'GOOS': target.goos,
    'GOARCH': target.goarch,
    'CGO_ENABLED': '0',
    // Go's directory index can miss same-size, same-mtime build tag edits.
    // List and compile must agree on the active files. Keep the build cache.
    'GODEBUG': [
      if (Platform.environment['GODEBUG'] case final value?
          when value.isNotEmpty)
        value,
      'goindex=0',
    ].join(','),
  };

  // Package-level vars in mihomo copy constant.Version during init, so only the
  // linker can set it for every reader.
  static const _versionSymbol = 'github.com/metacubex/mihomo/constant.Version';

  String _ldflags(Target target) => [
    config.goLdflags,
    if (target.goos != 'windows') '-s=false -w=false',
    if (target.goos == 'linux') '-B gobuildid',
    if (config.coreVersion.isNotEmpty)
      '-X $_versionSymbol=${config.coreVersion}',
  ].join(' ');

  List<String> _buildArguments(Target target, {String? outFile}) => [
    'build',
    '-trimpath',
    '-ldflags=${_ldflags(target)}',
    '-tags=${config.tags}',
    if (outFile != null) ...['-o', outFile],
    _mainPackage,
  ];

  Future<Fingerprint> _calculateFingerprint(Target target) async {
    final env = _buildEnvironment(target);
    final builder = FingerprintBuilder(rootDir: rootDir)
      ..addValue('cache_schema', BuildCache.schemaVersion)
      ..addValue('kind', 'go-core')
      ..addValue('target', {'goos': target.goos, 'goarch': target.goarch})
      ..addValue('config', config.toFingerprintMap())
      ..addValue('environment', env)
      ..addValue('arguments', _buildArguments(target));

    final goEnvResult = runCommand(
      'go',
      [
        'env',
        '-json',
        'GOVERSION',
        'GOTOOLCHAIN',
        'GOFLAGS',
        'GOEXPERIMENT',
        'GOAMD64',
        'GOARM',
        'GO386',
        'GOMIPS',
        'GOMIPS64',
        'CGO_CFLAGS',
        'CGO_CPPFLAGS',
        'CGO_CXXFLAGS',
        'CGO_LDFLAGS',
        'GOWORK',
        'GOENV',
      ],
      workingDirectory: _corePath,
      environment: env,
    );
    final goEnv = jsonDecode((goEnvResult.stdout as String).trim());
    builder.addValue('go_env', goEnv);

    final (inputs, ignored) = _resolveGoInputs(env);
    // hooks_runner hashes only immediate child names for a directory URI.
    // Watch the active packages and their ancestors without walking the whole
    // checkout or watching unrelated directories such as the go.work parent.
    final core = p.normalize(p.absolute(_corePath));
    final directories = <String>{core};
    for (final input in inputs) {
      var dir = p.dirname(p.normalize(p.absolute(input)));
      while (p.isWithin(core, dir) && directories.add(dir)) {
        dir = p.dirname(dir);
      }
    }
    final goWork = (goEnv as Map<String, dynamic>)['GOWORK'];
    if (goWork is String && goWork.isNotEmpty && goWork != 'off') {
      inputs.add(goWork);
      final goWorkSum = p.join(p.dirname(goWork), 'go.work.sum');
      if (File(goWorkSum).existsSync()) inputs.add(goWorkSum);
    }
    inputs.addAll(harnessInputs);
    inputs.addAll(goSymbolInputs(rootDir, target));

    builder.addFiles(inputs);
    return Fingerprint(
      builder.finish(),
      inputs: [
        ...builder.inputs,
        // Editing a build constraint can activate an existing file without
        // changing directory entries. Recheck selection in the outer hook, but
        // keep excluded files out of the compiler fingerprint.
        ...ignored,
        for (final dir in directories) '$dir${p.separator}',
      ],
    );
  }

  (Set<String>, Set<String>) _resolveGoInputs(Map<String, String> environment) {
    const ignoredPrefix = 'ignored:';
    const template =
        r'''{{range .GoFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .CgoFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .CFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .CXXFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .MFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .HFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .FFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .SFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .SwigFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .SwigCXXFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .SysoFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{range .EmbedFiles}}{{$.Dir}}/{{.}}{{"\n"}}{{end}}{{with .Module}}{{if .GoMod}}{{.GoMod}}{{"\n"}}{{end}}{{end}}'''
        '{{range .IgnoredGoFiles}}$ignoredPrefix'
        r'{{$.Dir}}/{{.}}{{"\n"}}{{end}}'
        '{{range .IgnoredOtherFiles}}$ignoredPrefix'
        r'{{$.Dir}}/{{.}}{{"\n"}}{{end}}';
    final result = runCommand(
      'go',
      ['list', '-deps', '-tags=${config.tags}', '-f', template, _mainPackage],
      workingDirectory: _corePath,
      environment: environment,
    );
    final corePath = p.normalize(p.absolute(_corePath));
    final physicalCore = Directory(corePath).resolveSymbolicLinksSync();
    final inputs = <String>{};
    final ignored = <String>{};
    for (final line in (result.stdout as String).split('\n')) {
      final watchOnly = line.startsWith(ignoredPrefix);
      final value = (watchOnly ? line.substring(ignoredPrefix.length) : line)
          .trim();
      if (value.isEmpty) continue;
      var filePath = p.normalize(
        p.absolute(p.isAbsolute(value) ? value : p.join(_corePath, value)),
      );
      if (!p.isWithin(corePath, filePath)) {
        // Go may report the physical cwd (/private/var on macOS). Keep the
        // checkout spelling for the fingerprint and the outer directory watch.
        if (!p.isWithin(physicalCore, filePath)) continue;
        filePath = p.join(corePath, p.relative(filePath, from: physicalCore));
      }
      if (!File(filePath).existsSync()) continue;
      if (watchOnly) {
        ignored.add(filePath);
        continue;
      }
      inputs.add(filePath);
      if (p.basename(filePath) == 'go.mod') {
        final goSum = p.join(p.dirname(filePath), 'go.sum');
        if (File(goSum).existsSync()) inputs.add(goSum);
      }
    }

    for (final name in const ['go.mod', 'go.sum']) {
      final filePath = p.join(_corePath, name);
      if (File(filePath).existsSync()) inputs.add(filePath);
    }
    return (inputs, ignored);
  }
}
