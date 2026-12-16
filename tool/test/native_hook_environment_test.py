"""Real Flutter hook filtering/cache hashing + native child process controls.

Only compiles a tiny fake rustup executable; never compiles a client/core or
uploads symbols. Target files are fixtures, not real PDB/DWARF verification.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import tomllib
import time
from urllib.parse import urlparse
from urllib.request import url2pathname

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tool'))
from prepare_native_build import resolve_rustup
from release_pipeline import require_native_content_checks

PINS = json.loads((ROOT/'tool/native_toolchain.json').read_text(encoding='utf-8'))
GO_EXTRACTOR_MODULES = ('prepare_sentry_macos_symbols.py', 'sentry_macho.py',
                        'owned_process_cleanup.py', 'sentry_macos_inventory.py')


def invoke(argv, **kwargs):
    return subprocess.run([str(x) for x in argv], capture_output=True, text=True,
                          encoding='utf-8', errors='replace', timeout=120, **kwargs)


class HookBoundaryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix='native-hook-中文-')
        cls.addClassCleanup(cls.temporary.cleanup)
        cls.base = Path(cls.temporary.name)
        flutter = Path(os.environ['FLUTTER_ROOT'])
        cls.dart = flutter/('bin/cache/dart-sdk/bin/dart.exe' if os.name == 'nt' else 'bin/cache/dart-sdk/bin/dart')
        cls.tools_graph = flutter/'packages/flutter_tools/.dart_tool/package_config.json'
        cls.app_graph = ROOT/'.dart_tool/package_config.json'
        if not all(path.is_file() for path in (cls.dart, cls.tools_graph, cls.app_graph)):
            raise RuntimeError('Prepare the formal Flutter/client pub graph before hook checks')
        cls.probe_source = cls.base/'hook_probe.dart'
        shutil.copyfile(ROOT/'tool/test/fixtures/native_hook_probe.dart.fixture', cls.probe_source)
        # Match the runner's compile-once/execute-many model. These are only
        # Dart test harness kernels, with no application native-hook dispatch.
        cls.fixture_kernel=cls.base/'symbol-cache.dill'
        probe_kernel=cls.base/'hook-probe.dill'
        for graph,source,output in ((cls.tools_graph,cls.probe_source,probe_kernel),
                                    (cls.app_graph,ROOT/'tool/test/native_symbol_cache_fixture.dart',cls.fixture_kernel)):
            result=invoke([cls.dart,'--packages='+str(graph),'--snapshot-kind=kernel','--snapshot='+str(output),source],cwd=cls.base)
            if result.returncode:raise RuntimeError(result.stdout+result.stderr)
        cls.probe_source=probe_kernel
        cls.fake_bin = cls.base/'bin';cls.fake_bin.mkdir()
        cls.fake = cls.fake_bin/('rustup.exe' if os.name == 'nt' else 'rustup')
        # Standalone source, outside the application pub graph: no native hooks.
        source = cls.base/'fake.dart';shutil.copyfile(ROOT/'tool/test/fake_rustup.dart', source)
        result = invoke([cls.dart, 'compile', 'exe', source, '-o', cls.fake], cwd=cls.base)
        if result.returncode: raise RuntimeError(result.stdout + result.stderr)
        for name in ('go','strip','xcrun','python3'):
            shutil.copyfile(cls.fake,cls.fake_bin/(name+('.exe' if os.name=='nt' else '')))
            (cls.fake_bin/(name+('.exe' if os.name=='nt' else ''))).chmod(0o755)

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='case-', dir=self.base)
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root/'tool').mkdir()
        shutil.copyfile(ROOT/'tool/native_toolchain.json', self.root/'tool/native_toolchain.json')
        crate = self.root/'services/helper';crate.mkdir(parents=True)
        (crate/'Cargo.toml').write_text('[package]\nname="helper"\nversion="0.0.1"\n', encoding='utf-8')
        self.control = self.fake_bin/'control.json'
        self.configure()
        environment = {key: value for key, value in os.environ.items() if key.upper() in {
            'PATH','HOME','APPDATA','LOCALAPPDATA','USERPROFILE','SYSTEMROOT','SYSTEMDRIVE','WINDIR','TEMP','TMP','TMPDIR','PATHEXT'}}
        environment['RUSTUP_TOOLCHAIN']='invalid-parent-selection'
        for name in ('CARGO_HOME','RUSTUP_HOME'):
            if name in os.environ: environment[name]=os.environ[name]
        environment['PATH'] = str(self.fake_bin)+os.pathsep+environment.get('PATH','')
        self.env_input=self.root/'env.json';self.env_output=self.root/'filtered.json'
        self.env_input.write_text(json.dumps(environment),encoding='utf-8')
        self.probe('filter', self.env_input, self.env_output)
        self.environment=json.loads(self.env_output.read_text(encoding='utf-8'))

    def configure(self, **values):
        self.control.write_text(json.dumps(dict(pin=PINS['rust'], go_pin=PINS['go'], **values)),encoding='utf-8')

    def probe(self, *args):
        if args[0] in ('record', 'check'):
            mode, deps, key = args
            package = 'setup' if key.stem.startswith('go-') else 'rust_api'
            cache = self.root / '.dart_tool/hooks_runner' / package / key.stem
            cache.mkdir(parents=True, exist_ok=True)
            record = cache / 'dependencies.dependencies_hash_file.json'
            if mode == 'check':
                require_native_content_checks(self.root)
            args = (mode, deps, record)
        result=invoke([self.dart, '--packages='+str(self.tools_graph), self.probe_source, *args])
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        return json.loads(result.stdout) if result.stdout.strip() else None

    def fixture(self, mode, platform, arch='amd64', succeeds=True):
        result=invoke([self.dart, '--packages='+str(self.app_graph), self.fixture_kernel, mode, self.root, platform, arch],env=self.environment)
        if succeeds:
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            return json.loads((self.root/'go-result.json').read_text(encoding='utf-8') if mode=='go' else result.stdout)
        self.assertNotEqual(result.returncode,0)
        return result

    def test_real_filter_and_fixed_child_command_reject_wrong_versions(self):
        self.assertEqual(self.environment['RUSTUP_TOOLCHAIN'], 'invalid-parent-selection')
        old=invoke([self.fake,'--version'],env=self.environment)
        self.assertEqual(old.returncode,91,'negative control must reject the old unpinned invocation')
        self.assertTrue(self.fixture('helper','windows')['rebuilt'])
        self.configure(wrongVersion=True)
        result=self.fixture('helper','windows',succeeds=False)
        self.assertIn('differs from the fixed version',result.stderr)

    def test_real_rustup_runs_fixed_toolchain_after_actual_filtering(self):
        environment = dict(self.environment)
        # Do not use this developer machine's wrapper or the fake executable.
        environment['PATH'] = os.pathsep.join(part for part in environment.get('PATH','').split(os.pathsep)
                                             if part != str(self.fake_bin) and 'native-launchers' not in part)
        rustup = resolve_rustup(environment)
        good=invoke([rustup,'run',PINS['rust'],'rustc','--version'],cwd=self.root,env=environment)
        self.assertEqual(good.returncode,0,good.stderr)
        self.assertTrue(good.stdout.startswith('rustc '+PINS['rust']+' '),good.stdout)
        bad=invoke([rustup,'run','xflclash-uninstalled-control','rustc','--version'],cwd=self.root,env=environment)
        self.assertNotEqual(bad.returncode,0,'Missing fixed toolchain must not fall back to default')

    def test_actual_rust_manifest_validator_accepts_targets_and_rejects_omission(self):
        folder=self.root/'manifest';folder.mkdir()
        shutil.copyfile(ROOT/'plugins/rust_api/rust/Cargo.toml',folder/'Cargo.toml')
        path=folder/'rust-toolchain.toml'
        source=(ROOT/'plugins/rust_api/rust/rust-toolchain.toml').read_text(encoding='utf-8')
        path.write_text(source,encoding='utf-8')
        targets=tomllib.loads(source)['toolchain']['targets']
        self.assertGreaterEqual(len(targets),8)
        for target in targets:
            self.assertEqual(self.fixture('manifest',target)['toolchain'],PINS['rust'])
        path.write_text('[toolchain]\nchannel="'+PINS['rust']+'"\nprofile="minimal"\n',encoding='utf-8')
        missing=self.fixture('manifest',targets[0],succeeds=False)
        self.assertIn('toolchain.targets',missing.stderr)
        path.write_text(source,encoding='utf-8')
        self.fixture('manifest','unsupported-target-control',succeeds=False)

    def test_helper_cache_recovers_private_outputs_and_contents(self):
        for platform in ('windows','linux'):
            with self.subTest(platform=platform):
                first=self.fixture('helper',platform)
                self.assertTrue(first['rebuilt'])
                hit=self.fixture('helper',platform)
                self.assertFalse(hit['rebuilt'])
                files=[Path(p) for p in first['outputs']]
                expected={p.as_uri() for p in files}
                expected.add((self.root/'services/helper/Cargo.toml').as_uri())
                for result in (first,hit):
                    self.assertEqual(result['outputs'],first['outputs'])
                    self.assertLessEqual(expected,set(result['dependencies']))
                    self.assertEqual(len(result['dependencies']),len(set(result['dependencies'])))
                private=next(p for p in files if p.suffix=='.pdb') if platform=='windows' else next(p for p in files if 'target' in p.parts)
                private.unlink()
                self.assertTrue(self.fixture('helper',platform)['rebuilt'])
                self.assertTrue(private.exists())
                stat=private.stat();payload=private.read_bytes()
                private.write_bytes(b'X'*len(payload));os.utime(private,ns=(stat.st_atime_ns,stat.st_mtime_ns))
                self.assertTrue(self.fixture('helper',platform)['rebuilt'])
                self.assertEqual(private.read_bytes(),payload)
                shutil.rmtree(self.root/'services/helper/target')
                self.assertTrue(self.fixture('helper',platform)['rebuilt'])
                self.assertTrue(self.fixture('helper',platform,'arm64')['rebuilt'])
                # Shared platform runtime is replaced on an architecture switch;
                # the previous architecture must rebuild before reuse.
                self.assertTrue(self.fixture('helper',platform)['rebuilt'])
                self.assertFalse(self.fixture('helper',platform)['rebuilt'])

    def test_helper_failure_cannot_publish_missing_pdb_or_replace_old_runtime(self):
        first=self.fixture('helper','windows')
        runtime=Path(first['outputs'][0]);before=runtime.read_bytes()
        pdb=next(Path(p) for p in first['outputs'] if p.endswith('.pdb'));pdb.unlink()
        self.configure(failBuild=True)
        self.fixture('helper','windows',succeeds=False)
        self.assertEqual(runtime.read_bytes(),before)
        self.configure(omitPdb=True)
        self.fixture('helper','windows',succeeds=False)
        self.configure()
        self.assertTrue(self.fixture('helper','windows')['rebuilt'])

    def record_go(self, platform, deps, hashes):
        started = time.time_ns() // 1000
        data = self.fixture('go', platform)
        files = {Path(p).as_uri() for p in data['outputs']}
        self.assertLessEqual(files, set(data['dependencies']))
        self.assertIn((self.root/'core/cmd/core/main.go').as_uri(), data['dependencies'])
        data['started_us'] = started
        deps.write_text(json.dumps(data), encoding='utf-8')
        self.probe('record', deps, hashes)
        return data

    @unittest.skipUnless(os.name == 'posix', 'POSIX checkout alias')
    def test_go_dependencies_follow_checkout_alias(self):
        # macOS temp directories can be reached as both /var and /private/var.
        # Keep the hook on the alias while the Go process uses its physical cwd.
        real = self.root.resolve()
        self.root = self.base/'checkout alias'
        self.root.symlink_to(real, target_is_directory=True)
        (self.root/'build_config.yaml').write_bytes(b'tags: ""\n')
        deps, hashes = self.root/'go-deps.json', self.root/'go-hashes.json'
        self.assertTrue(self.record_go('linux', deps, hashes)['rebuilt'])
        self.assertFalse(self.record_go('linux', deps, hashes)['rebuilt'])
        (real/'core/cmd/core/main.go').write_bytes(b'package main\nfunc main() { println(1) }\n')
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        self.assertTrue(self.record_go('linux', deps, hashes)['rebuilt'])
        self.assertFalse(self.record_go('linux', deps, hashes)['rebuilt'])

    def test_setup_tracks_source_additions_and_settles(self):
        # Exercise the production dependency report and Flutter's real, shallow
        # directory hashing. Keep config present even on linkless Windows hosts.
        (self.root/'build_config.yaml').write_bytes(b'tags: ""\n')
        package = self.root/'core/cmd/core'
        helper = self.root/'services/helper'
        src = helper/'src'
        src.mkdir()
        (src/'main.rs').write_bytes(b'fn main() {}\n')
        deps, hashes = self.root/'go-deps.json', self.root/'go-hashes.json'

        def settle(rebuilt):
            self.assertEqual(self.record_go('linux', deps, hashes)['rebuilt'], rebuilt)
            stable = self.record_go('linux', deps, hashes)
            self.assertFalse(stable['rebuilt'])
            self.assertFalse(self.probe('check', deps, hashes)['invalidated'])
            return stable['dependencies']

        settle(True)
        # Build noise must not become a source dependency.
        (self.root/'unrelated.log').touch()
        (helper/'target/scratch').touch()
        self.assertFalse(self.probe('check', deps, hashes)['invalidated'])
        for path, content in (
            (package/'extra.go', b'package main\nfunc init() {}\n'),
            (src/'extra.rs', b'pub fn extra() {}\n'),
            (helper/'build.rs', b'fn main() {}\n'),
        ):
            with self.subTest(source=path.name):
                path.write_bytes(content)
                invalidated = self.probe('check', deps, hashes)['invalidated']
                self.assertIn(path.as_uri(), settle(True))
                self.assertTrue(invalidated)

        # An empty subdirectory changes the hook's watch set, not the binaries.
        (package/'assets').mkdir()
        with self.subTest(source='go subdirectory'):
            self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        settle(False)
        nested = src/'bin/new'
        nested.mkdir(parents=True)
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        settle(False)
        main = nested/'main.rs'
        main.write_bytes(b'fn main() {}\n')
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        self.assertIn(main.as_uri(), settle(True))

    def test_go_outer_cache_tracks_in_place_build_constraint_changes(self):
        go = shutil.which('go')
        self.assertIsNotNone(go, 'Pinned Go is required for build constraint selection')
        self.configure(goList=go)
        (self.root/'build_config.yaml').write_bytes(b'tags: ""\n')
        package = self.root/'core/cmd/core'
        package.mkdir(parents=True)
        source = package/'optional.go'
        ignored = b'//go:build windows\n\npackage main\nfunc init() {}\n'
        source.write_bytes(ignored)
        # A fresh main.go disables Go's directory index for a short window.
        # Use a settled checkout even on very fast runners.
        main = package/'main.go'
        main.write_bytes(b'package main\nfunc main() {}\n')
        for file in (source, main):
            os.utime(file, (1600000000, 1600000000))
        unrelated = self.root/'core/unimported/other.go'
        unrelated.parent.mkdir()
        unrelated.write_bytes(b'package other\n')
        deps, hashes = self.root/'go-deps.json', self.root/'go-hashes.json'

        def settle(rebuilt):
            self.assertEqual(self.record_go('linux', deps, hashes)['rebuilt'], rebuilt)
            stable = self.record_go('linux', deps, hashes)
            self.assertFalse(stable['rebuilt'])
            self.assertFalse(self.probe('check', deps, hashes)['invalidated'])
            return stable['dependencies']

        dependencies = settle(True)
        self.assertNotIn(unrelated.as_uri(), dependencies)
        unrelated.write_bytes(b'package other\nconst X = 1\n')
        self.assertFalse(self.probe('check', deps, hashes)['invalidated'])

        # Preserve both size and mtime: the shallow package directory hash
        # cannot see this transition. Probe before forcing the inner build.
        stat = source.stat()
        source.write_bytes(ignored.replace(b'windows', b'linux  '))
        os.utime(source, ns=(stat.st_atime_ns, stat.st_mtime_ns))
        invalidated = self.probe('check', deps, hashes)['invalidated']
        self.assertIn(source.as_uri(), settle(True))
        self.assertTrue(invalidated, 'outer cache missed activation despite inner rebuild')

        source.write_bytes(ignored)
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        self.assertIn(source.as_uri(), settle(True))
        # Changes that leave the file excluded request a recheck, not a build.
        source.write_bytes(ignored + b'// still ignored\n')
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        settle(False)

    def test_helper_custom_target_tree_is_not_a_source_dependency(self):
        helper = self.root/'services/helper'
        output = helper/'cache/cargo-out'
        (self.root/'build_config.yaml').write_bytes(b'tags: ""\n')
        environment = json.loads(self.env_input.read_text(encoding='utf-8'))
        environment['CARGO_TARGET_DIR'] = 'cache/cargo-out'
        self.env_input.write_text(json.dumps(environment), encoding='utf-8')
        self.probe('filter', self.env_input, self.env_output)
        self.environment = json.loads(self.env_output.read_text(encoding='utf-8'))
        self.assertEqual(self.environment['CARGO_TARGET_DIR'], 'cache/cargo-out')

        deps, hashes = self.root/'go-deps.json', self.root/'go-hashes.json'
        self.assertTrue(self.record_go('linux', deps, hashes)['rebuilt'])
        stable = self.record_go('linux', deps, hashes)
        private = next(Path(p) for p in stable['outputs'] if output in Path(p).parents)
        self.assertIn(private.as_uri(), stable['dependencies'])
        self.assertFalse(stable['rebuilt'])
        self.assertFalse(self.probe('check', deps, hashes)['invalidated'])
        (output/'scratch').touch()
        self.assertFalse(self.probe('check', deps, hashes)['invalidated'])
        self.assertFalse(self.record_go('linux', deps, hashes)['rebuilt'])
        (output.parent/'sibling.rs').touch()
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        self.assertTrue(self.record_go('linux', deps, hashes)['rebuilt'])

    def test_no_link_support_does_not_prevent_default_build(self):
        # Refuse the link without requiring admin privileges or changing ACLs.
        blocked = self.root/'.dart_tool/setup_build_cache/v1/optional'
        blocked.parent.mkdir(parents=True, exist_ok=True)
        blocked.write_bytes(b'not a directory')
        config = self.root/'build_config.yaml'
        deps, hashes = self.root/'go-deps.json', self.root/'go-linkless.json'
        data = self.record_go('windows', deps, hashes)
        self.assertIn(config.as_uri(), data['dependencies'])
        self.assertFalse(config.exists())
        self.assertFalse(self.record_go('windows', deps, hashes)['rebuilt'])
        config.write_bytes(b'core_name: ChangedCore\n')
        self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
        self.assertTrue(self.record_go('windows', deps, hashes)['rebuilt'])
        self.assertFalse(self.record_go('windows', deps, hashes)['rebuilt'])
        self.assertFalse(self.probe('check', deps, hashes)['invalidated'])
        self.assertEqual(blocked.read_bytes(), b'not a directory')

    def test_go_outer_cache_tracks_optional_config_and_repairs_manifest(self):
        for name in GO_EXTRACTOR_MODULES:
            shutil.copyfile(ROOT/'tool'/name, self.root/'tool'/name)
        config = self.root/'build_config.yaml'
        deps, hashes = self.root/'go-deps.json', self.root/'go-hashes.json'
        for platform in ('linux', 'windows', 'macos'):
            with self.subTest(platform=platform):
                out = self.root/'libclash'/platform
                manifest = out/'manifest.json'
                suffix = '.exe' if platform == 'windows' else ''

                def settle(name, rebuilt):
                    first = self.record_go(platform, deps, hashes)
                    self.assertEqual(first['rebuilt'], rebuilt)
                    # The runner can request one recheck for freshly written outputs.
                    stable = self.record_go(platform, deps, hashes)
                    self.assertFalse(stable['rebuilt'])
                    direct_missing = not config.exists() and config.as_uri() in stable['dependencies']
                    self.assertEqual(self.probe('check', deps, hashes)['invalidated'], direct_missing)
                    self.assertIn(str(out/(name+suffix)), stable['outputs'])
                    if not direct_missing:
                        self.assertEqual(config.as_uri() in stable['dependencies'], config.exists())
                    self.assertEqual(manifest.as_uri() in stable['dependencies'], platform != 'macos')
                    self.assertEqual(manifest.exists(), platform != 'macos')

                settle('FlClashCore', True)
                self.assertFalse(config.exists())
                config.write_bytes(b'core_name: AddedCore\n')
                self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
                settle('AddedCore', True)
                stat = config.stat()
                config.write_bytes(b'core_name: OtherCore\n')
                os.utime(config, ns=(stat.st_atime_ns, stat.st_mtime_ns))
                self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
                settle('OtherCore', True)
                config.unlink()
                self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
                settle('FlClashCore', True)
                self.assertFalse(config.exists())
                if platform == 'macos':
                    continue
                expected = manifest.read_bytes()
                runtime = (out/('FlClashCore'+suffix)).read_bytes()
                self.assertEqual(json.loads(expected), {'coreSha256': hashlib.sha256(runtime).hexdigest()})
                for replacement in (b'X'*len(expected), b'\xff', None):
                    if replacement is None:
                        manifest.unlink()
                    else:
                        stat = manifest.stat()
                        manifest.write_bytes(replacement)
                        os.utime(manifest, ns=(stat.st_atime_ns, stat.st_mtime_ns))
                    self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
                    settle('FlClashCore', False)
                    self.assertEqual(manifest.read_bytes(), expected)

    def test_go_production_outer_cache_recovers_symbol_bytes_and_settles(self):
        # CoreBuilder -> buildPlatform -> GoBuilder/RustBuilder are production;
        # only the external compiler/strip/extractor executables are controlled.
        for name in GO_EXTRACTOR_MODULES:
            shutil.copyfile(ROOT/'tool'/name,self.root/'tool'/name)
        for platform in ('linux','macos','windows'):
            with self.subTest(platform=platform):
                deps=self.root/'go-deps.json';hashes=self.root/'go-hashes.json'
                def run():
                    return self.record_go(platform, deps, hashes)
                run()  # Newly produced files may conservatively require recheck.
                settled=run()
                self.assertFalse(settled['rebuilt'])
                self.assertFalse(self.probe('check',deps,hashes)['invalidated'])
                files=[Path(path) for path in settled['outputs']]
                symbol=(next(path for path in files if path.name.endswith('.unstripped')) if platform=='linux' else
                        next(path for path in files if 'DWARF' in path.parts) if platform=='macos' else
                        next(path for path in files if path.name=='FlClashCore.exe'))
                payload=symbol.read_bytes()
                legacy=self.root/'go-legacy-deps.json';legacy_hash=self.root/'go-legacy-hashes.json'
                legacy.write_text(json.dumps({**settled,'dependencies':[uri for uri in settled['dependencies'] if uri!=symbol.as_uri()]}),encoding='utf-8')
                self.probe('record',legacy,legacy_hash)
                for change in ('content','same-stat-content','delete'):
                    stat=symbol.stat()
                    if change=='delete':symbol.unlink()
                    else:
                        symbol.write_bytes(b'X'*len(payload))
                        if change=='same-stat-content':os.utime(symbol,ns=(stat.st_atime_ns,stat.st_mtime_ns))
                    self.assertTrue(self.probe('check',deps,hashes)['invalidated'])
                    self.assertEqual(self.probe('check',legacy,legacy_hash)['invalidated'],change=='delete', 'old directory-only boundary must miss content mutation')
                    recovered=run();self.assertTrue(recovered['rebuilt'])
                    self.assertEqual(symbol.read_bytes(),payload)
                    self.assertFalse(run()['rebuilt'])
                    self.assertFalse(self.probe('check',deps,hashes)['invalidated'])
                before=next(path for path in files if path.name=='FlClashCore'+('.exe' if platform=='windows' else '')).read_bytes()
                symbol.write_bytes(b'X'*len(payload));self.configure(failBuild=True)
                runtime=next(path for path in files if path.name=='FlClashCore'+('.exe' if platform=='windows' else ''))
                before_failure=runtime.read_bytes()
                self.fixture('go',platform,succeeds=False)
                self.assertEqual(runtime.read_bytes(),before_failure)
                self.assertFalse(list(runtime.parent.glob('.staging-*')))
                self.assertTrue(self.probe('check',deps,hashes)['invalidated'])
                self.configure()
                self.assertTrue(run()['rebuilt'])
                self.assertEqual(symbol.read_bytes(),payload)
                self.assertFalse(run()['rebuilt'])
                self.assertEqual(next(path for path in files if path.name=='FlClashCore'+('.exe' if platform=='windows' else '')).read_bytes(),before)

    def test_release_go_flags_and_cache_recovery_preserve_symbol_platforms(self):
        # Drive the real CoreBuilder -> config -> GoBuilder command, not a copy
        # of its flag assembly. Fake Go records argv; no client is compiled.
        for name in GO_EXTRACTOR_MODULES:
            shutil.copyfile(ROOT/'tool'/name, self.root/'tool'/name)
        production = (ROOT/'build_config.yaml').read_text(encoding='utf-8')
        config = self.root/'build_config.yaml'
        argv_file = self.fake_bin/'go-arguments.json'
        def flags():
            argv = json.loads(argv_file.read_text(encoding='utf-8'))
            return next(a.partition('=')[2] for a in argv if a.startswith('-ldflags='))
        def switches(value):
            # Go boolean flag semantics: the last occurrence wins.
            values = {}
            for token in value.split():
                key, _, val = token.partition('=')
                if key in ('-w', '-s'):
                    values[key] = val != 'false'
            return values
        for flavor in ('brand_a', 'brand_b'):
            for platform in ('windows', 'linux', 'macos'):
                with self.subTest(flavor=flavor, platform=platform):
                    # Brand does not alter linker policy. Use its release name
                    # to also cover the branded build-config fingerprint.
                    text = production.replace('core_name: FlClashCore',
                                              'core_name: '+flavor+'Core')
                    config.write_text(text.replace('go_ldflags: "-w -s"',
                                                   'go_ldflags: ""'), encoding='utf-8')
                    self.fixture('go', platform)
                    old = switches(flags())
                    if platform == 'windows':
                        self.assertFalse(old.get('-w', False))
                        self.assertFalse(old.get('-s', False))
                    config.write_text(text, encoding='utf-8')
                    self.assertTrue(self.fixture('go', platform)['rebuilt'])
                    self.assertEqual(switches(flags()),
                                     {'-w': platform == 'windows', '-s': platform == 'windows'})
                    self.assertIn('-X github.com/metacubex/mihomo/constant.Version=', flags())
                    self.assertFalse(self.fixture('go', platform)['rebuilt'])
                    if platform == 'macos':
                        for name in GO_EXTRACTOR_MODULES:
                            with (self.root/'tool'/name).open('ab') as module:
                                module.write(b'\n# changed extractor dependency\n')
                            self.assertTrue(self.fixture('go', platform)['rebuilt'], name)
                            self.assertFalse(self.fixture('go', platform)['rebuilt'], name)

    def test_windows_real_go_pe_strips_debug_with_production_arguments(self):
        import struct
        go = shutil.which('go')
        self.assertIsNotNone(go, 'Pinned Go is required for the PE regression')
        shutil.copyfile(ROOT/'build_config.yaml', self.root/'build_config.yaml')
        self.fixture('go', 'windows')
        argv = json.loads((self.fake_bin/'go-arguments.json').read_text(encoding='utf-8'))
        flags = next(a for a in argv if a.startswith('-ldflags='))
        source = self.root/'minimal.go'
        source.write_text('package main\nfunc main() { println("fixture") }\n', encoding='utf-8')
        env = {**os.environ, 'GOOS':'windows', 'GOARCH':'amd64', 'CGO_ENABLED':'0', 'GOWORK':'off'}
        def sections(path):
            data = path.read_bytes()
            pe = struct.unpack_from('<I', data, 0x3c)[0]
            self.assertEqual(data[pe:pe+4], b'PE\0\0')
            count = struct.unpack_from('<H', data, pe+6)[0]
            optional = struct.unpack_from('<H', data, pe+20)[0]
            start = pe+24+optional
            return [data[start+i*40:start+i*40+8].rstrip(b'\0') for i in range(count)]
        # Go's Windows DWARF uses .zdebug_* section names and PE long-name
        # references (/offset). Both disappear with the release -w -s policy.
        paths = [self.root/'old.exe', self.root/'release.exe']
        for path, argument in zip(paths, ['-ldflags=', flags]):
            result = invoke([go, 'build', argument, '-o', path, source], env=env, cwd=self.root)
            self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
        self.assertTrue(any(n.startswith((b'/', b'.debug', b'.zdebug')) for n in sections(paths[0])))
        self.assertFalse(any(n.startswith((b'/', b'.debug', b'.zdebug')) for n in sections(paths[1])))
        self.assertLess(paths[1].stat().st_size, paths[0].stat().st_size)

    def test_rust_capture_settles_with_the_real_pre_run_timestamp(self):
        for platform in ('android','linux','windows','macos'):
            with self.subTest(platform=platform):
                deps=self.root/'rust-deps.json';hashes=self.root/'rust-hashes.json'
                for _ in range(2):
                    started=time.time_ns()//1000
                    data=self.fixture('capture',platform)
                    data['started_us']=started
                    deps.write_text(json.dumps(data),encoding='utf-8')
                    self.probe('record',deps,hashes)
                self.assertFalse(self.probe('check',deps,hashes)['invalidated'])

    def test_real_hook_hash_detects_nested_symbols_and_recovery(self):
        for platform in ('android','linux','windows','macos'):
            with self.subTest(platform=platform):
                captured=self.fixture('capture',platform)
                deps=self.root/'deps.json';deps.write_text(json.dumps(captured),encoding='utf-8')
                hashes=self.root/'hashes.json'
                self.probe('record',deps,hashes)
                self.assertFalse(self.probe('check',deps,hashes)['invalidated'])
                paths=[Path(url2pathname(urlparse(uri).path)) for uri in captured['dependencies']]
                files=[p for p in paths if p.is_file() and p.name!='manifest.json']
                symbol=next(p for p in files if 'DWARF' in p.parts) if platform=='macos' else files[0]
                if platform == 'macos':
                    stale = symbol.with_suffix('.stale')
                    stale.write_bytes(b'stale')
                    self.assertTrue(self.probe('check', deps, hashes)['invalidated'])
                    self.fixture('capture', platform)
                    self.assertFalse(stale.exists())
                    self.probe('record', deps, hashes)
                payload=symbol.read_bytes();symbol.unlink()
                self.assertTrue(self.probe('check',deps,hashes)['invalidated'])
                recovered=self.fixture('capture',platform)
                self.assertEqual(symbol.read_bytes(),payload)
                self.assertEqual(set(recovered['dependencies']),set(captured['dependencies']))
                self.probe('record',deps,hashes)
                stat=symbol.stat();symbol.write_bytes(b'X'*len(payload));os.utime(symbol,ns=(stat.st_atime_ns,stat.st_mtime_ns))
                # Negative control: ask the real runner before release preparation.
                record = self.root/'.dart_tool/hooks_runner/rust_api'/hashes.stem/'dependencies.dependencies_hash_file.json'
                self.assertFalse(self.probe('check-raw', deps, record)['invalidated'])
                self.assertTrue(self.probe('check',deps,hashes)['invalidated'])
                self.fixture('capture',platform)
                self.assertEqual(symbol.read_bytes(),payload)
                if platform!='windows':
                    self.fixture('capture',platform,'arm64')
                    self.assertEqual(symbol.read_bytes(),payload)


if __name__=='__main__':unittest.main(verbosity=2)
