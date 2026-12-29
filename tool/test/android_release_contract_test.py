import base64
import io
import json
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock
import zipfile
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_android_release_contract as contract
from apk_archive import ApkArchive, ApkArchiveError
sys.path.insert(0, str(Path(__file__).resolve().parent))
from crisp_resource_fixture import resource_dump
from apk_archive_fixture import corrupt_zip_entry
from android_installer_fixture import (DISASSEMBLY, PATHS, UNBOUND, installer_aot, installer_outputs,
                                       isolate_installer_tools, minimal_aot, write_installer_libraries)
from crisp_resource_inventory import inventory


def release_inputs(root, package):
    flavor = next(name for name, identity in contract.BRANDS.items() if identity['id'] == package)
    context = {'platform': 'android', 'build_number': 38, 'flavor': flavor,
               'base_version': '0.9.5', 'product_version': '1.2.3'}
    defines = {'XB_NATIVE_ID': package, 'XB_FLAVOR_ID': flavor, 'XB_APP_NAME': '测试 ' + flavor}
    for path, data in [('build/release-context.json', context), ('flavor_defines.json', defines)]:
        (root / path).write_text(json.dumps(data), encoding='utf-8')
    (root / 'android').mkdir(exist_ok=True)
    (root / 'android/local.properties').write_text(
        'keyAlias=fixture-alias\nstorePassword=fixture-password\n', encoding='utf-8')
    return (f"package: name='{package}' versionCode='1000038' versionName='0.9.5'\n"
            f"sdkVersion:'24'\napplication-label:'{defines['XB_APP_NAME']}'\n")


def pem(certificate):
    return b'-----BEGIN CERTIFICATE-----\n' + base64.b64encode(certificate) + b'\n-----END CERTIFICATE-----\n'


def fake_android_tools(badging, package):
    resources = resource_dump(package).encode()

    def run(command, **kwargs):
        if command[0] == 'keytool':
            return mock.Mock(stdout=b'original')
        if 'verify' in command:
            return mock.Mock(stdout=pem(b'original'))
        if command[1:3] == ['dump', 'badging']:
            return mock.Mock(stdout=badging.encode())
        if command[1:3] == ['dump', 'resources']:
            return mock.Mock(stdout=resources)
        raise AssertionError('Unexpected Android tool')

    return run


class InstallerContractTest(unittest.TestCase):
    packages = ('com.cloud.app.omofly', 'com.cloud.app.daishu')

    def test_local_x64_release_requires_elf64_machine_62(self):
        for package in self.packages:
            data = minimal_aot(machine=62, rodata=b'\0com.follow.clash/apk_installer\0installApk\0')
            contract.verify_installer_aot(data, 'x86_64', package)
            for other in ('arm64-v8a', 'armeabi-v7a'):
                with self.assertRaises(ValueError):
                    contract.verify_installer_aot(data, other, package)
                with self.assertRaises(ValueError):
                    contract.verify_installer_aot(installer_aot(other), 'x86_64', package)

    def test_packed_dart_installer_literals_require_exact_length_and_width(self):
        channel = b'com.follow.clash/apk_installer'
        packed = b'previous\xbc' + channel + b'\x94installApk\x90nextItem'
        for package in self.packages:
            contract.verify_installer_aot(minimal_aot(rodata=packed), 'arm64-v8a', package)
            for bad in (packed.replace(b'\xbc', b'\xbd'), packed.replace(b'\xbc', b'\x3c'),
                        packed.replace(b'\xbc' + channel, b'\xc0' + channel + b'_2'),
                        packed.replace(b'\x94installApk', b'\x96XinstallApk')):
                with self.assertRaises(ValueError):
                    contract.verify_installer_aot(minimal_aot(rodata=bad), 'arm64-v8a', package)

    def test_only_allocated_aot_literals_count(self):
        for package in self.packages:
            for abi in ('armeabi-v7a', 'arm64-v8a', 'x86_64'):
                data = installer_aot(abi)
                contract.verify_installer_aot(data, abi, package)
                for bad in (b'com.follow.clash/apk_installer\0installApk\0',
                            minimal_aot() + data, data[:-2], data.replace(b'installApk', b'installBad'),
                            data.replace(b'apk_installer', b'apk_installex'),
                            data.replace(b'.rodata', b'.debugx'),
                            installer_aot('arm64-v8a' if abi == 'armeabi-v7a' else 'armeabi-v7a')):
                    with self.subTest(package=package, abi=abi), self.assertRaises(ValueError):
                        contract.verify_installer_aot(bad, abi, package)
            for value in (b'prefixcom.follow.clash/apk_installer', b'com.follow.clash/apk_installer_2',
                          (package + '/apk_installer').encode()):
                with self.assertRaises(ValueError):
                    contract.verify_installer_aot(minimal_aot(rodata=value + b'\0installApk\0'), 'arm64-v8a', package)

    def test_outlined_install_error_must_throw_without_returning(self):
        helper = """  Class descriptor  : 'Lb9;'
      name          : 'q'
      type          : '(Ljava/lang/String;)V'
      access        : 0x0009 (PUBLIC STATIC)
000100: 2200 |0000: new-instance v0, Ljava/lang/IllegalStateException;
000104: 7020 |0002: invoke-direct {v0, v1}, Ljava/lang/IllegalStateException;.<init>:(Ljava/lang/String;)V
00010a: 2700 |0005: throw v0
"""
        listing = DISASSEMBLY.replace('|0006: throw v1', '''|0006: invoke-static {v1}, Lb9;.q:(Ljava/lang/String;)V
00063e: 0e00 |0009: return-void''')
        def verify(text):
            contract.verify_installer_disassembly(text.encode().splitlines(), self.packages[1])
        verify(helper + listing)
        verify(listing + '\n' + helper)
        for bad in ('', helper.replace('throw v0', 'return-void'), helper.replace('throw v0', 'throw v1'),
                    helper.replace('STATIC', 'FINAL'), helper.replace('Lb9;', 'Lc9;')):
            with self.assertRaises(ValueError):
                verify(bad + listing)

    def test_registered_but_unbound_channel_is_not_an_installer(self):
        no_binding = '\n'.join(line for line in DISASSEMBLY.splitlines() if 'setMethodCallHandler' not in line)
        for listing in (UNBOUND, no_binding):
            with self.assertRaises(ValueError):
                contract.verify_installer_disassembly(listing.encode().splitlines(), self.packages[0])

    def test_binding_requires_same_channel_and_this_handler(self):
        binding = next(line for line in DISASSEMBLY.splitlines() if 'setMethodCallHandler' in line)
        # A handler that is cleared before attachment completes is not usable.
        unbound = DISASSEMBLY.replace(
            binding, binding + '\n00065e: 1202 |000f: const/4 v2, #int 0\n'
            + binding.replace('000658:', '000660:').replace('|000c:', '|0010:').replace('{v1, v3}', '{v1, v2}')
        ).replace('|000f: return-void', '|0013: return-void')
        with self.assertRaises(ValueError):
            contract.verify_installer_disassembly(unbound.encode().splitlines(), self.packages[0])
        for old, new in [
                ('{v1, v3}', '{v2, v3}'), ('{v1, v3}', '{v1, v4}'),
                ('iget-object v1, v3, La/b;.channel:', 'iget-object v1, v3, La/b;.other:'),
                ('iget-object v1, v3,', 'iget-object v1, v4,'),
                ('|000c: invoke-virtual', '|000b: const/4 v3, #int 0\n000658: 6e20 0600 3100 |000c: invoke-virtual'),
                ('|000c: invoke-virtual', '|000b: new-instance v1, Lio/flutter/plugin/common/MethodChannel;\n000658: 6e20 0600 3100 |000c: invoke-virtual'),
                ('setMethodCallHandler', 'clearHandler'), ('onAttachedToEngine', 'onDetachedFromEngine'),
                ('onMethodCall', 'logMethodCall'), ('MethodChannel;.<init>', 'OtherChannel;.<init>'),
                ("#0              : 'Lio/flutter/embedding/engine/plugins/FlutterPlugin;'", "#0              : 'Lr/notPlugin;'"),
                ('if-eqz v1, 000f', 'if-nez v1, 000f'),
                ('if-eqz v1, 000f', 'if-eqz v2, 000f'),
                ("#1              : 'Lio/flutter/plugin/common/MethodChannel$MethodCallHandler;'", ''),
                ('iget-object v0, v3,', 'iget-object v0, v2,'),
                ('iget-object v1, v3, Lio/flutter/plugin/common/MethodCall;', 'iget-object v1, v4, Lio/flutter/plugin/common/MethodCall;'),
                ('Ljava/lang/String;.equals:(Ljava/lang/Object;)Z', 'Llog;.message:(Ljava/lang/Object;)V'),
                ('0x0001 (PUBLIC)', '0x0009 (PUBLIC STATIC)')]:
            self.assertIn(old, DISASSEMBLY)
            with self.subTest(old=old, new=new), self.assertRaises(ValueError):
                contract.verify_installer_disassembly(DISASSEMBLY.replace(old, new).encode().splitlines(), self.packages[0])

    def test_registration_requires_matching_dex_instructions_not_symbols_or_logs(self):
        def verify(text):
            contract.verify_installer_disassembly(text.encode().splitlines(), self.packages[0])

        verify(DISASSEMBLY)
        verify(DISASSEMBLY.replace('invoke-virtual {v1, v3}', 'invoke-virtual {v0, v3}'))
        clear = DISASSEMBLY.replace('La/b;', 'Lcom/follow/clash/xboard/ApkInstallerPlugin;').replace(
            'if-eqz v1, 000f', 'nop')
        verify(clear.replace('const-string/jumbo', 'const-string').replace(
            'iget-object v0, v3, Lio/flutter/embedding/engine/FlutterEngine;.a:Lio/flutter/embedding/engine/plugins/PluginRegistry; // field@0001',
            'invoke-virtual {v3}, Lio/flutter/embedding/engine/FlutterEngine;.getPlugins:()Lio/flutter/embedding/engine/plugins/PluginRegistry; // method@0001\n'
            '000314: 0c00                                   |0001: move-result-object v0'))
        self.assertEqual(DISASSEMBLY.count('PluginRegistry;.add:'), 2)
        for old, new in [
                ('registerWith', 'unused'), ('PUBLIC STATIC', 'PRIVATE STATIC'),
                ('Lio/flutter/embedding/engine/FlutterEngine;', 'Lfixture/Other;'),
                ('iget-object v0, v3', 'iget-object v4, v3'),
                ('PluginRegistry;.add:', 'PluginRegistry;.noOp:'),
                ('PluginRegistry;.add:', 'OtherRegistry;.add:'),
                ('PluginRegistry;.add:', 'PluginRegistry;.remove:'),
                ('UpdateFileProvider', 'OtherProvider'), ('new-instance v1, La/b;', 'new-instance v1, La/d;'),
                ('La/b;.<init>', 'La/b;.unrelated'), ('{v0, v1}', '{v0, v2}'),
                ('|0008: invoke-interface', '|0008: move-object v1, v4\n000324: 7220 0300 1000  |0009: invoke-interface'),
                ('|0008: invoke-interface', '|0008: nop // invoke-interface'),
                ('|0008: invoke-interface', '|0008: invoke-virtual'),
                ('com.follow.clash/apk_installer', self.packages[0] + '/apk_installer'),
                ('{v0, v2, v1}', '{v0, v2, v3}'),
                ('"installApk"', '"installApkLater"'), ('const-string/jumbo', 'fake-string'),
                ("      name          : 'onMethodCall'", "  Class descriptor  : 'La/d;'")]:
            self.assertIn(old, DISASSEMBLY)
            with self.subTest(old=old, new=new), self.assertRaises(ValueError):
                verify(DISASSEMBLY.replace(old, new))
        with self.assertRaises(ValueError):
            verify('ApkInstallerPlugin registerWith com.follow.clash/apk_installer installApk UpdateFileProvider')

    def test_registration_follows_only_reachable_plugin_adds(self):
        def verify(text):
            contract.verify_installer_disassembly(text.encode().splitlines(), self.packages[0])

        # A one-code-unit jump over the first complete new/init/add sequence.
        # Changing only which class implements the channel must flip the result.
        jump = DISASSEMBLY.replace('000316: 0000                                   |0002: nop',
                                   '000316: 2809                                   |0002: goto 000b // +0009')
        self.assertNotEqual(jump, DISASSEMBLY)
        registration, other_classes = jump.split('Processing ', 1)
        verify(registration + 'Processing ' + other_classes.replace('La/b;', 'La/c;'))
        with self.assertRaisesRegex(ValueError, 'registered installer'):
            verify(jump)

    def test_registration_rejects_unproven_control_flow(self):
        for op in ('return-void', 'throw v1', 'goto 0000', 'goto 0004', 'goto 0040',
                   'if-eqz v2, 000b', 'packed-switch v2, 0017', 'sparse-switch v2, 0017'):
            with self.subTest(op=op), self.assertRaises(ValueError):
                listing = DISASSEMBLY.replace('|0002: nop', '|0002: ' + op)
                contract.verify_installer_disassembly(listing.encode().splitlines(), self.packages[0])

    def test_handler_follows_both_outcomes_to_install_or_not_implemented(self):
        def verify(text):
            contract.verify_installer_disassembly(text.encode().splitlines(), self.packages[0])

        compare = 'invoke-virtual {v0, v1}, Ljava/lang/String;.equals:(Ljava/lang/Object;)Z'
        fallback = 'invoke-interface {v4}, Lio/flutter/plugin/common/MethodChannel$Result;.notImplemented:()V'
        # Equivalent compiler layout: dispatch falls through and the fallback
        # jumps to a shared return instruction.
        alternate = DISASSEMBLY.replace('if-nez v1, 000e', 'if-eqz v1, 0022')
        alternate = alternate.replace(fallback, 'goto 000e')
        verify(alternate + f'0006aa: 7210 0800 0400 |0022: {fallback}\n0006b0: 28fb |0025: goto 0020\n')
        verify(DISASSEMBLY.replace(compare, compare.replace('{v0, v1}', '{v1, v0}')))

        for old, new in [
                (compare, 'invoke-static {v1, v0}, Lk/a;.b:(Ljava/lang/Object;Ljava/lang/Object;)Z'),
                ('.method:Ljava/lang/String;', '.other:Ljava/lang/String;'),
                ('move-result v1', 'return-void'),
                ('move-result v1', 'nop'),
                ('move-result v1', 'move-result v0'),
                ('move-result v1', 'move-result v1\n000675: 1201 |0009: const/4 v1, #int 1'),
                ('if-nez v1, 000e', 'goto 000e'),
                ('if-nez v1, 000e', 'if-eqz v1, 000e'),
                ('if-nez v1, 000e', 'if-nez v1, 000a'),
                ('if-nez v1, 000e', 'if-nez v1, 0008'),
                ('if-nez v1, 000e', 'if-nez v1, 000f'),
                ('if-nez v1, 000e', 'nop'),
                ('"path"', '"unused"'),
                ('{v3, v0}, Lio/flutter/plugin/common/MethodCall;', '{v4, v0}, Lio/flutter/plugin/common/MethodCall;'),
                ('invoke-direct {v2, v3}, La/b;.installApk:(Ljava/lang/String;)V', fallback),
                ('invoke-direct {v2, v3}, La/b;.installApk:(Ljava/lang/String;)V', 'nop'),
                ('{v2, v3}, La/b;.installApk', '{v2, v0}, La/b;.installApk'),
                ('La/b;.installApk', 'La/c;.installApk'),
                ('.startActivity:', '.logActivity:'),
                ('if-eqz v0, 0006', 'if-eqz v0, 0005'),
                ('if-eqz v0, 0006', 'goto 0006'),
                ('if-eqz v0, 0006', 'return-void'),
                ('|0006: throw v1', '|0006: return-void'),
                ('|0020: return-void', '|0020: goto 000a'),
                ('{v4, v0}, Lio/flutter/plugin/common/MethodChannel$Result;', '{v3, v0}, Lio/flutter/plugin/common/MethodChannel$Result;'),
                (fallback, 'return-void')]:
            self.assertIn(old, DISASSEMBLY)
            with self.subTest(old=old, new=new), self.assertRaises(ValueError):
                verify(DISASSEMBLY.replace(old, new))

    def verify_provider(self, package, outputs, entries=None):
        def aapt(command, **kwargs):
            self.assertTrue(kwargs['check'])
            if command[2] == 'xmltree':
                self.assertEqual(command[3], 'final.apk')
                return mock.Mock(stdout=outputs[command[4]].encode())
            self.assertEqual(command[2:], ['--values', 'resources', 'final.apk'])
            return mock.Mock(stdout=outputs['resources.arsc'].encode())

        with mock.patch.object(contract.subprocess, 'run', side_effect=aapt):
            return contract.verify_update_provider('final.apk', 'aapt', package,
                                                   list(outputs) if entries is None else entries)

    def test_provider_authority_permission_flags_and_metadata_are_scoped(self):
        for package in self.packages:
            outputs = installer_outputs(package)
            manifest = outputs['AndroidManifest.xml']
            self.assertEqual(self.verify_provider(package, outputs), package + '.update_provider')
            for old, new in [
                    ('REQUEST_INSTALL_PACKAGES', 'INSTALL_PACKAGES'),
                    ('    E: application', '      A: android:maxSdkVersion(0x01010271)=(type 0x10)0x20\n    E: application'),
                    ('UpdateFileProvider', 'FileProvider'), (package + '.update_provider', 'wrong.update_provider'),
                    ('.update_provider', '.update_provider;extra'),
                    ('0x12)0x0', '0x12)0xffffffff'), ('0x12)0xffffffff', '0x12)0x0'),
                    ('        E: meta-data', '        A: android:enabled(0x0101000e)=(type 0x12)0x0\n        E: meta-data'),
                    ('        E: meta-data', '      E: meta-data'),
                    ('FILE_PROVIDER_PATHS', 'OTHER_PATHS'), ('@0x7f130001', '@0x7f130002')]:
                with self.subTest(package=package, old=old), self.assertRaises(ValueError):
                    self.verify_provider(package, {**outputs, 'AndroidManifest.xml': manifest.replace(old, new)})
            duplicate = f'      E: provider (line=15)\n        A: android:authorities="other;{package}.update_provider"\n'
            with self.assertRaises(ValueError):
                self.verify_provider(package, {**outputs, 'AndroidManifest.xml': manifest + duplicate})

    def test_provider_checks_every_compiled_variant_even_with_shortened_resource_names(self):
        package = self.packages[0]
        outputs = installer_outputs(package)
        default = outputs['resources.arsc'].replace(' flags=0x02 [offset16]', '')
        night = default.replace('(default)', 'night-v8').replace('res/a.xml', 'res/b.xml')
        both = {**outputs, 'resources.arsc': default + night, 'res/b.xml': PATHS}
        self.verify_provider(package, both)
        for bad in (PATHS.replace('update/', './'), PATHS.replace('update/', 'update/../'),
                    PATHS.replace('external-cache-path', 'external-path'),
                    PATHS.replace('internal_update', 'update'),
                    PATHS.split('  E: cache-path')[0], PATHS + '  E: root-path (line=6)\n'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.verify_provider(package, {**both, 'res/b.xml': bad})
        for table in (night, default + default, default.replace('t=0x03', 't=0x01'),
                      default.replace(package, 'wrong.package'), default.replace('resource ', 'spec resource ')):
            with self.assertRaises(ValueError):
                self.verify_provider(package, {**both, 'resources.arsc': table})
        for entries in (list(outputs) + ['res/a.xml'], ['resources.arsc', 'AndroidManifest.xml']):
            with self.assertRaises(ValueError):
                self.verify_provider(package, outputs, entries)

    def test_dexdump_is_required_and_failure_replaces_success_evidence(self):
        package = self.packages[0]
        with tempfile.TemporaryDirectory() as directory:
            apk = Path(directory) / 'final.apk'
            report = apk.with_suffix('.json')
            outputs = installer_outputs(package)
            with zipfile.ZipFile(apk, 'w') as archive:
                for entry in outputs:
                    archive.writestr(entry, b'stub')
                write_installer_libraries(archive)
                archive.writestr('classes.dex', '\0'.join('com.follow.clash/' + s for s in contract.CHANNELS) + '\0')
                archive.writestr('classes2.dex', 'ApkInstallerPlugin\0installApk\0com.follow.clash/apk_installer\0')

            def verify():
                return contract.verify(apk, 38, package, Path(directory) / 'aapt',
                                       badging=f"package: name='{package}' versionCode='1000038'",
                                       resources_dump=resource_dump(package), diagnostic_path=report)

            def aapt(command, **kwargs):
                key = 'resources.arsc' if command[2] == '--values' else command[-1]
                return mock.Mock(stdout=outputs[key].encode())

            with mock.patch.object(contract.subprocess, 'run', side_effect=aapt), \
                 mock.patch.object(contract.subprocess, 'Popen') as popen:
                process = popen.return_value.__enter__.return_value
                process.wait.return_value = 0
                process.stdout = DISASSEMBLY.encode().splitlines()
                result = verify()
                self.assertTrue(result['installerRegistrationVerified'])
                self.assertTrue(result['installerCachePathsVerified'])
                self.assertEqual(result['installerProviderAuthority'], package + '.update_provider')
                command = popen.call_args.args[0]
                self.assertEqual(Path(command[0]).stem, 'dexdump')
                self.assertEqual(command[-1], str(apk))
                process.wait.return_value = 1
                with self.assertRaisesRegex(ValueError, 'disassembly failed'):
                    verify()
                process.wait.return_value = 0
                process.stdout = [b'private-output']
                with self.assertRaises(ValueError):
                    verify()
                evidence = report.read_text(encoding='utf-8')
                self.assertFalse(json.loads(evidence)['passed'])
                self.assertNotIn('private-output', evidence)


class HistoricalSignerTests(unittest.TestCase):
    def test_pins_are_distinct_and_not_interchangeable(self):
        self.assertEqual(set(contract.SIGNER_SHA256), {'brand_a', 'brand_b'})
        self.assertEqual(len(set(contract.SIGNER_SHA256.values())), 2)
        for pin in contract.SIGNER_SHA256.values():
            self.assertRegex(pin, r'^[0-9a-f]{64}$')
        with mock.patch.dict(contract.SIGNER_SHA256, {'brand_a': hashlib.sha256(b'A').hexdigest()}):
            contract.historical_signer('brand_a', b'A')
            for other in ('brand_b', 'unknown'):
                with self.assertRaises(ValueError):
                    contract.historical_signer(other, b'A')


class FixtureSigners(unittest.TestCase):
    def setUp(self):
        pins = mock.patch.dict(contract.SIGNER_SHA256, {
            brand: hashlib.sha256(b'original').hexdigest() for brand in contract.BRANDS})
        pins.start()
        self.addCleanup(pins.stop)


class OfficialReleaseTest(FixtureSigners):
    def setUp(self):
        super().setUp()
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / 'build').mkdir()
        (self.root / 'dist').mkdir()
        self.apks = []
        for abi in contract.OFFICIAL_ABIS:
            apk = self.root / 'dist' / f'client-{abi}.apk'
            self.apks.append(apk)
            with zipfile.ZipFile(apk, 'w') as archive:
                write_installer_libraries(archive, abi)
                archive.writestr('classes.dex', '\0'.join('com.follow.clash/' + s for s in contract.CHANNELS) + '\0')

    def run_release(self, package, *, change=None, signers=None, tool_failure=None, passed=(True, True)):
        good = release_inputs(self.root, package)
        run = fake_android_tools(good, package)
        exports, verified = [], []

        def tools(command, **kwargs):
            self.assertTrue(kwargs['check'])
            self.assertTrue(kwargs['capture_output'])
            self.assertNotIn('fixture-password', command)
            if command[0] == 'keytool':
                exports.append(command)
                self.assertEqual(command[1:], ['-exportcert', '-keystore', str(self.root / 'android/app/keystore.jks'),
                                               '-alias', 'fixture-alias', '-storepass:env', 'XB_VERIFY_STORE_PASS'])
                self.assertEqual(kwargs['env']['XB_VERIFY_STORE_PASS'], 'fixture-password')
                if tool_failure == 'empty':
                    return mock.Mock(stdout=b'')
                if tool_failure == 'replaced':
                    return mock.Mock(stdout=b'different')
                if tool_failure == 'keytool':
                    raise contract.subprocess.CalledProcessError(1, command, stderr=b'private-output')
            elif 'verify' in command:
                apk = Path(command[-1])
                verified.append(apk)
                self.assertEqual(command[-4:-1], ['verify', '--print-certs', '--print-certs-pem'])
                self.assertIn(Path(command[command.index('verify') - 1]).name, ('apksigner', 'apksigner.jar'))
                if tool_failure == 'apksigner' and apk == self.apks[0]:
                    raise contract.subprocess.CalledProcessError(1, command, output=pem(b'original'))
                if signers:
                    return mock.Mock(stdout=signers[self.apks.index(apk)])
            elif change and command[2] == 'badging' and Path(command[-1]) == self.apks[0]:
                return mock.Mock(stdout=change(good).encode())
            return run(command, **kwargs)

        stream = io.StringIO()
        with isolate_installer_tools(), mock.patch.object(contract, 'ROOT', self.root), \
             mock.patch.object(contract, 'find_aapt', return_value='aapt'), \
             mock.patch.object(contract.subprocess, 'run', side_effect=tools), \
             mock.patch.object(sys, 'stderr', stream), mock.patch.object(sys, 'stdout', stream):
            if all(passed):
                contract.main()
                self.assertEqual(len(exports), 1)
                self.assertCountEqual(verified, self.apks)
            else:
                with self.assertRaises(ValueError) as failure:
                    contract.main()
                stream.write(str(failure.exception))
        for apk, expected in zip(self.apks, passed):
            text = (self.root / 'build/android-release-contract' / (apk.name + '.json')).read_text(encoding='utf-8')
            stream.write(text)
            report = json.loads(text)
            self.assertEqual(report['passed'], expected)
            self.assertEqual(report['expected']['versionName'], '0.9.5')
            self.assertEqual(report['expected']['minSdk'], 24)
            if expected:
                self.assertTrue(report['result']['signatureVerified'])
                self.assertTrue(report['result']['originalBrandCertificateMatched'])
                self.assertEqual(report['result']['versionName'], '0.9.5')
                self.assertEqual(report['result']['minSdk'], 24)
            else:
                self.assertNotIn('result', report)
        for private in ('fixture-password', 'fixture-alias', 'private-output', 'BEGIN CERTIFICATE'):
            self.assertNotIn(private, stream.getvalue())

    def test_each_apk_requires_base_version_sdk_and_release_identity(self):
        catalog = (contract.ROOT / 'android/gradle/libs.versions.toml').read_text(encoding='utf-8')
        self.assertIn(f'minSdk = "{contract.OFFICIAL_MIN_SDK}"', catalog.splitlines())
        for package in InstallerContractTest.packages:
            self.run_release(package)
            for old, new in [("versionName='0.9.5'", ''), ('0.9.5', '1.2.3'), ('0.9.5', '0.9.5+38'),
                             ("sdkVersion:'24'", ''), ("'24'", "'23'"), ("'24'", "'25'"),
                             ("'24'", "'24'\nsdkVersion:'25'"), ('测试', 'unrelated'),
                             ('application-label:', 'application-debuggable\napplication-label:')]:
                with self.subTest(package=package, old=old, new=new):
                    self.run_release(package, change=lambda text: text.replace(old, new), passed=(False, True))

    def test_both_apks_must_match_one_independent_original_certificate(self):
        good, bad = pem(b'original'), pem(b'different')
        for package in InstallerContractTest.packages:
            self.run_release(package, tool_failure='replaced', signers=(bad, bad), passed=(False, False))
            for first, second, passed in [
                    (good, bad, (True, False)), (bad, good, (False, True)), (bad, bad, (False, False)),
                    (good + bad, good, (False, True)), (b'', good, (False, True)),
                    (b'not PEM', good, (False, True)), (good + good, good, (True, True))]:
                with self.subTest(package=package, passed=passed):
                    self.run_release(package, signers=(first, second), passed=passed)
            for failure in ('keytool', 'empty', 'apksigner'):
                with self.subTest(package=package, failure=failure):
                    self.run_release(package, tool_failure=failure, passed=(False, failure == 'apksigner'))

    def test_incomplete_or_cross_brand_inputs_do_not_select_another_certificate(self):
        release_inputs(self.root, 'com.cloud.app.omofly')
        context = json.loads((self.root / 'build/release-context.json').read_text(encoding='utf-8'))
        defines = json.loads((self.root / 'flavor_defines.json').read_text(encoding='utf-8'))
        for change in [{'base_version': None}, {'base_version': ''}, {'platform': 'linux'}, {'flavor': 'brand_b'}]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                contract.OfficialRelease.from_inputs({**context, **change}, defines)
        with self.assertRaises(ValueError):
            contract.OfficialRelease.from_inputs(context, {**defines, 'XB_NATIVE_ID': 'com.cloud.app.daishu'})


class ContractTest(FixtureSigners):
    def test_range_and_legacy_upgrade(self):
        for n in [1, 33, 38, 39, 999, 1001]:
            self.assertGreater(contract.version_code(n), 4000 + n)
            self.assertGreater(contract.version_code(n + 1), contract.version_code(n))
        self.assertEqual(contract.version_code(38), 1000038)
        self.assertEqual(contract.version_code(2099000000), 2100000000)
        for n in [0, -1, True, '38', 38.0, 2099000001]:
            with self.subTest(n=n), self.assertRaises(ValueError): contract.version_code(n)

    @isolate_installer_tools()
    def test_apk_metadata_and_channel_negative_controls(self):
        with tempfile.TemporaryDirectory() as directory:
            p=Path(directory)/'test.apk'
            for brand in ['com.cloud.app.omofly','com.cloud.app.daishu']:
                for abi in ['armeabi-v7a', 'arm64-v8a', 'x86_64']:
                    def write(missing=None, wrong_aot=False):
                        with zipfile.ZipFile(p,'w') as z:
                            write_installer_libraries(z, abi, aot=(brand+'/service').encode() if wrong_aot else None)
                            z.writestr('classes.dex','\0'.join('com.follow.clash/'+s for s in contract.CHANNELS if s!=missing)+'\0')
                    write()
                    good=f"package: name='{brand}' versionCode='1000038'"
                    self.assertEqual(contract.verify(p,38,brand,'unused',badging=good,resources_dump=resource_dump(brand))['versionCode'],1000038)
                    with mock.patch.object(contract.subprocess, 'run', return_value=mock.Mock(stdout=resource_dump(brand).encode())) as command:
                        report=contract.verify(p,38,brand,'aapt-real-entry',badging=good)
                        self.assertTrue(report['crispResourcesVerified'])
                        self.assertEqual(command.call_args.args[0],['aapt-real-entry','dump','resources',str(p)])
                    for code in [38,1038,2038,1000037,1000039]:
                        with self.subTest(brand=brand,abi=abi,code=code), self.assertRaises(ValueError):
                            contract.verify(p,38,brand,'unused',badging=good.replace('1000038',str(code)),resources_dump=resource_dump(brand))
                    with self.assertRaises(ValueError):contract.verify(p,38,'wrong.package','unused',badging=good,resources_dump=resource_dump(brand))
                    write(wrong_aot=True)
                    with self.assertRaisesRegex(ValueError, 'Dart uses branded'):contract.verify(p,38,brand,'unused',badging=good,resources_dump=resource_dump(brand))
                    for suffix in contract.CHANNELS:
                        write(suffix)
                        with self.subTest(suffix=suffix), self.assertRaises(ValueError):contract.verify(p,38,brand,'unused',badging=good,resources_dump=resource_dump(brand))

    @isolate_installer_tools()
    def test_metadata_failure_diagnostics_and_stale_success(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            apk, report = root / 'test.apk', root / 'report.json'
            with zipfile.ZipFile(apk, 'w') as z:
                write_installer_libraries(z)
                z.writestr('classes.dex', '\0'.join('com.follow.clash/' + s for s in contract.CHANNELS) + '\0')
            for brand in ['com.cloud.app.omofly', 'com.cloud.app.daishu']:
                good = f"package: name='{brand}' versionCode='1000038' versionName='0.9.1'"
                contract.verify(apk, 38, brand, 'unused', badging=good,
                                resources_dump=resource_dump(brand), diagnostic_path=report)
                self.assertTrue(json.loads(report.read_text(encoding="utf-8"))['passed'])
                for bad in [good.replace('1000038', '2038'), good.replace(brand, 'wrong.package'), '']:
                    with self.assertRaisesRegex(ValueError, 'APK metadata mismatch') as error:
                        contract.verify(apk, 38, brand, 'unused', badging=bad, diagnostic_path=report)
                    evidence = json.loads(report.read_text(encoding="utf-8"))
                    self.assertFalse(evidence['passed'])
                    self.assertEqual(evidence['expected']['versionCode'], 1000038)
                    self.assertEqual(evidence['expected']['package'], brand)
                    self.assertIn('expected', str(error.exception))
                    self.assertIn('actual', str(error.exception))
                    self.assertEqual(evidence['actual']['versionCode'], '2038' if '2038' in bad else '1000038' if bad else '<missing>')
                # Tool failures also replace earlier evidence, without raw tool output.
                failure = contract.subprocess.CalledProcessError(1, ['aapt'], stderr=b'private-output')
                with mock.patch.object(contract.subprocess, 'run', side_effect=failure), self.assertRaises(contract.subprocess.CalledProcessError):
                    contract.verify(apk, 38, brand, 'aapt', diagnostic_path=report)
                evidence = report.read_text(encoding="utf-8")
                self.assertNotIn('private-output', evidence)
                self.assertFalse(json.loads(evidence)['passed'])
                self.assertIsNone(json.loads(evidence)['actual'])

    def test_ci_entry_diagnoses_both_apks_before_failing(self):
        for brand in ['com.cloud.app.omofly', 'com.cloud.app.daishu']:
            with self.subTest(brand=brand), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / 'build').mkdir()
                (root / 'dist').mkdir()
                release_inputs(root, brand)
                for abi in ['armeabi-v7a', 'arm64-v8a']:
                    (root / 'dist' / (abi + '.apk')).touch()
                bad = f"package: name='{brand}' versionCode='2038'"
                with mock.patch.object(contract, 'ROOT', root), mock.patch.object(contract, 'find_aapt', return_value='aapt'), mock.patch.object(contract.subprocess, 'run', return_value=mock.Mock(stdout=bad.encode())), self.assertRaisesRegex(ValueError, 'APK metadata mismatch'):
                    contract.main()
                reports = list((root / 'build/android-release-contract').glob('*.json'))
                self.assertEqual(len(reports), 2)
                self.assertTrue(all(json.loads(p.read_text(encoding="utf-8"))['actual']['versionCode'] == '2038' for p in reports))
        workflow = (contract.ROOT / '.github/workflows/release-package.yml').read_text(encoding="utf-8")
        self.assertIn('            build/android-release-contract/', workflow)

    @isolate_installer_tools()
    def test_every_split_requires_all_four_native_libraries(self):
        package = 'com.example.test'
        resources = resource_dump(package)
        with tempfile.TemporaryDirectory() as directory:
            for abi in ('armeabi-v7a', 'arm64-v8a', 'x86_64'):
                apk = Path(directory) / f'client-android-{abi}.apk'
                for missing in ('libapp.so', 'libflutter.so', 'libclash.so', 'librust_api.so'):
                    with zipfile.ZipFile(apk, 'w') as archive:
                        write_installer_libraries(archive, abi, missing=missing)
                        archive.writestr('classes.dex', '\0'.join('com.follow.clash/' + s for s in contract.CHANNELS) + '\0')
                    with self.subTest(abi=abi, missing=missing), self.assertRaisesRegex(ValueError, 'library'):
                        contract.verify(apk, 38, package, 'aapt', badging=f"package: name='{package}' versionCode='1000038'",
                                        resources_dump=resources)

    @isolate_installer_tools()
    def test_ci_requires_one_correctly_labelled_apk_per_arm_abi(self):
        arm, arm64, x64 = 'armeabi-v7a', 'arm64-v8a', 'x86_64'
        package = 'com.cloud.app.omofly'

        # (filename ABI, AOT directories, additional library directory/machine)
        good = (arm, [arm], None)
        other = (arm64, [arm64], None)
        for first, second, passed in [
                (good, other, [True, True]),
                ((arm, [arm64], None), (arm64, [arm], None), [False, False]),
                ((arm, [arm64], None), other, [False, True]),
                ((arm, [arm, arm64], None), other, [False, True]),
                ((arm, [arm], (x64, x64)), other, [False, True]),
                ((arm, [arm], (arm, arm64)), other, [False, True]),
                (other, other, [False, False]),
                ((x64, [x64], None), other, [False, True]),
                (('unknown', [arm], None), other, [False, True])]:
            with self.subTest(first=first, second=second), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / 'build').mkdir()
                (root / 'dist').mkdir()
                aapt = fake_android_tools(release_inputs(root, package), package)
                for i, (label, abis, extra) in enumerate((first, second)):
                    apk = root / 'dist' / f'client-{i}-android-{label}.apk'
                    with zipfile.ZipFile(apk, 'w') as archive:
                        for abi in abis:
                            write_installer_libraries(archive, abi)
                        if extra:
                            archive.writestr(f'lib/{extra[0]}/libextra.so', installer_aot(extra[1]))
                        archive.writestr('classes.dex', '\0'.join('com.follow.clash/' + s for s in contract.CHANNELS) + '\0')
                with mock.patch.object(contract, 'ROOT', root), \
                     mock.patch.object(contract, 'find_aapt', return_value='aapt'), \
                     mock.patch.object(contract.subprocess, 'run', side_effect=aapt):
                    if all(passed):
                        contract.main()
                    else:
                        with self.assertRaises(ValueError):
                            contract.main()
                reports = sorted((root / 'build/android-release-contract').glob('*.json'))
                self.assertEqual([json.loads(p.read_text(encoding='utf-8'))['passed'] for p in reports], passed)

    @isolate_installer_tools()
    def test_ci_corrupt_apk_does_not_skip_other_package(self):
        a, b = 'a-armeabi-v7a.apk', 'b-arm64-v8a.apk'
        for brand in ['com.cloud.app.omofly', 'com.cloud.app.daishu']:
            for corrupt in [(), (a,), (b,), (a, b)]:
                with self.subTest(brand=brand, corrupt=corrupt), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    (root / 'build').mkdir()
                    (root / 'dist').mkdir()
                    aapt = fake_android_tools(release_inputs(root, brand), brand)
                    for name, abi in [(a, 'armeabi-v7a'), (b, 'arm64-v8a')]:
                        apk = root / 'dist' / name
                        if name in corrupt:
                            apk.write_bytes(b'corrupt ZIP')
                        else:
                            with zipfile.ZipFile(apk, 'w') as z:
                                write_installer_libraries(z, abi)
                                z.writestr('classes.dex', '\0'.join('com.follow.clash/' + s for s in contract.CHANNELS) + '\0')
                    with mock.patch.object(contract, 'ROOT', root), mock.patch.object(contract, 'find_aapt', return_value='aapt'), mock.patch.object(contract.subprocess, 'run', side_effect=aapt):
                        if corrupt:
                            with self.assertRaises(ApkArchiveError): contract.main()
                        else:
                            contract.main()
                    for name in [a, b]:
                        report = json.loads((root / 'build/android-release-contract' / (name + '.json')).read_text(encoding="utf-8"))
                        self.assertEqual(report['passed'], name not in corrupt)
                        self.assertEqual(report['scope'], 'android-contract')
                        if name in corrupt: self.assertEqual(report['failureType'], 'ApkArchiveError')

    @isolate_installer_tools()
    def test_compressed_payload_errors_continue_and_recover(self):
        a, b = 'a-arm64-v8a.apk', 'b-armeabi-v7a.apk'
        for brand in ['com.cloud.app.omofly', 'com.cloud.app.daishu']:
            for mode, cause in [('deflate', 'error'), ('crc', 'BadZipFile'), ('unsupported', 'NotImplementedError'), ('encrypted', 'RuntimeError')]:
                for target in ['classes.dex', 'lib/arm64-v8a/libapp.so']:
                    with self.subTest(brand=brand, mode=mode, target=target), tempfile.TemporaryDirectory() as directory:
                        root = Path(directory)
                        (root / 'build').mkdir()
                        (root / 'dist').mkdir()
                        aapt = fake_android_tools(release_inputs(root, brand), brand)
                        for name, abi in [(a, 'arm64-v8a'), (b, 'armeabi-v7a')]:
                            with zipfile.ZipFile(root / 'dist' / name, 'w', compression=zipfile.ZIP_DEFLATED) as z:
                                write_installer_libraries(z, abi)
                                z.writestr('classes.dex', '\0'.join('com.follow.clash/' + x for x in contract.CHANNELS) + '\0')
                        first = root / 'dist' / a
                        original = first.read_bytes()
                        corrupt_zip_entry(first, target, mode)
                        # Verify the fault uses actual archive/decompression code.
                        with self.assertRaises(ApkArchiveError) as fault:
                            with ApkArchive(first) as archive: archive.read(target)
                        self.assertEqual(type(fault.exception.__cause__).__name__, cause)
                        with mock.patch.object(contract, 'ROOT', root), mock.patch.object(contract, 'find_aapt', return_value='aapt'), mock.patch.object(contract.subprocess, 'run', side_effect=aapt):
                            with self.assertRaises(ApkArchiveError): contract.main()
                            reports = root / 'build/android-release-contract'
                            self.assertFalse(json.loads((reports / (a + '.json')).read_text(encoding="utf-8"))['passed'])
                            self.assertTrue(json.loads((reports / (b + '.json')).read_text(encoding="utf-8"))['passed'])
                            first.write_bytes(original)
                            contract.main()
                            for name in [a + '.json', b + '.json']:
                                report = json.loads((reports / name).read_text(encoding="utf-8"))
                                self.assertTrue(report['passed'])
                                self.assertNotIn('failureType', report)

    def test_archive_boundary_does_not_swallow_caller_errors(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'valid.apk'
            with zipfile.ZipFile(path, 'w') as archive: archive.writestr('x', b'x')
            error = RuntimeError('caller bug')
            with self.assertRaises(RuntimeError) as caught:
                with ApkArchive(path): raise error
            self.assertIs(caught.exception, error)

    def test_each_resource_family_missing_wrong_package_and_spec_only(self):
        for package in ['com.cloud.app.omofly','com.cloud.app.daishu']:
            good=resource_dump(package)
            self.assertEqual(contract.verify_crisp_resources(good,package),81)
            for family in ['color','dimen','drawable','raw','string','style','xml']:
                bad='\n'.join(line for line in good.splitlines() if ':'+family+'/' not in line)
                with self.subTest(package=package,family=family),self.assertRaises(ValueError):
                    contract.verify_crisp_resources(bad,package)
            for bad in [good.replace(package,'wrong.package'),good.replace('resource ','spec resource '),
                        good.replace('t=0x12','t=0x00').replace('<bag>','<null>'),
                        good.replace('color/crisp_sdk_blue_crisp:', 'color/crisp_sdk_blue_crisp_suffix:'),
                        __import__('re').sub(r'resource 0x[0-9a-f]+', 'resource 0x00000000', good), '']:
                with self.assertRaises(ValueError):contract.verify_crisp_resources(bad,package)
            # A zero scalar in the synthetic resource table is valid.
            self.assertIn('color/crisp_sdk_blue_crisp: t=0x12 d=0x00000000',good)
            self.assertIn('style/Theme.Crisp.SDK:',good)

    def test_null_references_and_legitimate_zero_values(self):
        for kind in [0x10,0x11,0x12,0x1c,0x1d,0x1e,0x1f,0x03]:
            self.assertTrue(contract.resource_value_is_usable(f't=0x{kind:02x} d=0x00000000'))
        for kind in [1,2,7,8]:
            self.assertTrue(contract.resource_value_is_usable(f't=0x{kind:02x} d=0x0106000d'))
        for package in ['com.cloud.app.omofly','com.cloud.app.daishu']:
            good=resource_dump(package)
            original=next(line for line in good.splitlines() if ':color/crisp_sdk_blue_crisp:' in line)
            for kind,data in [(0,0),(0,1),(1,0),(2,0),(7,0),(8,0)]:
                wrong=original.replace('t=0x12 d=0x00000000',f't=0x{kind:02x} d=0x{data:08x}')
                for candidate in [good.replace(original,wrong), good+'\n'+wrong, wrong+'\n'+good]:
                    with self.subTest(package=package,kind=kind,data=data),self.assertRaisesRegex(ValueError,'color/crisp_sdk_blue_crisp'):
                        contract.verify_crisp_resources(candidate,package)
            self.assertEqual(contract.verify_crisp_resources(good,package),81)

    def test_application_alias_chains(self):
        for package in ['com.cloud.app.omofly','com.cloud.app.daishu']:
            good=resource_dump(package)
            original=next(line for line in good.splitlines() if ':color/crisp_sdk_blue_crisp:' in line)
            alias=original.replace('t=0x12 d=0x00000000','t=0x01 d=0x7fef0001')
            base=good.replace(original,alias)
            def entry(identifier,value):
                return f'\n resource 0x{identifier:08x} {package}:bool/test_alias_{identifier:x}: {value}'
            for value in ['t=0x12 d=0x00000000','t=0x12 d=0xffffffff','t=0x1c d=0x00000000','t=0x01 d=0x0106000d']:
                self.assertEqual(contract.verify_crisp_resources(base+entry(0x7fef0001,value),package),81)
            for extra in ['',entry(0x7fef0001,'t=0x01 d=0x00000000'),
                          entry(0x7fef0001,'t=0x00 d=0x00000001'),
                          entry(0x7fef0001,'t=0x01 d=0x7fef0001'),
                          entry(0x7fef0001,'t=0x01 d=0x7fef0002')+entry(0x7fef0002,'t=0x01 d=0x7fef0001')]:
                with self.subTest(package=package,extra=extra),self.assertRaisesRegex(ValueError,'color/crisp_sdk_blue_crisp'):
                    contract.verify_crisp_resources(base+extra,package)
            # A second resource configuration cannot conceal the null target.
            mixed=entry(0x7fef0001,'t=0x12 d=0x00000000')+entry(0x7fef0001,'t=0x01 d=0x00000000')
            with self.assertRaises(ValueError):contract.verify_crisp_resources(base+mixed,package)
            # Unreachable application resources are outside this contract.
            self.assertEqual(contract.verify_crisp_resources(good+entry(0x7fef9999,'t=0x01 d=0x00000000'),package),81)
            colors=[line for line in good.splitlines() if ':color/' in line][:2]
            shared=good
            for color in colors:shared=shared.replace(color,color.replace('t=0x12 d=0x00000000','t=0x01 d=0x7fef0001'))
            self.assertEqual(contract.verify_crisp_resources(shared+entry(0x7fef0001,'t=0x1c d=0x00000000'),package),81)
            # Long chains finish without recursion limits.
            chain=''.join(entry(n,f't=0x07 d=0x{n+1:08x}') for n in range(0x7fef0001,0x7fef0501))
            chain+=entry(0x7fef0501,'t=0x12 d=0x00000000')
            self.assertEqual(contract.verify_crisp_resources(base+chain,package),81)
            chain_bad=chain.replace('t=0x12 d=0x00000000','t=0x01 d=0x00000000')
            with self.assertRaises(ValueError):contract.verify_crisp_resources(base+chain_bad,package)

    def test_day_night_fallback_and_real_cycles(self):
        for package in ['com.cloud.app.omofly','com.cloud.app.daishu']:
            good=resource_dump(package)
            original=next(line for line in good.splitlines() if ':color/crisp_sdk_blue_crisp:' in line)
            root_id=int(original.split()[1],16)
            def row(identifier,name,value):return f'\n resource 0x{identifier:08x} {package}:bool/{name}: {value}'
            root_ref=original.replace('t=0x12 d=0x00000000','t=0x01 d=0x7fef0001')
            helper_false=row(0x7fef0001,'xb_cross','t=0x12 d=0x00000000')
            helper_ref=row(0x7fef0001,'xb_cross',f't=0x01 d=0x{root_id:08x}')
            helper_true=row(0x7fef0001,'xb_cross','t=0x12 d=0xffffffff')
            helper_null=row(0x7fef0001,'xb_cross','t=0x01 d=0x00000000')
            for default_helper in [helper_ref,helper_null,helper_false]:
                text='config (default):\n'+good+default_helper+'\nconfig night-v8:\n'+root_ref+helper_true
                self.assertEqual(contract.verify_crisp_resources(text,package),81)
            # Default source keeps the NIGHT context when resolving its target.
            text='config (default):\n'+good.replace(original,root_ref)+helper_false+'\nconfig night-v8:\n'+helper_true
            self.assertEqual(contract.verify_crisp_resources(text,package),81)
            # A night source can fall back to a default target.
            text='config (default):\n'+good+helper_false+'\nconfig night-v8:\n'+root_ref
            self.assertEqual(contract.verify_crisp_resources(text,package),81)
            for bad in [helper_ref,helper_null]:
                text='config (default):\n'+good+helper_false+'\nconfig night-v8:\n'+root_ref+bad
                with self.assertRaisesRegex(ValueError,'color/crisp_sdk_blue_crisp'):contract.verify_crisp_resources(text,package)
            text='config (default):\n'+good+helper_null+'\nconfig night-v8:\n'+root_ref
            with self.assertRaises(ValueError):contract.verify_crisp_resources(text,package)

    def test_configuration_priorities_versions_and_uncertain_qualifiers(self):
        context=dict(direction='rtl',orientation='land',night=True,version=31)
        values={'(default)':'t=0x12 d=0x0','night-v8':'t=0x01 d=0x7f010001','ldrtl-v17':'t=0x01 d=0x7f010002'}
        self.assertIn('7f010002',contract.select_resource_value(values,context))
        self.assertIn('7f010001',contract.select_resource_value(values,{**context,'direction':'ltr'}))
        self.assertEqual(contract.select_resource_value({'(default)':'t=0x12 d=0x0','v35':'t=0x01 d=0x0'},context),'t=0x12 d=0x0')
        self.assertIsNone(contract.select_resource_value({'night-v8':'t=0x01 d=0x7f010001','v35':'t=0x12 d=0x0'}, {**context,'night':False}))
        self.assertIsNone(contract.select_resource_value({'night-v8':'t=0x12 d=0x0'}, {**context,'night':False}))
        self.assertIsNone(contract.select_resource_value({'v35':'t=0x12 d=0x0'},context))
        self.assertEqual(contract.select_resource_value({'mdpi-v4':'t=0x03 d=0x1','xhdpi-v4':'t=0x03 d=0x2'},context),'t=0x03 d=0x1')
        self.assertIsNone(contract.select_resource_value({'anydpi-v35':'t=0x03 d=0x1'},context))
        with self.assertRaises(contract.ResourceConfigurationUncertain):
            contract.select_resource_value({'(default)':'t=0x12 d=0x0','ar':'t=0x01 d=0x0'},context)
        self.assertEqual(contract.select_resource_value({'(default)':'t=0x12 d=0x0','ar':'t=0x12 d=0x1'},context),'t=0x12 d=0x0')

    def test_exact_runtime_names_not_just_r_identifiers(self):
        pairs=[(key,value) for key,value in contract.CRISP_CONTRACT['resources'].items() if key.split('/')[1]!=value]
        self.assertEqual(len(pairs),17)
        for package in ['com.cloud.app.omofly','com.cloud.app.daishu']:
            good=resource_dump(package)
            for identifier,runtime in pairs:
                kind,canonical=identifier.split('/')
                token=kind+'/'+runtime+':'
                for wrong in [canonical,runtime.replace('.', '_',1)]:
                    with self.subTest(package=package,identifier=identifier,wrong=wrong),self.assertRaises(ValueError):
                        contract.verify_crisp_resources(good.replace(token,kind+'/'+wrong+':'),package)
                missing='\n'.join(line for line in good.splitlines() if token not in line)
                with self.assertRaises(ValueError):contract.verify_crisp_resources(missing,package)
            self.assertEqual(contract.verify_crisp_resources(good,package),81)

    def test_mapping_rejects_invalid_schema_and_inconsistent_names(self):
        for mapping in [[],{}, {'bool/crisp_is_rtl':'different_name'}, {'bool/crisp_is_rtl':'crisp_is_rtl/extra'}]:
            with self.assertRaises(ValueError):contract.validate_crisp_contract(dict(contract.CRISP_CONTRACT,resources=mapping))
        with self.assertRaises(ValueError):contract.validate_crisp_contract({'schema_version':1,'resources':{'bool/crisp_is_rtl':'crisp_is_rtl'}})

    def test_inventory_uses_source_names_and_rejects_ambiguous_mapping(self):
        with tempfile.TemporaryDirectory() as tmp:
            aar=Path(tmp)/'fixture.aar'
            def make(xml):
                with zipfile.ZipFile(aar,'w') as z:
                    z.writestr('R.txt','int string crisp_test_1_5 0x0\n')
                    z.writestr('res/values/values.xml',xml)
                return hashlib.sha256(aar.read_bytes()).hexdigest()
            digest=make('<resources><string name="crisp_test_1.5">value</string></resources>')
            self.assertEqual(inventory(aar,digest),{'string/crisp_test_1_5':'crisp_test_1.5'})
            with self.assertRaisesRegex(ValueError,'checksum'):inventory(aar,'0'*64)
            for xml in ['<resources />','<resources><string name="crisp_test_1.5">a</string><string name="crisp_test_1_5">b</string></resources>']:
                digest=make(xml)
                with self.assertRaisesRegex(ValueError,'Missing or ambiguous'):inventory(aar,digest)

    def test_sdk_pin_matches_resource_inventory(self):
        gradle=(contract.ROOT/'plugins/crisp_chat/android/build.gradle').read_text(encoding="utf-8")
        self.assertIn('im.crisp:crisp-sdk:'+contract.CRISP_CONTRACT['sdk_version'],gradle)
        self.assertIn('xml/crisp_sdk_file_paths',contract.CRISP_CONTRACT['resources'])
        self.assertEqual(len(contract.CRISP_CONTRACT['resources']),len(set(contract.CRISP_CONTRACT['resources'])))

    def test_chatbox_requires_the_web_bundle_in_both_apks(self):
        paths = contract.CRISP_CONTRACT['web_assets']
        self.assertEqual(len(paths), 565)
        archive = mock.Mock()
        archive.namelist.return_value = paths
        archive.read.return_value = b'fixture'
        contract.verify_crisp_web_assets(archive)
        for altered in [paths[1:], paths + paths[:1], []]:
            archive.namelist.return_value = altered
            with self.assertRaises(ValueError):
                contract.verify_crisp_web_assets(archive)
        archive.namelist.return_value = paths
        archive.read.side_effect = lambda name: b'' if name.endswith('/index.html') else b'fixture'
        with self.assertRaises(ValueError):
            contract.verify_crisp_web_assets(archive)

if __name__=='__main__':unittest.main()
