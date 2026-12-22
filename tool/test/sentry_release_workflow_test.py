#!/usr/bin/env python3
"""Execute release workflow shell blocks with stubs; never build the client."""
import json
import os
import plistlib
from pathlib import Path
import re
import shutil
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


WORKFLOW = Path(__file__).resolve().parents[2] / ".github/workflows/release-package.yml"
sys.path.insert(0, str(WORKFLOW.parents[2]))
sys.path.insert(0, str(WORKFLOW.parents[2] / 'tool'))
from release_host import resolve_bash


def step_script(name):
    return script_after_marker("      - name: " + name)


def script_after_marker(marker):
    lines = WORKFLOW.read_text(encoding="utf-8").splitlines()
    begin = lines.index(marker) + 1
    end = next((index for index in range(begin, len(lines))
                if lines[index].startswith("      - ")), len(lines))
    for index in range(begin, end):
        inline = re.fullmatch(r"\s*run: (?!\|)(.+)", lines[index])
        if inline:
            return inline.group(1)
        match = re.fullmatch(r"(\s*)run: \|", lines[index])
        if match:
            width = len(match.group(1)) + 2
            body = []
            for line in lines[index + 1:end]:
                if line.strip() and len(line) - len(line.lstrip()) < width:
                    break
                body.append(line[width:] if line.strip() else "")
            return "\n".join(body)
    raise AssertionError("Missing executable workflow step: " + marker)


REQUIRED_BRAND_TESTS = frozenset({
    "tool/test/system_icon_git_checkout_test.dart",
    "tool/test/windows_installer_metadata_test.dart",
    "tool/test/inject_desktop_brand_test.dart",
})


def flutter_test_commands(script):
    """Check simple test invocations, not a fixed spelling of the whole command.

    This intentionally accepts no shell control flow or test-name filters:
    quoting, comments, continuations, order and extra test files are supported.
    Bash execution/failure propagation is verified independently below.
    """
    commands = []
    for line in script.replace("\\\r\n", "").replace("\\\n", "").splitlines():
        try:
            args = shlex.split(line, comments=True)
        except ValueError as error:
            raise AssertionError("Invalid test command quoting") from error
        if not args or args == ["set", "-euo", "pipefail"]:
            continue
        if args[:2] == ["python", "tool/flutter_check.py"]:
            args = ["flutter", "test", *args[2:]]
        if args[:2] != ["flutter", "test"] or "--no-pub" not in args[2:]:
            raise AssertionError("Expected flutter test --no-pub")
        # Accept additive file/format changes, but never silently permit `|| true`,
        # command substitution, filtering away required tests, or background jobs.
        files = []
        index = 2
        while index < len(args):
            value = args[index]
            if value == "--no-pub":
                pass
            elif value == "--reporter":
                index += 1
                if index >= len(args) or args[index] not in {"expanded", "compact", "json", "github"}:
                    raise AssertionError("Unsupported test reporter")
            elif value.startswith("--reporter=") and value.split("=", 1)[1] in {"expanded", "compact", "json", "github"}:
                pass
            elif re.fullmatch(r"(?:\./)?(?:tool/)?test/[A-Za-z0-9_./-]+_test\.dart", value):
                if ".." in value.split("/"):
                    raise AssertionError("Test path escapes repository")
                files.append(value.removeprefix("./"))
            else:
                raise AssertionError("Unexpected shell operator, filter or test argument")
            index += 1
        if not files:
            raise AssertionError("Explicit test files required")
        commands.append(args)
    actual = {a.removeprefix("./") for command in commands for a in command}
    if not REQUIRED_BRAND_TESTS <= actual:
        raise AssertionError("Required brand regression omitted")
    return commands


class EvidenceRetryContractTest(unittest.TestCase):
    def test_retry_preserves_paths_and_final_failure(self):
        source = WORKFLOW.read_text(encoding='utf-8')
        first = source.split('      - name: Preserve safe Sentry symbol evidence\n', 1)[1].split('      - name:', 1)[0]
        second = source.split('      - name: Retry safe Sentry symbol evidence after upload failure\n', 1)[1].split('      - name:', 1)[0]
        self.assertIn('id: symbol_evidence', first)
        self.assertIn('continue-on-error: true', first)
        self.assertIn("always() && !cancelled() && steps.symbol_evidence.outcome == 'failure'", second)
        self.assertNotIn('continue-on-error:', second)
        self.assertIn('overwrite: true', second)
        paths = lambda block: block.split('          path: |\n', 1)[1].split('          overwrite:', 1)[0].split('          if-no-files-found:', 1)[0]
        self.assertEqual(paths(first), paths(second))
        self.assertIn('build/sentry-symbols-evidence.json', paths(second))


class ReleaseWorkflowStructureTests(unittest.TestCase):
    def test_formal_launcher_gate_runs_real_tools_after_dependencies(self):
        workflow=WORKFLOW.read_text(encoding='utf-8')
        start=workflow.index('name: Check build tool encoding and launchers')
        block=workflow[start:workflow.index('      - name:',start)]
        self.assertLess(workflow.index('name: Client pub get'),start)
        self.assertLess(start,workflow.index('name: Check Rust Native Assets symbol handoff'))
        self.assertIn("XFLCLASH_REAL_LAUNCHER_TEST: '1'",block)
        self.assertEqual([shlex.split(line) for line in step_script('Check build tool encoding and launchers').splitlines()],
                         [['python','tool/test/native_release_migration_test.py'],['python','tool/test/native_launcher_test.py']])
        self.assertNotIn('continue-on-error',block)

    def test_android_go_link_gate_has_tools_and_precedes_flutter(self):
        workflow = WORKFLOW.read_text(encoding='utf-8')
        gate = workflow.index('name: Check Android Go symbol link contract')
        self.assertLess(workflow.index('name: Setup Go'), gate)
        self.assertLess(workflow.index('name: Bind pinned NDK environment (Android)'), gate)
        self.assertLess(gate, workflow.index('name: Setup Flutter (pinned)'))
        self.assertEqual(shlex.split(step_script('Check Android Go symbol link contract')),
                         ['python', 'tool/test/android_go_build_id_test.py'])
        block = workflow[gate:workflow.index('      - name:', gate)]
        self.assertIn("if: matrix.platform == 'android'", block)
        self.assertNotIn('continue-on-error', block)

    def test_fallback_checks_precede_compilation_and_symbol_upload(self):
        workflow = WORKFLOW.read_text(encoding='utf-8')
        before = workflow.index('name: Check fallback selection before brand injection')
        self.assertLess(before, workflow.index('name: Prepare flavor'))
        self.assertEqual(shlex.split(step_script('Check fallback selection before brand injection')),
                         ['python', 'tool/dart_package.py', 'test', 'tool/test/fallback_assets_test.dart'])
        after = workflow.index('name: Verify selected fallback assets')
        self.assertLess(workflow.index('name: Normalize artifact names'), after)
        self.assertLess(after, workflow.index('name: Prepare, audit and upload matching Sentry symbols'))
        self.assertIn('build/fallback-assets-evidence.json', workflow)

    def test_linux_and_macos_pin_python_before_packaging_tools(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        name = "      - name: Setup Python for packaging"
        start = workflow.index(name)
        end = workflow.index("      - name:", start + len(name))
        setup = workflow[start:end]
        self.assertNotIn("if:", setup)
        self.assertIn("uses: actions/setup-python@v5", setup)
        self.assertIn("python-version: '3.12'", setup)
        # The platform condition covers both Linux CPU targets; no architecture
        # exclusion can leave amd64 on Ubuntu 22.04's default interpreter.
        self.assertNotIn("matrix.arch", setup)
        verify = workflow.index("name: Verify packaging Python")
        verify_end = workflow.index("      - name:", verify)
        self.assertNotIn("if:", workflow[verify:verify_end])
        self.assertLess(start, verify)
        for marker in ("name: Setup Sentry CLI and verify symbol tooling",
                       "name: Install Linux package deps",
                       "name: Activate flutter_distributor",
                       "name: Check distributor cold-start entrypoint"):
            self.assertLess(verify, workflow.index(marker))

    def test_platform_source_is_ready_before_any_consumer(self):
        text=WORKFLOW.read_text(encoding='utf-8')
        start=text.index('name: Prepare pinned distributor source')
        self.assertLess(text.index('name: Setup Python for packaging'),start)
        for name in ('Check Windows runtime prerequisite rules','Check platform packager context'):
            self.assertLess(start,text.index('name: '+name))
        self.assertEqual(step_script('Prepare pinned distributor source').strip(),'python tool/checkout_distributor.py')

    def test_module_ci_also_prepares_standalone_tool_before_shared_gate(self):
        text=(WORKFLOW.parent/'xboard-ci.yml').read_text(encoding='utf-8')
        self.assertLess(text.index('run: python3 tool/checkout_distributor.py'),text.index('run: python3 tool/check_release_workflow.py'))

    def test_real_packager_checks_run_after_dependency_setup_and_activation(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        marker = "name: Check distributor cold-start entrypoint"
        self.assertLess(workflow.index("name: Client pub get"), workflow.index(marker))
        self.assertLess(workflow.index("name: Activate flutter_distributor"), workflow.index(marker))
        self.assertLess(workflow.index(marker), workflow.index("name: Package (flutter_distributor)"))
        command = shlex.split(step_script("Check distributor cold-start entrypoint").replace("${{ matrix.platform }}", "linux"))
        self.assertEqual(command, ['python', 'tool/distributor_preflight.py', 'cold', '--platform', 'linux'])
        self.assertIn('build/distributor-preflight/', workflow)

    def test_windows_checks_real_resource_checkout_before_brand_injection(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        marker = "      - name: Check brand resource checkout"
        start = workflow.index(marker)
        end = workflow.index("      - name:", start + len(marker))
        block = workflow[start:end]
        self.assertIn("if: matrix.platform == 'windows'", block)
        commands = flutter_test_commands(step_script("Check brand resource checkout"))
        self.assertTrue(commands)
        self.assertNotRegex(block, r"(?m)^\s*continue-on-error:")
        for path in REQUIRED_BRAND_TESTS:
            self.assertTrue((WORKFLOW.parents[2] / path).is_file())
        self.assertLess(workflow.index("name: Client pub get"), start)
        self.assertLess(start, workflow.index("name: Inject desktop branding"))
        self.assertLess(start, workflow.index("name: Package (flutter_distributor)"))
        self.assertTrue((WORKFLOW.parents[2] / "tool/test/system_icon_git_checkout_test.dart").is_file())

    def test_android_brand_gate_precedes_prepare_and_packaging(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        marker = "      - name: Check Android brand identity and task title"
        start = workflow.index(marker)
        end = workflow.index("      - name:", start + len(marker))
        block = workflow[start:end]
        self.assertIn("if: matrix.platform == 'android'", block)
        self.assertNotIn("continue-on-error:", block)
        script = step_script("Check Android brand identity and task title")
        commands = [shlex.split(line) for line in script.splitlines() if line.strip()]
        self.assertIn(["python", "tool/flutter_check.py", "--no-pub", "tool/test/android_brand_identity_test.dart", "test/xboard/config/application_title_test.dart"], commands)
        self.assertIn(["python", "tool/test/android_brand_identity_gradle_test.py"], commands)
        self.assertLess(workflow.index("name: Client codegen"), start)
        self.assertLess(start, workflow.index("name: Prepare flavor"))
        self.assertLess(start, workflow.index("name: Package (flutter_distributor)"))

    def test_windows_compiled_title_gate_precedes_brand_injection(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        marker = "      - name: Check Windows compiled title"
        start = workflow.index(marker)
        end = workflow.index("      - name:", start + len(marker))
        block = workflow[start:end]
        self.assertIn("if: matrix.platform == 'windows'", block)
        self.assertNotIn("continue-on-error:", block)
        self.assertEqual(shlex.split(step_script("Check Windows compiled title")),
                         ["python", "tool/test/windows_title_encoding_test.py"])
        self.assertLess(workflow.index("name: Client pub get"), start)
        self.assertLess(start, workflow.index("name: Inject desktop branding"))
        self.assertLess(start, workflow.index("name: Package (flutter_distributor)"))
        self.assertIn("            build/windows-title-preflight.json", workflow)

    def test_command_semantics_accept_additions_reordering_and_line_endings(self):
        paths = sorted(REQUIRED_BRAND_TESTS)
        samples = [
            "flutter test --no-pub " + " ".join(paths),
            'flutter  test --reporter expanded --no-pub ' + ' '.join('"'+p+'"' for p in reversed(paths)) + ' tool/test/extra_test.dart # extra allowed',
            "# comment\r\nflutter test --no-pub \\\r\n  " + " \\\r\n  ".join(paths),
            "set -euo pipefail\n" + "\n".join("flutter test --no-pub " + p for p in paths),
        ]
        for script in samples:
            with self.subTest(script=script):
                self.assertTrue(flutter_test_commands(script))

    def test_command_semantics_reject_missing_test_flag_and_failure_bypasses(self):
        base = "flutter test --no-pub " + " ".join(sorted(REQUIRED_BRAND_TESTS))
        bad = [base.replace(p, "") for p in REQUIRED_BRAND_TESTS]
        bad += [base.replace("--no-pub", ""), base + " || true", base + " ; exit 0",
                base + " &", "echo " + base, "# " + base, "false\n" + base,
                base + " --name only_one_test", base + " --exclude-tags all", base + " > /dev/null",
                base + " $(echo hidden)", base + " --help", base + " --list-tests"]
        for script in bad:
            with self.subTest(script=script), self.assertRaises(AssertionError):
                flutter_test_commands(script)

    def test_requested_targets_select_public_checks_before_reservation(self):
        from tool.release_request import TARGETS
        bash = resolve_bash()
        self.assertTrue(bash, 'Bash unavailable; Windows requires Git Bash, not WSL')
        resolve = script_after_marker('      - id: r')
        select = step_script('Select public prechecks for requested platforms')
        for target in TARGETS:
            with self.subTest(target=target), tempfile.TemporaryDirectory() as tmp:
                out = Path(tmp)/'outputs'
                env = dict(os.environ, TARGET=target, GITHUB_OUTPUT=out.as_posix())
                subprocess.run([bash, '--noprofile', '--norc', '-ec', resolve],
                               env=env, check=True, timeout=15)
                raw = out.read_text().strip().split('=', 1)[1]
                matrix = json.loads(raw)
                out.unlink()
                subprocess.run([sys.executable, '-c', select], env=dict(env, TARGET_MATRIX=raw),
                               check=True, timeout=15)
                actual = json.loads(out.read_text().strip().split('=', 1)[1])
                expected = [row for row in matrix if row['platform'] != 'macos']
                self.assertEqual(actual, expected or [{'os':'ubuntu-24.04', 'platform':'macos'}])

    def test_shared_preflight_blocks_matrix_and_is_not_duplicated_in_symbol_checks(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        setup = text.split("  setup:\n", 1)[1].split("  package:\n", 1)[0]
        package = text.split("  package:\n", 1)[1].split("    steps:\n", 1)[0]
        self.assertIn("needs: [setup, reserve, draft]", package)
        self.assertIn("  precheck:\n    needs: setup", setup)
        self.assertIn("  reserve:\n    needs: [setup, precheck]", setup)
        precheck = setup.split("  precheck:\n", 1)[1].split("  reserve:", 1)[0]
        self.assertNotRegex(precheck.split('    steps:', 1)[0], r'(?m)^    if:')
        self.assertNotIn('secrets.', precheck)
        self.assertIn('run: python tool/test/sentry_release_workflow_test.py ReleaseWorkflowStructureTests\n', precheck)
        self.assertIn('run: python tool/test/windows_architecture_test.py\n', precheck)
        for check in ('android_package_arguments_test.py', 'android_artifact_pipeline_test.py',
                      'linux_appimage_readback_test', 'verify_windows_installer.py --msys2-root'):
            self.assertIn(check, precheck)
        self.assertIn("  draft:\n    needs: [setup, reserve]", setup)
        self.assertIn("needs.reserve.outputs.build_number", package)
        self.assertNotIn("needs.setup.outputs.build_number", text)
        self.assertEqual(step_script("Reserve build number").strip(),
                         'python3 tool/release_build_number.py reserve --flavor "$FLAVOR"')
        self.assertNotIn("always()", package)
        self.assertNotIn("continue-on-error:", setup)
        self.assertNotRegex(setup.split("    steps:", 1)[0], r"(?m)^    if:")
        marker = "name: Check shared release contracts"
        gate_header = setup[setup.index(marker):setup.index("        run:", setup.index(marker))]
        self.assertNotRegex(gate_header, r"(?m)^\s*(if|continue-on-error):")
        self.assertLess(setup.index("name: Checkout selected source"), setup.index(marker))
        self.assertLess(setup.index(marker), setup.index("- id: r"))
        self.assertEqual(shlex.split(step_script("Check shared release contracts")),
                         ["python3", "tool/check_release_workflow.py"])
        self.assertNotIn("sentry_release_workflow_test.py", step_script("Setup Sentry CLI and verify symbol tooling"))
        structure = step_script("Check release workflow structure")
        self.assertEqual(shlex.split(structure), ["python", "tool/test/sentry_release_workflow_test.py", "ReleaseWorkflowStructureTests"])
        self.assertNotIn("__unittest_skip__", ReleaseWorkflowStructureTests.__dict__)



    def test_shared_gate_wiring_rejects_skipping_swallowing_and_detached_matrix(self):
        original = WORKFLOW.read_text(encoding="utf-8")
        mutations = [
            original.replace("    needs: setup", "    needs: []", 1),
            original.replace("    needs: [setup, precheck]", "    needs: setup", 1),
            original.replace("  setup:\n", "  setup:\n    if: false\n", 1),
            original.replace("  package:\n", "  package:\n    if: always()\n", 1),
            original.replace("      - name: Check shared release contracts\n", "      - name: Check shared release contracts\n        if: false\n", 1),
            original.replace("run: python3 tool/check_release_workflow.py", "run: python3 tool/check_release_workflow.py || true", 1),
            original.replace("run: python3 tool/check_release_workflow.py", "run: python3 tool/check_release_workflow.py\n        continue-on-error: true", 1),
        ]
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "workflow.yml"
            for index, text in enumerate(mutations):
                self.assertNotEqual(original, text)
                path.write_text(text, encoding="utf-8")
                with self.subTest(mutation=index), mock.patch.object(sys.modules[__name__], "WORKFLOW", path):
                    with self.assertRaises(AssertionError):
                        self.test_shared_preflight_blocks_matrix_and_is_not_duplicated_in_symbol_checks()



@unittest.skipUnless(os.name == "posix" and shutil.which("bash"), "POSIX shell fixture required")
class ReleaseWorkflowTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        (self.root/'pubspec.yaml').write_text(
            'hooks:\n  user_defines:\n    setup:\n      build_assets: true\n    rust_api:\n      build_assets: true\n')
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.env = {"PATH": str(self.bin) + os.pathsep + os.environ["PATH"],
                    "FLAVOR": "brand_a", "BASE_VERSION": "0.0.0", "BUILD_NUMBER": "101",
                    "PRODUCT_VERSION": "0.0.1", "GITHUB_SHA": "a" * 40,
                    "BUILD_SOURCE_SHA": "b" * 40,
                    "RECORDED_ARGS": str(self.root / "arguments.json")}

    def pipeline_context(self, platform, architecture):
        python = self.bin / "python"
        python.write_text("#!/bin/sh\nexec " + shlex.quote(sys.executable) + ' "$@"\n')
        python.chmod(0o755)
        from tool.test.release_pipeline_test import context
        data = context(platform, architecture, base_version=self.env["BASE_VERSION"],
                       product_version=self.env["PRODUCT_VERSION"], build_number=int(self.env["BUILD_NUMBER"]),
                       source_revision=self.env["BUILD_SOURCE_SHA"])
        (self.root / "build").mkdir(exist_ok=True)
        (self.root / "build/release-context.json").write_text(json.dumps(data))
        (self.root / "tool").mkdir(exist_ok=True)
        shutil.copyfile(WORKFLOW.parents[2] / "tool/release_pipeline.py", self.root / "tool/release_pipeline.py")
        if platform == 'macos':
            # This fixture tests command forwarding, not Swift graph evaluation.
            # The real collector/receipt lifecycle is covered by macos_final_inventory_test.
            (self.root/'build/macos/Build/Products/Release/Fixture.app').mkdir(parents=True,exist_ok=True)
            (self.root/'tool/sentry_macos_inventory.py').write_text(
                "INVENTORY='macos/sentry-native-inventory.json'\n"
                "RECEIPT='macos/sentry-native-build.json'\n"
                "VALIDATION_REPORT='macos/sentry-inventory-validation.json'\n"
                "def collect_inventory(root,build,app,configuration,**kwargs):\n"
                "    (build/'fixture-inventory-called').write_text('collected')\n"
                "def load_inventory(build,app,configuration):\n"
                "    assert (build/'fixture-inventory-called').read_text() == 'collected'\n",
                encoding='utf-8')
        # This suite isolates argv forwarding; native injection is exercised by
        # brand_identity_cli_test using actual sources and the real Dart tool.
        from tool.verify_brand_identity import identity_fields, native_checks
        catalog=WORKFLOW.parents[2]/'tool/identity/brands.json'
        identity=json.loads(catalog.read_text(encoding='utf-8'))['brand_a']
        shutil.copyfile(WORKFLOW.parents[2]/'tool/verify_brand_identity.py',self.root/'tool/verify_brand_identity.py')
        (self.root/'tool/identity').mkdir(exist_ok=True)
        shutil.copyfile(catalog,self.root/'tool/identity/brands.json')
        (self.root/'env.json').write_text(json.dumps(identity_fields(identity)),encoding='utf-8')
        plist = self.root / 'macos/Runner/Info.plist'
        plist.parent.mkdir(parents=True, exist_ok=True)
        plist.write_bytes(plistlib.dumps({'CFBundleExecutable': 'Fixture'}))
        for name,needles in native_checks(identity,platform).items():
            path=self.root/name;path.parent.mkdir(parents=True,exist_ok=True)
            path.write_text('\n'.join(needles),encoding='utf-8')


    def stub(self, name):
        path = self.bin / name
        path.write_text("#!/usr/bin/env python3\nimport json,os,sys\n"
                        "with open(os.environ['RECORDED_ARGS'],'w') as stream: "
                        "json.dump(sys.argv[1:],stream)\n")
        path.chmod(0o755)

    def execute(self, name, platform, architecture="amd64", token=""):
        if name in ("Package (flutter_distributor)", "Compose env.json"):
            self.pipeline_context(platform, architecture)
        script = step_script(name).replace("${{ matrix.platform }}", platform).replace(
            "${{ matrix.arch }}", architecture)
        return subprocess.run([os.environ.get("XFLCLASH_TEST_BASH", "/bin/bash" if sys.platform == "darwin" else "bash"), "-c", script], cwd=self.root, capture_output=True,
                              text=True, env={**self.env, "SENTRY_AUTH_TOKEN": token})

    def stub_python_version(self, version):
        python = self.bin / "python"
        python.write_text(f"#!{sys.executable}\nimport sys\n"
                          f"sys.version_info = {version!r}\n"
                          f"sys.version = {'.'.join(map(str, version)) + ' (test fixture)'!r}\n"
                          "exec(compile(sys.stdin.read(), '<workflow-python-check>', 'exec'))\n")
        python.chmod(0o755)

    def test_brand_check_executes_required_tests_and_propagates_each_failure(self):
        (self.root / 'tool').mkdir(exist_ok=True)
        shutil.copyfile(WORKFLOW.parents[2] / 'tool/flutter_check.py', self.root / 'tool/flutter_check.py')
        (self.root / 'pubspec.yaml').write_text('hooks:\n  user_defines:\n    setup:\n      build_assets: true\n    rust_api:\n      build_assets: true\n')
        python=self.bin/'python'
        python.write_text('#!/bin/sh\nexec '+shlex.quote(sys.executable)+' "$@"\n');python.chmod(0o755)
        flutter = self.bin / "flutter"
        flutter.write_text(f"#!{sys.executable}\nimport json,os,sys\n"
                          "with open(os.environ['RECORDED_ARGS'],'a') as f: f.write(json.dumps(sys.argv[1:])+'\\n')\n"
                          "sys.exit(37 if os.environ.get('FAIL_TEST') in sys.argv[1:] else 0)\n")
        flutter.chmod(0o755)
        scripts = [step_script("Check brand resource checkout"),
                   "\n".join("flutter test --no-pub " + p for p in sorted(REQUIRED_BRAND_TESTS))]
        for script in scripts:
            for failure in ["none", *sorted(REQUIRED_BRAND_TESTS)]:
                with self.subTest(script=script, failure=failure):
                    record = self.root / "arguments.json"
                    record.unlink(missing_ok=True)
                    result = subprocess.run(["bash", "--noprofile", "--norc", "-e", "-o", "pipefail", "-c", script],
                        cwd=self.root, env={**self.env, "FAIL_TEST": failure}, capture_output=True, text=True, timeout=15)
                    calls = [json.loads(line) for line in record.read_text().splitlines()]
                    self.assertTrue(all(call[:2] == ["test", "--no-pub"] for call in calls))
                    if failure == "none":
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertTrue(REQUIRED_BRAND_TESTS <= {a for call in calls for a in call})
                    else:
                        self.assertEqual(result.returncode, 37)
                        self.assertIn(failure, calls[-1])
        # A swallowed status really returns zero; static semantics must reject it.
        swallowed = step_script("Check brand resource checkout").rstrip() + " || true"
        result = subprocess.run(["bash", "-e", "-o", "pipefail", "-c", swallowed], cwd=self.root,
            env={**self.env, "FAIL_TEST": sorted(REQUIRED_BRAND_TESTS)[0]}, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0)
        with self.assertRaises(AssertionError):
            flutter_test_commands(swallowed)

    def test_all_release_platforms_require_a_token_without_printing_it(self):
        for platform in ("windows", "android", "linux", "macos"):
            with self.subTest(platform=platform):
                missing = self.execute("Check required Sentry upload credentials", platform)
                self.assertNotEqual(missing.returncode, 0)
                token = "fixture-upload-credential-never-real"
                present = self.execute("Check required Sentry upload credentials", platform, token=token)
                self.assertEqual(present.returncode, 0)
                self.assertNotIn(token, present.stdout + present.stderr)

    def test_combined_desktop_matrix_excludes_locally_validated_targets(self):
        script = script_after_marker("      - id: r")
        output = self.root / "matrix-output"
        expected = {("windows", "amd64"), ("linux", "arm64"),
                    ("macos", "amd64"), ("macos", "arm64")}
        for target, wanted in (("desktop-except-linux-amd64", expected),
                               ("desktop", expected | {("linux", "amd64")}),
                               ("windows-arm64", {("windows", "arm64")}),
                               ("all", expected | {("linux", "amd64"), ("windows", "arm64"), ("android", "")})):
            with self.subTest(target=target):
                output.unlink(missing_ok=True)
                result = subprocess.run(["bash", "-c", script], cwd=self.root,
                                        capture_output=True, text=True,
                                        env={**self.env, "TARGET": target, "GITHUB_OUTPUT": str(output)})
                self.assertEqual(result.returncode, 0, result.stderr)
                matrix = json.loads(output.read_text().removeprefix("include=").strip())
                self.assertEqual({(item["platform"], item.get("arch", "")) for item in matrix}, wanted)
                self.assertEqual(len(matrix), len(wanted))
                linux_x64 = [item for item in matrix if item["platform"] == "linux" and item.get("arch") == "amd64"]
                if linux_x64:
                    self.assertEqual(linux_x64[0]["os"], "ubuntu-22.04")

        output.unlink(missing_ok=True)
        invalid = subprocess.run(["bash", "-c", script], cwd=self.root, capture_output=True, text=True,
                                 env={**self.env, "TARGET": "unsupported", "GITHUB_OUTPUT": str(output)})
        self.assertNotEqual(invalid.returncode, 0)
        self.assertFalse(output.exists())

    def test_prepare_flavor_passes_android_identity_only_to_android(self):
        self.stub("dart")
        (self.root / "android").mkdir()
        props = self.root / "android/local.properties"
        keep = b"flutter.sdk=fixture\r\nOTHER_XB_TARGET_ABI=value\n"
        for brand in ("brand_a", "brand_b"):
            self.env["FLAVOR"] = brand
            for platform in ("android", "windows", "linux", "macos"):
                original = keep + b"XB_TARGET_ABI=arm64-v8a\r\n"
                props.write_bytes(original)
                result = self.execute("Prepare flavor", platform)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(props.read_bytes(), keep if platform == "android" else original)
                arguments = json.loads((self.root / "arguments.json").read_text())
                self.assertEqual("--android-identity" in arguments, platform == "android")
                self.assertEqual("--android-signing" in arguments, platform == "android")
                self.assertNotIn("", arguments)
                self.assertEqual(arguments[arguments.index("--flavor") + 1], brand)

    def test_empty_array_negative_control(self):
        shell = os.environ.get("XFLCLASH_TEST_BASH", "/bin/bash" if sys.platform == "darwin" else "bash")
        version = subprocess.check_output([shell, "-c", 'printf "%s.%s" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"'], text=True)
        legacy = tuple(map(int, version.split('.'))) < (4, 4)
        bad = subprocess.run([shell, "-c", 'set -eu; EXTRA=(); printf "%s" "${EXTRA[@]}"'], capture_output=True, text=True)
        self.assertEqual(bad.returncode != 0, legacy)
        if legacy:
            self.assertIn("unbound variable", bad.stderr)

    def test_every_packaging_target_receives_dart_split_debug_information(self):
        self.stub("dart")
        for platform, architecture in (("windows", "amd64"), ("android", ""),
                                       ("linux", "amd64"), ("linux", "arm64"),
                                       ("macos", "amd64"), ("macos", "arm64")):
            with self.subTest(platform=platform, architecture=architecture):
                result = self.execute("Package (flutter_distributor)", platform, architecture)
                self.assertEqual(result.returncode, 0, result.stderr)
                arguments = json.loads((self.root / "arguments.json").read_text())
                build_arguments = next(arg for arg in arguments if arg.startswith("--flutter-build-args="))
                self.assertEqual(build_arguments.count("split-debug-info=build/debug-info"), 1)
                self.assertIn("--platform", arguments)
                self.assertEqual(arguments[arguments.index("--platform") + 1], platform)
                self.assertNotIn("fixture-upload-credential-never-real", " ".join(arguments))
                if platform == "android":
                    self.assertIn("--build-target-platform=android-arm,android-arm64", arguments)
                    self.assertEqual(arguments[arguments.index("--build-flavor") + 1], "brand_a")
                    self.assertIn("split-per-abi", build_arguments.split(","))
                    self.assertNotIn("target-platform=", build_arguments)
                    self.assertNotIn("--description", arguments)
                else:
                    self.assertEqual(arguments[arguments.index("--description") + 1], architecture)
                    self.assertFalse(any(arg.startswith("--build-target-platform") for arg in arguments))

    def test_shared_preparation_is_pinned_and_precedes_matrix_dispatch(self):
        text=WORKFLOW.read_text(encoding='utf-8')
        self.assertLess(text.index('name: Prepare pinned distributor for shared checks'),text.index('name: Check shared release contracts'))
        self.assertEqual(step_script('Prepare pinned distributor for shared checks').strip(),'python3 tool/checkout_distributor.py')
        from tool.checkout_distributor import URL, PINNED_REVISION
        self.assertTrue(URL.startswith('https://'))
        self.assertRegex(PINNED_REVISION,r'^[a-f0-9]{40}$')
        self.assertNotIn('submodule.plugins/flutter_distributor.url=',text)

    def test_all_platforms_activate_the_verified_prepared_copy(self):
        # The actual Python command graph is covered by distributor_preflight_test.
        self.assertEqual(shlex.split(step_script("Activate flutter_distributor")),
                         ['python', 'tool/distributor_preflight.py', 'activate'])

    def test_macos_tool_checks_clear_only_managed_diagnostic_slots(self):
        self.stub("npm")
        self.stub("python")
        diagnostics = self.root / "build/sentry-diagnostics/macos"
        diagnostics.mkdir(parents=True)
        for name in ("failure-00.json", "failure-15.json", "unexpected.json", "reader-lifecycle.json",
                     "reader-termination.json", "reader-test-eof.json", "reader-test-held.json", "keep.json", "failure-extra.json", "failure-16.json", "failure-99.json"):
            (diagnostics / name).write_text("fixture")
        self.env["SENTRY_MACOS_DIAGNOSTICS_DIR"] = str(diagnostics)
        result = self.execute("Setup Sentry CLI and verify symbol tooling", "macos")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual({path.name for path in diagnostics.iterdir()},
                         {"keep.json", "failure-extra.json", "failure-16.json", "failure-99.json"})
        workflow = WORKFLOW.read_text(encoding="utf-8")
        self.assertLess(workflow.index("name: Setup Python for packaging"),
                        workflow.index("name: Setup Sentry CLI and verify symbol tooling"))
        self.assertIn("python-version: '3.12'", workflow)
        self.assertIn("SENTRY_MACOS_DIAGNOSTICS_DIR: ${{ matrix.platform == 'macos'", workflow)
        self.assertIn("            build/sentry-diagnostics/macos/", workflow)
        self.assertIn("          if-no-files-found: ignore", workflow)


    def test_packaging_python_check_reports_and_accepts_selected_interpreter(self):
        self.stub_python_version((3, 12, 3))
        result = self.execute("Verify packaging Python", "linux")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Packaging Python: 3.12.", result.stdout)

    def test_packaging_python_check_rejects_an_older_interpreter(self):
        self.stub_python_version((3, 10, 12))
        result = self.execute("Verify packaging Python", "linux")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("requires Python 3.12", result.stderr)



    def test_compose_uses_resolved_number_instead_of_reading_old_counter(self):
        (self.root / "flavors/brand_a").mkdir(parents=True)
        (self.root / "flavors/brand_a/flavor.yaml").write_text('versionName: "0.0.1"\n')
        (self.root / "flavor_defines.json").write_text(json.dumps({"XB_FLAVOR_ID": "brand_a"}))
        (self.root / "pubspec.yaml").write_text("version: 0.8.93+9999\n")
        (self.root / "scripts").mkdir()
        (self.root / "scripts/build_number.brand_a.txt").write_text("21\n")
        self.env.update(APP_ENV="stable", GITHUB_ENV=str(self.root / "job-env"))
        result = self.execute("Compose env.json", "windows")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads((self.root / "env.json").read_text())["XB_BUILD_NUMBER"], "101")
        self.assertFalse((self.root / "job-env").exists())
        self.assertEqual((self.root / "scripts/build_number.brand_a.txt").read_text(), "21\n")

    def test_postbuild_receives_final_apks_and_release_metadata_without_bypass(self):
        self.stub("python")
        (self.root / "dist").mkdir()
        for name in ("fixture-arm64-v8a.apk", "fixture-armeabi-v7a.apk"):
            (self.root / "dist" / name).write_bytes(b"fixture")
        for platform, architecture in (("windows", "amd64"), ("android", ""),
                                       ("linux", "amd64"), ("linux", "arm64"),
                                       ("macos", "amd64"), ("macos", "arm64")):
            with self.subTest(platform=platform, architecture=architecture):
                result = self.execute("Prepare, audit and upload matching Sentry symbols",
                                      platform, architecture, token="fixture-credential-only")
                self.assertEqual(result.returncode, 0, result.stderr)
                arguments = json.loads((self.root / "arguments.json").read_text())
                self.assertEqual(arguments[0], "tool/postbuild_sentry_symbols.py")
                self.assertEqual(arguments[arguments.index("--platform") + 1], platform)
                self.assertEqual(arguments[arguments.index("--build-number") + 1], "101")
                self.assertEqual(arguments[arguments.index("--source-revision") + 1], "b" * 40)
                self.assertNotIn("--audit-only", arguments)
                self.assertNotIn("--no-sentry", arguments)
                self.assertNotIn("fixture-credential-only", " ".join(arguments))
                if platform == "android":
                    self.assertEqual(arguments.count("--package"), 2)
                    self.assertEqual([arguments[i+1] for i,x in enumerate(arguments) if x == '--expected-abi'],
                                     ['armeabi-v7a', 'arm64-v8a'])
                elif platform == "linux":
                    self.assertEqual(arguments[arguments.index("--architecture") + 1],
                                     "x64" if architecture == "amd64" else "arm64")

    def test_android_without_a_final_apk_cannot_reach_the_upload_command(self):
        self.stub("python")
        (self.root / "dist").mkdir()
        result = self.execute("Prepare, audit and upload matching Sentry symbols", "android", "")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / "arguments.json").exists())

    def test_mac_probe_selects_the_matrix_slice_before_sending(self):
        path = self.bin / "python"
        path.write_text("#!/usr/bin/env python3\nimport json,os,sys\n"
                        "with open(os.environ['RECORDED_ARGS'],'a') as stream: "
                        "stream.write(json.dumps(sys.argv[1:])+'\\n')\n")
        path.chmod(0o755)
        output = self.root / "arguments.json"
        for architecture, expected in (("amd64", "x86_64"), ("arm64", "arm64")):
            with self.subTest(architecture=architecture):
                output.unlink(missing_ok=True)
                result = self.execute("Send controlled desktop symbolication probe", "macos", architecture)
                self.assertEqual(result.returncode, 0, result.stderr)
                calls = [json.loads(line) for line in output.read_text().splitlines()]
                self.assertEqual(len(calls), 2)
                self.assertEqual(calls[0][0], "tool/pick_sentry_symbolication_probe.py")
                self.assertEqual(calls[0][calls[0].index("--architecture") + 1], expected)
                self.assertEqual(calls[1][:2], ["tool/sentry_desktop_symbolication_probe.py", "emit"])
        output.unlink(missing_ok=True)
        unknown = self.execute("Send controlled desktop symbolication probe", "macos", "unknown")
        self.assertNotEqual(unknown.returncode, 0)
        self.assertFalse(output.exists())

    def test_only_the_shared_job_creates_a_draft(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        draft = workflow.split("\n  draft:\n", 1)[1].split("\n  package:\n", 1)[0]
        self.assertIn("if: needs.setup.outputs.upload == 'true'", draft)
        self.assertNotIn("actions/checkout", draft)
        self.assertNotIn('gh release view', workflow)
        self.assertNotIn('POST', step_script('Publish to draft Release'))
        self.assertIn('DRAFT_ID: ${{ needs.draft.outputs.release_id }}', workflow)
        self.assertIn('TAG: ${{ needs.draft.outputs.tag }}', workflow)
        gh = self.bin / 'gh'
        gh.write_text("""#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
assert args[:2] == ['api', 'repos/fixture/repo/releases']
assert args[args.index('--method')+1] == 'POST'
fields = dict(args[i+1].split('=', 1) for i,a in enumerate(args) if a in ('-f','-F'))
assert fields['target_commitish'] == os.environ['BUILD_SOURCE_SHA']
assert fields['draft'] == 'true' and '101' in fields['name']
assert fields['tag_name'] == 'pkg-brand_a-b101-r456-a2'
print(json.dumps(dict(id=json.loads(os.getenv('DRAFT_RESULT', '123')), draft=not os.getenv('PUBLISHED'), **{
    k: fields[k] for k in ('tag_name','target_commitish')})))
""")
        gh.chmod(0o755)
        output = self.root / 'outputs'
        self.env.update(GITHUB_REPOSITORY='fixture/repo', GITHUB_RUN_ID='456',
                        GITHUB_RUN_ATTEMPT='2', GITHUB_OUTPUT=str(output))
        result = self.execute('Create run draft', 'linux')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(dict(line.split('=',1) for line in output.read_text().splitlines()),
                         {'release_id':'123', 'tag':'pkg-brand_a-b101-r456-a2'})
        output.unlink()
        for invalid in ('true', '0', '-1', '1.5', '"123"'):
            self.env['DRAFT_RESULT'] = invalid
            self.assertNotEqual(self.execute('Create run draft', 'linux').returncode, 0)
            self.assertFalse(output.exists() and output.read_text())
        self.env.pop('DRAFT_RESULT')
        self.env['PUBLISHED'] = '1'
        self.assertNotEqual(self.execute('Create run draft', 'linux').returncode, 0)
        self.assertFalse(output.exists() and output.read_text())

    def test_matrix_only_writes_verified_files_to_its_assigned_draft(self):
        self.pipeline_context("linux", "arm64")
        state = self.root / "draft-state.json"
        self.env.update(GITHUB_REPOSITORY="fixture/repo", TAG="pkg-brand_a-b101-r456-a1",
                        DRAFT_ID="123", GITHUB_RUN_ID="456", GITHUB_RUN_ATTEMPT="2", DRAFT_STATE=str(state))
        (self.root / "dist").mkdir()
        (self.root / "dist/fixture.deb").write_bytes(b"fixture")
        (self.root / "dist/fixture.AppImage").write_bytes(b"fixture")
        (self.root / "tool/verify_linux_packages.py").write_text('''
import json, os, pathlib
class PackageError(Exception): pass
def verify(*args, **kwargs):
    path = pathlib.Path(os.environ['DRAFT_STATE'])
    state = json.loads(path.read_text())
    state['events'].append('verify')
    state.update(state['changes'].get('verify', {}))
    path.write_text(json.dumps(state))
''')
        from tool import release_pipeline
        report = release_pipeline.normalize(json.loads((self.root / "build/release-context.json").read_text()),
                                            self.root / "dist", self.root / "build/release-artifacts.json")
        package_paths = ["dist/" + row["file"] for row in report["artifacts"]]
        gh = self.bin / "gh"
        gh.write_text("#!/usr/bin/env python3\n" + '''
import json, os, pathlib, sys
from urllib.parse import quote
path = pathlib.Path(os.environ['DRAFT_STATE'])
state = json.loads(path.read_text())
args = sys.argv[1:]
repo = 'repos/fixture/repo/releases'
endpoint = repo + '/123'
code, output = 0, None
if args[0] == 'api':
    method = args[args.index('--method')+1] if '--method' in args else 'GET'
    if method == 'GET' and args[1] == endpoint:
        event = 'check'
        if not state['exists'] or state['id'] != 123:
            code = 1
        else:
            output = {k:state[k] for k in ('id', 'draft', 'tag_name', 'target_commitish', 'assets', 'name', 'author', 'body')}
    elif method == 'DELETE':
        event = 'delete'
        code = 8
    elif method == 'POST':
        package = pathlib.Path(args[args.index('--input')+1])
        assert args[1] == 'https://uploads.github.com/' + endpoint + '/assets?name=' + quote(package.name)
        assert 'Content-Type: application/octet-stream' in args and package.read_bytes() == b'fixture'
        assert package.name not in [a['name'] for a in state['assets']]
        event = 'upload' + str(len(state['uploaded']) + 1)
        if state['uploadFailure']:
            code = 7
        else:
            state['uploaded'].append(package.as_posix())
            output = dict(id=50+len(state['uploaded']), name=package.name,
                          size=package.stat().st_size, state='uploaded',
                          uploader={'login':'github-actions[bot]'},
                          digest='sha256:'+__import__('hashlib').sha256(package.read_bytes()).hexdigest())
            state['assets'].append(output)
    else:
        raise AssertionError(args)
else:
    raise AssertionError(args)
state['events'].append(event)
state.update(state['changes'].get(event, {}))
path.write_text(json.dumps(state))
if output is not None:
    print(json.dumps(output))
sys.exit(code)
''')
        gh.chmod(0o755)
        asset = dict(state='uploaded', size=7, uploader={'login':'github-actions[bot]'},
                     digest='sha256:'+report['artifacts'][0]['sha256'])
        unrelated = dict(asset, id=40, name="omo-0.0.1-windows-amd64-setup.exe")
        old = dict(asset, id=41, name=Path(package_paths[0]).name)
        source = self.env['BUILD_SOURCE_SHA']
        published = {"draft": False}
        for case, overrides, writes in (
                ("empty draft", {"assets": []}, ["upload1", "upload2"]),
                ("missing draft", {"exists": False}, []),
                ("rerun", {}, ["upload1"]),
                ("conflict", {"assets": [dict(old, digest='sha256:'+'f'*64)]}, []),
                ("other source", {"target_commitish": "c" * 40}, []),
                ("public", published, []),
                ("published during verification", {"changes": {"verify": published}}, []),
                ("recreated under same tag", {"changes": {"verify": {"id": 456}}}, []),
                ("retagged", {"changes": {"verify": {"tag_name": "other"}}}, []),
                ("unknown draft state", {"changes": {"verify": {"draft": "true"}}}, []),
                ("published between uploads", {"assets": [], "changes": {"upload1": published}}, ["upload1"]),
                ("replaced after upload", {"changes": {"upload1": {"id": 456}}}, ["upload1"]),
                ("published after upload", {"changes": {"upload1": published}}, ["upload1"]),
                ("upload failed", {"uploadFailure": True}, ["upload1"])):
            with self.subTest(case=case):
                state.write_text(json.dumps({"exists": True, "draft": True, "id": 123, "tag_name": self.env["TAG"],
                    "assets": [unrelated, old], "target_commitish": source,
                    "author":{"login":"github-actions[bot]"}, "name":"brand_a (build 101) · run 456",
                    "body":f"构建草稿，仅协作者可见。flavor=brand_a build=101 source={source}。以对应 Actions 运行结果为准。",
                    "changes": {}, "uploadFailure": False, "uploaded": [], "events": [], **overrides}))
                result = self.execute("Publish to draft Release", "linux", "arm64")
                actual = json.loads(state.read_text())
                events = actual["events"]
                self.assertEqual([e for e in events if e in ("delete", "upload1", "upload2", "edit")], writes)
                self.assertNotIn('create', events)
                if "verify" in overrides.get("changes", {}):
                    self.assertEqual(events[-2:], ["verify", "check"])
                if case in ("empty draft", "rerun"):
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(actual["uploaded"], package_paths if case == "empty draft" else package_paths[1:])
                    self.assertTrue({Path(p).name for p in package_paths} <= {a["name"] for a in actual["assets"]})
                    if case == "rerun":
                        self.assertIn(old, actual["assets"])
                        self.assertIn(unrelated, actual["assets"])
                else:
                    self.assertEqual(result.returncode, 7 if actual["uploadFailure"] else 1, result.stderr)


if __name__ == "__main__":
    unittest.main()
