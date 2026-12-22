"""Use real Git trees, native formats, manifest generation and receipt validation offline."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tool'))
import confirm_release_inventory as inventory
import release_pipeline as pipeline
import release_plan as plan
import release_proof as proof
import release_review as review
from tool.test.android_installer_fixture import minimal_aot
from tool.test.release_pipeline_test import context
from tool.test.sentry_macos_symbols_test import macho
from tool.test.sentry_symbols_test import elf_fixture


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def commit(directory, submodule=None):
    def git(*args):
        return subprocess.check_output(['git', '-C', directory, '-c', 'user.name=fixture',
            '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false', *args], text=True).strip()
    git('init', '-q', '--template=')
    if submodule:
        git('add', 'tool', '.github', 'core/main.go', 'pubspec.yaml')
        git('update-index', '--add', '--cacheinfo', '160000,'+submodule+',core/Clash.Meta')
    else:
        git('add', '.')
    git('commit', '-qm', 'fixture')
    return git('rev-parse', 'HEAD')


def native(c):
    platform, arch = c['platform'], c['arch']
    if platform == 'android':
        path, = proof.products(c)
        path.parent.mkdir(parents=True)
        with zipfile.ZipFile(path, 'w') as archive:
            for abi, machine in [('armeabi-v7a', 40), ('arm64-v8a', 183)]:
                archive.writestr(f'jni/{abi}/libgojni.so', minimal_aot(machine))
    elif platform == 'macos':
        core, = proof.products(c)
        data = macho(str(uuid.UUID(int=42)), 'arm64' if arch == 'arm64' else 'x86_64')
        put(core, data)
        put(Path('build/macos/Build/Products/Release/Fixture.app/Contents/MacOS/FlClashCore'), data)
    else:
        target = 'x64' if arch == 'amd64' else arch
        bundle = Path('build')/platform/target/('runner/Release' if platform == 'windows' else 'release/bundle')
        for path in proof.products(c):
            if platform == 'linux' and path.name == 'FlClashHelperService':
                cpu = 'x86_64' if arch == 'amd64' else 'aarch64'
                put(path, elf_fixture(architecture=cpu, executable=True, rodata=True))
                put(bundle/path.name, elf_fixture(architecture=cpu, executable=True, rodata=True, debug=False))
            else:
                put(path, path.name.encode())
                put(bundle/path.name, path.read_bytes())


class ProofChainTests(unittest.TestCase):
    def test_both_brands_from_git_snapshot_to_verified_draft(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            client = root/'client'
            sdk = root/'Xboard_sdk'
            put(sdk/'sdk.dart', b'fixture')
            sdk_ref = commit(sdk)
            core = client/'core/Clash.Meta'
            put(core/'component/ca/ca-certificates.crt', b'fixture')
            core_ref = commit(core)
            put(client/'core/main.go', b'fixture')
            put(client/'pubspec.yaml', (ROOT/'pubspec.yaml').read_bytes())
            put(client/'.github/workflows/release-package.yml', (ROOT/'.github/workflows/release-package.yml').read_bytes())
            put(client/'tool/release_sizes.json', (ROOT/'tool/release_sizes.json').read_bytes())
            pins = json.loads((ROOT/'tool/native_toolchain.json').read_bytes())
            pins['ca_sha256'] = hashlib.sha256(b'fixture').hexdigest()
            pipeline.write_json(client/'tool/native_toolchain.json', pins)
            pipeline.write_json(client/'tool/release-config.json', {'sdk_ref': sdk_ref})
            revision = commit(client, core_ref)
            with contextlib.chdir(client), mock.patch.object(review, 'ROOT', client/'tool'), \
                    mock.patch.dict(os.environ, BUILD_SOURCE_SHA=revision, GITHUB_RUN_ID='88',
                                    GITHUB_RUN_ATTEMPT='1'), contextlib.redirect_stdout(io.StringIO()):
                for brand, prefix in plan.PREFIX.items():
                    self.check_brand(brand, prefix, revision, sdk_ref, root/brand)

    def check_brand(self, brand, prefix, revision, sdk, receipts):
        targets, assets = [], []
        bot = dict(login='github-actions[bot]')
        for target in plan.HOSTS:
            platform, _, arch = target.partition('-')
            targets.append(dict(platform=platform, arch=arch))
            name = ('OmoFly' if brand == 'brand_a' else 'Daishu') if platform == 'windows' else prefix
            c = context(platform, arch, flavor=brand, source_revision=revision, base_version='0.9.5',
                        package_app_name=name, package_prefix=prefix, build_number=65)
            pipeline.write_json(Path('build/release-context.json'), c)
            proof.start(c)
            native(c)
            Path('dist').mkdir()
            for _, filename in pipeline.expected_artifacts(c):
                path = Path('dist')/filename
                if platform == 'android':
                    abi = 'arm64-v8a' if 'arm64' in filename else 'armeabi-v7a'
                    with zipfile.ZipFile(path, 'w') as apk:
                        for lib in ('libclash.so', 'librust_api.so', 'libapp.so'):
                            apk.writestr(f'lib/{abi}/{lib}', minimal_aot(183 if abi == 'arm64-v8a' else 40))
                else:
                    put(path, filename.encode())
            pipeline.normalize(c, 'dist', proof.MANIFEST)
            pipeline.write_json(Path('build/toolchain-versions.json'), {'target': platform})
            pipeline.write_json(Path('build/sentry-symbols-evidence.json'), dict(c, status='uploaded_and_processed'))
            if target == 'android':
                Path('core/main.go').write_bytes(b'changed')
                with self.assertRaisesRegex(ValueError, 'inputs changed'):
                    proof.finish(c)
                Path('core/main.go').write_bytes(b'fixture')
            proof.finish(c)
            report = json.loads(proof.MANIFEST.read_bytes())
            put(receipts/f'package-receipt-1-{platform}-{arch or "default"}-a1'/proof.MANIFEST.name,
                proof.MANIFEST.read_bytes())
            for row in report['artifacts']:
                assets.append(dict(id=len(assets)+1, uploader=bot, state='uploaded',
                                   name=row['file'], size=row['size'], digest='sha256:'+row['sha256']))
            for path in ('dist', 'build', 'libclash'):
                if Path(path).exists():
                    shutil.rmtree(path)
        tag = f'pkg-{brand}-b65-r88-a1'
        release = dict(id=1, tag_name=tag, target_commitish=revision, draft=True, author=bot,
                       name=f'{brand} (build 65) · run 88', assets=assets,
                       body=f'构建草稿，仅协作者可见。flavor={brand} build=65 source={revision}。以对应 Actions 运行结果为准。')
        env = dict(os.environ, TAG=tag, FLAVOR=brand, DRAFT_ID='1', SDK_REF=sdk, BUILD_NUMBER='65',
                   TARGETS=json.dumps(targets))
        reports = []
        draft = inventory.verify(release, env, receipts, reports=reports)
        result = review.review(draft, reports, env)
        self.assertTrue(result['full_matrix'])
        self.assertEqual(len(result['files']), 11)
        self.assertEqual(result['source_revision'], revision)
        assets[-1]['digest'] = 'sha256:' + '0'*64
        with self.assertRaisesRegex(ValueError, 'differs'):
            inventory.verify(release, env, receipts)


if __name__ == '__main__':
    unittest.main()
