"""Lightweight source invariants; native focus probes are explicit opt-in tests."""
import hashlib
import json
import os
import platform
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT=Path(__file__).resolve().parents[2]
PLUGIN = ROOT / 'plugins/xboard_desktop'
FOCUS = ROOT / 'tool/test/fixtures/crisp_focus'


def flutter_engine(host):
    """Use the host's existing desktop SDK cache, never run Flutter or a build hook."""
    if os.environ.get('FLUTTER_ROOT'):
        sdk = Path(os.environ['FLUTTER_ROOT']).resolve()
    else:
        flutter = shutil.which('flutter')
        if not flutter:
            raise RuntimeError('Set FLUTTER_ROOT to a prepared desktop Flutter SDK')
        sdk = Path(flutter).resolve().parents[1]
    machine = os.environ.get('VSCMD_ARG_TGT_ARCH') if host == 'windows' else None
    arch = {'amd64': 'x64', 'x86_64': 'x64', 'aarch64': 'arm64'}
    machine = (machine or platform.machine()).lower()
    engine = sdk / 'bin/cache/artifacts/engine' / f'{host}-{arch.get(machine, machine)}'
    if not engine.is_dir():
        raise RuntimeError(f'Missing desktop Flutter engine cache: {engine}')
    return engine


class CrispCompatibilityTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('javac') and shutil.which('java'), 'JDK required for the Android owner fixture')
    def test_android_owner_isolated_across_switch_reset_and_failure(self):
        source = ROOT/'plugins/crisp_chat/android/src/xb/java/com/alaminkarno/flutter_crisp_chat/CrispOwner.java'
        probe = ROOT/'tool/test/fixtures/crisp_android/CrispOwnerProbe.java'
        with tempfile.TemporaryDirectory(prefix='crisp-owner-') as tmp:
            subprocess.run(['javac', '-encoding', 'UTF-8', '-d', tmp, str(source), str(probe)], check=True, timeout=30)
            subprocess.run(['java', '-cp', tmp, 'com.alaminkarno.flutter_crisp_chat.CrispOwnerProbe'],
                           check=True, timeout=30)

    def test_mobile_source_matches_original_archive(self):
        root=ROOT/'plugins/crisp_chat'
        expected=json.loads((root/'upstream-mobile-sha256.json').read_text(encoding="utf-8"))
        # 3.x uses a separate Java source set. Keep the 2.x sources and iOS
        # byte-identical and verify every fork-owned Android file separately.
        fork=json.loads((root/'android-bridge-sha256.json').read_text(encoding='utf-8'))
        self.assertEqual(set(fork), {
            'android/build.gradle', 'android/src/main/AndroidManifest.xml',
            'android/src/main/res/raw/xb_crisp_keep.xml',
            'android/src/xb/java/com/alaminkarno/flutter_crisp_chat/CrispOwner.java',
            'android/src/xb/java/com/alaminkarno/flutter_crisp_chat/FlutterCrispChatPlugin.java',
        })
        expected.update(fork)
        actual={}
        for folder in ('android','ios'):
            for p in (root/folder).rglob('*'):
                if not p.is_file(): continue
                name=p.relative_to(root).as_posix()
                data=p.read_bytes()
                if name == 'android/build.gradle':
                    self.assertEqual(data.count(b"im.crisp:crisp-sdk:3.0.2"),1)
                    self.assertIn(b"main.java.setSrcDirs(['src/xb/java'])", data)
                actual[name]=hashlib.sha256(data).hexdigest()
        self.assertEqual(actual,expected)

    def test_pinned_dependency_and_retired_title_engine(self):
        self.assertIn('desktop_webview_window: 0.4.0',(ROOT/'pubspec.yaml').read_text(encoding="utf-8"))
        self.assertIn('desktop_webview_window: 0.4.0',(ROOT/'plugins/crisp_chat/pubspec.yaml').read_text(encoding="utf-8"))
        self.assertNotIn('runWebViewTitleBarWidget',(ROOT/'lib/main.dart').read_text(encoding="utf-8"))
        self.assertNotIn('$<TARGET_FILE:Webview2>',(ROOT/'windows/CMakeLists.txt').read_text(encoding="utf-8"))

    def test_focus_plugin_matches_generated_registration(self):
        def text(path):
            return path.read_text(encoding='utf-8')

        self.assertRegex(text(ROOT/'pubspec.yaml'), r'(?m)^  xboard_desktop:\n    path: plugins/xboard_desktop$')
        driver = text(ROOT/'lib/xboard/services/crisp_chat_driver.dart')
        self.assertIn("import 'package:xboard_desktop/xboard_desktop.dart';", driver)
        self.assertIn('focusWindow ?? XboardDesktop.focusBorrowedWindow', driver)
        bridge = text(PLUGIN/'lib/xboard_desktop.dart')
        self.assertIn("MethodChannel('xboard/desktop')", bridge)
        self.assertRegex(bridge, r"invokeMethod<bool>\(\s*'focusBorrowedWindow',\s*handle,?\s*\)")
        self.assertIn("MethodChannel('xboard/desktop/startup')", bridge)
        manifest = text(PLUGIN/'pubspec.yaml')
        self.assertIn('name: xboard_desktop', manifest.splitlines())
        for host, plugin_class, source, registration in (
            ('linux', 'XboardDesktopPlugin', 'linux/xboard_desktop_plugin.cc',
             'xboard_desktop_plugin_register_with_registrar'),
            ('windows', 'XboardDesktopPluginCApi', 'windows/xboard_desktop_plugin_c_api.cpp',
             'XboardDesktopPluginCApiRegisterWithRegistrar'),
            ('macos', 'XboardDesktopPlugin', 'macos/xboard_desktop/Sources/xboard_desktop/XboardDesktopPlugin.swift',
             'XboardDesktopPlugin.register'),
        ):
            with self.subTest(host=host):
                self.assertRegex(manifest, rf'(?m)^      {host}:\n        pluginClass: {plugin_class}$')
                native = text(PLUGIN/source)
                self.assertIn('"xboard/desktop"', native)
                self.assertIn('"xboard/desktop/startup"', native)
                self.assertIn('"listen"', native)
                self.assertIn('"cancel"', native)
                self.assertIn('"focusBorrowedWindow"', native)
                if host == 'macos':
                    generated = text(ROOT/'macos/Flutter/GeneratedPluginRegistrant.swift')
                    self.assertIn('import xboard_desktop', generated)
                    self.assertIn(f'class {plugin_class}:', native)
                    self.assertIn('static func register(with ', native)
                    call = f'{registration}(with: registry.registrar(forPlugin: "{plugin_class}"))'
                else:
                    folder = ROOT/host/'flutter'
                    generated = text(folder/'generated_plugin_registrant.cc')
                    cmake = text(folder/'generated_plugins.cmake')
                    self.assertRegex(cmake, r'list\(APPEND\s+FLUTTER_PLUGIN_LIST\s+[^)]*\bxboard_desktop\b')
                    self.assertIn(f'"{Path(source).name}"', text(PLUGIN/host/'CMakeLists.txt'))
                    header = f'xboard_desktop/{Path(source).stem}.h'
                    self.assertIn(f'#include <{header}>', generated)
                    self.assertIn(registration+'(', text(PLUGIN/host/'include'/header))
                    self.assertIn(registration+'(', native)
                    if host == 'linux':
                        call = ('xboard_desktop_registrar = '
                                f'fl_plugin_registry_get_registrar_for_plugin(registry, "{plugin_class}"); '
                                f'{registration}(xboard_desktop_registrar);')
                    else:
                        call = f'{registration}(registry->GetRegistrarForPlugin("{plugin_class}"));'
                self.assertIn(''.join(call.split()), ''.join(generated.split()))

    def test_startup_signal_names_match_the_owning_host(self):
        def source(name):
            return (ROOT / name).read_text(encoding='utf-8')
        windows = source('plugins/rust_api/rust/src/window/windows/mod.rs')
        self.assertIn('if !emit(WindowSignal::Activate)', windows)
        self.assertIn(r'"xboard.desktop.startup.activate\0"', windows)
        self.assertIn('L"xboard.desktop.startup.activate"',
                      source('plugins/xboard_desktop/windows/xboard_desktop_plugin_c_api.cpp'))
        for path in ('linux/runner/my_application.cc', 'plugins/rust_api/rust/src/window/linux.rs',
                     'plugins/xboard_desktop/linux/xboard_desktop_plugin.cc'):
            self.assertIn('"activate-window"', source(path))
        for path in ('macos/Runner/AppDelegate.swift', 'plugins/rust_api/rust/src/window/macos/mod.rs',
                     'plugins/xboard_desktop/macos/xboard_desktop/Sources/xboard_desktop/XboardDesktopPlugin.swift'):
            self.assertIn('"FlClashApplicationReopen"', source(path))
            self.assertIn('"FlClashApplicationShouldTerminate"', source(path))

    def test_repository_text_is_explicit_utf8_under_legacy_locale(self):
        original = Path.read_text
        def legacy_read(path, encoding=None, errors=None):
            return original(path, encoding=encoding or 'cp1252', errors=errors)
        # Exercise the same production test entry, not just an encoding literal.
        with mock.patch.object(Path, 'read_text', legacy_read):
            self.test_mobile_source_matches_original_archive()
            self.test_pinned_dependency_and_retired_title_engine()
            self.test_focus_plugin_matches_generated_registration()
        # Fixed fixture guarantees a CP1252 failure independently of comments
        # in the production pubspec. Run the actual checker on that fixture.
        with tempfile.TemporaryDirectory(prefix='crisp-encoding-') as temp:
            fixture = Path(temp)
            for name, content in {
                'pubspec.yaml': 'desktop_webview_window: 0.4.0\n# 中文”\n',
                'plugins/crisp_chat/pubspec.yaml': 'desktop_webview_window: 0.4.0\n',
                'lib/main.dart': '// fixture\n',
                'windows/CMakeLists.txt': '# fixture\n',
            }.items():
                path = fixture/name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content, encoding='utf-8')
            with mock.patch.dict(self.test_pinned_dependency_and_retired_title_engine.__globals__, ROOT=fixture):
                with mock.patch.object(Path, 'read_text', legacy_read):
                    self.test_pinned_dependency_and_retired_title_engine()
                # Negative control: reproduce the old default-code-page read.
                with self.assertRaises(UnicodeDecodeError):
                    legacy_read(fixture/'pubspec.yaml')

    @unittest.skipUnless(os.environ.get('XBOARD_NATIVE_FOCUS_TEST') == '1','native focus test requires an explicitly authorized test host')
    @unittest.skipUnless(sys.platform in ('linux', 'win32'), 'GTK and Win32 probes only')
    def test_real_window_focus_rejects_invalid_and_destroyed_handles(self):
        with tempfile.TemporaryDirectory(prefix='crisp-focus-') as temp:
            def run(command, **env):
                result = subprocess.run(command, cwd=temp, env={**os.environ, **env},
                                        capture_output=True, text=True, encoding='utf-8',
                                        errors='replace', timeout=180)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                return result.stdout

            if sys.platform == 'linux':
                engine = flutter_engine('linux')
                gtk = run(['pkg-config', '--cflags', '--libs', 'gtk+-3.0'])
                run(['c++', '-std=c++17', '-DFLUTTER_PLUGIN_IMPL', f'-I{engine}',
                     f'-I{PLUGIN/"linux"}', FOCUS/'linux.cc', f'-L{engine}',
                     f'-Wl,-rpath,{engine}', '-lflutter_linux_gtk', *shlex.split(gtk),
                     '-o', 'focus'])
                output = run(['xvfb-run', '-a', './focus'], GDK_BACKEND='x11',
                             G_DEBUG='fatal-criticals')
            else:
                engine = flutter_engine('windows')
                wrapper = engine/'cpp_client_wrapper'
                run(['cl', '/nologo', '/std:c++17', '/EHsc', '/utf-8', '/TP',
                     '/DNOMINMAX', '/DFLUTTER_PLUGIN_IMPL', f'/I{FOCUS/"windows"}',
                     f'/I{PLUGIN/"windows/include"}', f'/I{engine}', f'/I{wrapper/"include"}',
                     FOCUS/'windows.cc', PLUGIN/'windows/xboard_desktop_plugin_c_api.cpp',
                     wrapper/'core_implementations.cc', wrapper/'standard_codec.cc',
                     '/Fe:focus.exe', '/link', engine/'flutter_windows.dll.lib', 'user32.lib'])
                output = run([Path(temp)/'focus.exe'], PATH=f'{engine}{os.pathsep}{os.environ["PATH"]}')
            self.assertIn('crisp focus controls passed', output)

if __name__=='__main__':unittest.main(verbosity=2)
