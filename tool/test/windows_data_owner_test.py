"""Opt-in Win32 activation probe; run from an MSVC developer environment."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(
    sys.platform == 'win32' and os.environ.get('XBOARD_NATIVE_FOCUS_TEST') == '1',
    'requires an explicitly authorized Windows test host',
)
class WindowsDataOwnerTest(unittest.TestCase):
    def test_only_the_registered_runner_receives_another_installation(self):
        source = Path(__file__).resolve().parent / 'fixtures/windows_data_owner.cpp'
        with tempfile.TemporaryDirectory(prefix='xb-data-owner-') as workspace:
            owner = Path(workspace) / 'probe.exe'
            duplicate = Path(workspace) / 'other install' / owner.name
            duplicate.parent.mkdir()
            subprocess.run(
                ['cl', '/nologo', '/std:c++17', '/EHsc', '/W4', '/WX', '/utf-8',
                 '/DNOMINMAX', source, '/Fe:probe.exe', '/link', 'user32.lib'],
                cwd=workspace, check=True, timeout=90,
            )
            shutil.copyfile(owner, duplicate)
            subprocess.run([owner, duplicate], cwd=workspace, check=True, timeout=15)


if __name__ == '__main__':
    if '--require-native' in sys.argv:
        sys.argv.remove('--require-native')
        if getattr(WindowsDataOwnerTest, '__unittest_skip__', False):
            raise SystemExit('Requires Windows and XBOARD_NATIVE_FOCUS_TEST=1')
    unittest.main()
