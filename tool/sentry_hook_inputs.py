"""Discover captured Native Assets inputs; never trust arbitrary manifest paths."""
import json
import hashlib
import os
from pathlib import Path


def helper_companion(repo: Path, platform: str, architecture: str) -> Path:
    """Locate the private output of this architecture's successful Helper build."""
    goarch, cpu = {'x64': ('amd64', 'x86_64'), 'arm64': ('arm64', 'aarch64')}[architecture]
    suffix, name = {'windows': ('pc-windows-msvc', 'helper.pdb'),
                    'linux': ('unknown-linux-gnu', 'helper')}[platform]
    tail = Path(f'{cpu}-{suffix}', 'release', name)
    record = repo / '.dart_tool/setup_build_cache/v1' / f'{platform}-{goarch}-helper-release.json'
    if record.is_symlink():
        raise ValueError('invalid_helper_build_record')
    if not record.exists():
        # Older build snapshots may lack the private cache record.
        return repo / 'services/helper' / (os.environ.get('CARGO_TARGET_DIR') or 'target') / tail
    data = json.loads(record.read_text(encoding='utf-8'))
    if not isinstance(data, dict) or data.get('schema') != 1 or not isinstance(data.get('outputs'), list):
        raise ValueError('invalid_helper_build_record')
    outputs = []
    for row in data['outputs']:
        if not isinstance(row, dict) or not isinstance(row.get('path'), str):
            raise ValueError('invalid_helper_build_record')
        stored = Path(row['path'])
        if '..' in stored.parts:
            raise ValueError('invalid_helper_build_record')
        if stored.parts[-3:] == tail.parts:
            outputs.append((repo / stored, row))
    if len(outputs) != 1:
        raise ValueError('ambiguous_or_missing_helper_companion')
    path, row = outputs[0]
    if path.is_symlink() or not path.is_file() or path.stat().st_size != row.get('size'):
        raise ValueError('invalid_helper_companion')
    with path.open('rb') as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    if digest.hexdigest() != row.get('sha256'):
        raise ValueError('helper_companion_checksum_mismatch')
    return path


def rust_inputs(build_root: Path, platform: str):
    root = build_root.resolve()
    parent = root / 'sentry-hook-inputs' / platform
    records = []
    for manifest in sorted(parent.glob('*/manifest.json')):
        if manifest.is_symlink() or not manifest.resolve().is_relative_to(root):
            raise ValueError('unsafe_hook_manifest')
        try:
            data = json.loads(manifest.read_text(encoding='utf-8'))
        except (ValueError, UnicodeError):
            raise ValueError('invalid_hook_manifest_json') from None
        if not isinstance(data, dict):
            raise ValueError('invalid_hook_manifest_object')
        if (type(data.get('schema_version')) is not int or data['schema_version'] != 1
                or data.get('platform') != platform or data.get('architecture') != manifest.parent.name):
            raise ValueError('invalid_hook_manifest_identity')
        if not isinstance(data['architecture'], str) or data['architecture'] not in {'arm', 'arm64', 'x64'}:
            raise ValueError('invalid_hook_architecture')
        companions = data.get('companions')
        if not isinstance(companions, list):
            raise ValueError('invalid_hook_companions')
        files = []
        names = set()
        for index, name in enumerate([data.get('binary'), *companions]):
            if not isinstance(name, str) or not name or Path(name).name != name or '/' in name or '\\' in name or name in {'.','..'}:
                raise ValueError('unsafe_hook_input_name')
            if name in names:
                raise ValueError('duplicate_hook_input_name')
            names.add(name)
            path = manifest.parent / name
            if path.is_symlink() or not path.exists() or not path.resolve().is_relative_to(root):
                raise ValueError('missing_or_unsafe_hook_input')
            if (index == 0 and not path.is_file()) or (index > 0 and not (path.is_file() or path.is_dir())):
                raise ValueError('invalid_hook_input_type')
            files.append(path)
        records.append({'architecture':data['architecture'], 'binary':files[0], 'companions':files[1:]})
    return records
