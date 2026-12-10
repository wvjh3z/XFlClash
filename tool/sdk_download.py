"""Bounded recovery for idempotent SDK preparation, not builds or publication."""
import os
from pathlib import Path
import shutil
import sys

from pub_get_retry import execute_cancellable


def fetch(command, budget):
    code, _ = execute_cancellable(command, Path.cwd(), os.environ, attempts=2,
                                  attempt_timeout=budget, total_timeout=budget, delays=(10,),
                                  emit=lambda line: print(line.replace('[pub-get', '[sdk-fetch', 1), flush=True))
    if code:
        raise RuntimeError(f'{Path(command[0]).name} dependency preparation failed (exit {code})')


if __name__ == '__main__':
    if sys.argv[1:] != ['--precache-macos'] or sys.platform != 'darwin':
        sys.exit('Expected --precache-macos on a macOS runner')
    flutter = shutil.which('flutter')
    if not flutter:
        sys.exit('Flutter launcher is missing')
    fetch([flutter, 'precache', '--macos'], 120)
