"""Exercise the release GomobileBind task with a tiny offline Android library, not the app."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[2]


class Arm64CpuProbeTest(unittest.TestCase):
    @unittest.skipUnless(os.name == "posix" and os.geteuid() != 0,
                         "read-only module cache requires an unprivileged POSIX user")
    def test_private_module_copy_is_writable_and_repeatable(self):
        build = (ROOT / "android/core/build.gradle.kts").read_text()
        start = build.index('        fileSystemOperations.sync {', build.index('val privateSys ='))
        copy = build[start:build.index('\n        }', start) + len('\n        }')]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "cache"
            for name in ("cpu/input.go", "plan9/nested/asm_plan9_386.s"):
                path = source / name
                path.parent.mkdir(parents=True)
                path.write_text("fixture\n")
                path.chmod(0o400)
            for path in source.rglob("*"):
                if path.is_dir():
                    path.chmod(0o500)
            source.chmod(0o500)
            (root / "settings.gradle.kts").write_text('rootProject.name = "copy-fixture"\n')
            (root / "build.gradle.kts").write_text('''
abstract class CopyModule : DefaultTask() {
    @get:Inject abstract val fileSystemOperations: FileSystemOperations
    @TaskAction fun copyModule() {
        val sys = project.file("cache")
        val privateSys = project.file("copy")
        val source = "cpu/cpu_linux_arm64.go"
''' + copy + '''
    }
}
tasks.register<CopyModule>("copyModule")
''')
            for _ in range(2):
                subprocess.run(["gradle", "--offline", "-q", "copyModule"], cwd=root, check=True)
                (root / "copy/cpu/cpu_linux_arm64.go").write_text("patch\n")
                (root / "copy/plan9/nested/asm_plan9_386.s").write_text("replace\n")
            self.assertEqual((source / "plan9/nested/asm_plan9_386.s").read_text(), "fixture\n")
            self.assertFalse(os.access(source / "cpu", os.W_OK))

    def test_actual_jni_library_omits_unsafe_probe(self):
        go = shutil.which("go")
        gradle = shutil.which("gradle")
        ndk = Path(os.environ["ANDROID_NDK_HOME"])
        versions = (ROOT / "android/gradle/libs.versions.toml").read_text()
        api = re.search(r'(?m)^minSdk\s*=\s*"(\d+)"', versions)[1]
        self.assertTrue(go and gradle, "The pinned Go and Gradle are required")
        env = dict(os.environ, GOPROXY="off", GOWORK="off", GOTOOLCHAIN="local")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            core = root / "core"
            for folder in ["mobile", "cmd/core", "Clash.Meta"]:
                (core / folder).mkdir(parents=True)
            for name in ["go.mod", "go.sum", "Clash.Meta/go.mod"]:
                shutil.copyfile(ROOT / "core" / name, core / name)
            (core / "cmd/core/main.go").write_text("package main\nfunc main() {}\n")
            (core / "mobile/mobile.go").write_text(
                'package mobile\nimport "golang.org/x/sys/cpu"\n'
                'func HasAES() bool { return cpu.ARM64.HasAES }\n'
            )
            # Run exactly the release task class without configuring Flutter or building an APK.
            source = (ROOT / "android/core/build.gradle.kts").read_text()
            imports = "\n".join(line for line in source.splitlines() if line.startswith(("import java", "import javax")))
            task = source[source.index("abstract class GomobileBind"):source.index("abstract class UnpackJniLibs")]
            (root / "settings.gradle.kts").write_text('rootProject.name = "cpu-fixture"\n')
            (root / "build.gradle.kts").write_text(imports + "\n" + task + '''
tasks.register<GomobileBind>("bindFixture") {
    moduleDirectory.set(layout.projectDirectory.dir("core"))
    goExecutable.set(System.getenv("FIXTURE_GO"))
    goVersion.set("fixture")
    targets.set(listOf("android/arm64"))
    androidApi.set(System.getenv("FIXTURE_ANDROID_API").toInt())
    tags.set("")
    ldflags.set("-s=false -w=false")
    sdkDirectory.set(file(System.getenv("ANDROID_HOME")))
    ndkDirectory.set(file(System.getenv("ANDROID_NDK_HOME")))
    ndkVersion.set("fixture")
    libraryName.set("clash")
    aar.set(layout.buildDirectory.file("fixture.aar"))
    classesJar.set(layout.buildDirectory.file("fixture.jar"))
}
''')
            env["FIXTURE_GO"] = go
            env["FIXTURE_ANDROID_API"] = api
            subprocess.run([gradle, "--offline", "-q", "bindFixture"], cwd=root, env=env, check=True)
            with zipfile.ZipFile(root / "build/fixture.aar") as aar:
                patched = Path(aar.extract("jni/arm64-v8a/libgojni.so", root))
            # Negative control: same CPU package and linker, using the unmodified module.
            native = next((ndk / "toolchains/llvm/prebuilt").glob("*/bin/clang"))
            plain = root / "original.so"
            (core / "cmd/core/main.go").write_text(
                'package main\nimport "C"\nimport "core/mobile"\n'
                '//export HasAES\nfunc HasAES() bool { return mobile.HasAES() }\nfunc main() {}\n'
            )
            subprocess.run([go, "build", "-buildmode=c-shared", "-o", plain, "./cmd/core"], cwd=core,
                           env=dict(env, GOOS="android", GOARCH="arm64", CGO_ENABLED="1",
                                    CC=f"{native} --target=aarch64-linux-android{api}"), check=True)
            for binary, unsafe in [(plain, True), (patched, False)]:
                symbols = subprocess.check_output([go, "tool", "nm", binary], text=True)
                self.assertEqual("golang.org/x/sys/cpu.getisar0" in symbols, unsafe)
                self.assertIn("golang.org/x/sys/cpu.ARM64", symbols)
                self.assertIn("golang.org/x/sys/cpu.readHWCAP", symbols)
                self.assertIn("golang.org/x/sys/cpu.readLinuxProcCPUInfo", symbols)


if __name__ == "__main__":
    unittest.main()
