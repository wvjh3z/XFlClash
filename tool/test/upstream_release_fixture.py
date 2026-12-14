#!/usr/bin/env python3
"""Run the v0.9.5 release contract tests in a prepared, Git-free export.

From the fork checkout (with the upstream commit available locally):
python3 tool/test/upstream_release_fixture.py "$XFLCLASH_TEST_WORKSPACE/XFlclash"
"""
import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[2]
UPSTREAM = 'deba70d80d2af509171f9c6465de9d14719f0399'
FIXTURES = ('.github/workflows/build.yaml', '.github/release_template.md')
TESTS = (
    'test/tool/flutter_pin_test.dart',
    'test/tool/publish_test.dart',
    'test/tool/release_contract_test.dart',
)


def upstream(path):
    return subprocess.check_output(
        ['git', '--no-replace-objects', 'show', f'{UPSTREAM}:{path}'], cwd=ROOT,
        env={**os.environ, 'GIT_NO_LAZY_FETCH': '1'},
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('export', type=Path, help='isolated XFlclash directory')
    root = parser.parse_args().export.resolve(strict=True)
    if root == ROOT or any((p / '.git').exists() for p in (root, *root.parents)):
        parser.error('Refusing to install fixtures in a Git checkout')
    for relative in ('.github/workflows', '.dart_tool/package_config.json', 'pubspec.yaml',
                     'site/assets/app.js', '.github/homebrew_cask_template.rb',
                     'windows/packaging/exe/make_config.yaml', 'macos/packaging/dmg/make_config.yaml',
                     'linux/packaging/deb/make_config.yaml', 'linux/packaging/rpm/make_config.yaml',
                     'linux/packaging/appimage/make_config.yaml'):
        path = root / relative
        if not path.exists():
            parser.error(f'Missing export input: {relative}')
        if path.resolve(strict=True) != path:
            parser.error(f'Refusing linked export path: {relative}')
    # flutter_check.py temporarily rewrites this file to disable both native hooks.
    if (root / 'pubspec.yaml').stat().st_nlink != 1:
        parser.error('Refusing a shared pubspec.yaml')

    # The reviewed tests use a fake delete callback and an explicit loopback API.
    for path in (*TESTS, 'tool/src/publish/prune.dart', 'tool/src/publish/telegram.dart'):
        if (root / path).read_bytes() != upstream(path):
            parser.error(f'Review changes to {path} before running release tests')
    env = {k: v for k, v in os.environ.items() if not k.lower().endswith('_proxy')}
    env.update(NO_PROXY='127.0.0.1,localhost', no_proxy='127.0.0.1,localhost')
    with ExitStack() as cleanup:
        for relative in FIXTURES:
            data = upstream(relative)
            path = root / relative
            with path.open('xb') as fixture:
                cleanup.callback(path.unlink)
                fixture.write(data)
        return subprocess.run(
            [sys.executable, ROOT / 'tool/flutter_check.py', '--no-pub',
             '--reporter', 'expanded', *TESTS],
            cwd=root, env=env,
        ).returncode


if __name__ == '__main__':
    sys.exit(main())
