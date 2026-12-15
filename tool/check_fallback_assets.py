"""Verify selected encrypted fallback in APKs, desktop bundles and final Linux packages.

Windows and macOS checks cover bundle inputs. No secrets appear in reports.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
from apk_archive import ApkArchive


def _asset_block(data):
    pattern = rb'(?m)^    # xboard-fallback-assets:begin\r?\n(.*?)^    # xboard-fallback-assets:end'
    matches = list(re.finditer(pattern, data, re.S))
    if len(matches) != 1:
        raise ValueError('fallback_asset_markers_invalid')
    lines = [s.strip() for s in matches[0][1].splitlines() if s.strip() and not s.strip().startswith(b'#')]
    if len(lines) != 1 or not re.fullmatch(rb'- flavors/brand_[ab]/assets/(?:fallback\.bin)?', lines[0]):
        raise ValueError('fallback_asset_entry_invalid')
    return matches[0]


def canonical_pubspec(data):
    """Ignore ONLY the controlled brand entry when binding local build sources."""
    block = _asset_block(data)
    return data[:block.start()] + b'    # selected-fallback-entry' + data[block.end():]


def restore_pubspec_asset_block(original, current, flavor):
    """Undo our exact injected block, preserving every byte outside it.

    A deleted/malformed/edited block is a conflict, never a reason to overwrite
    the entire file. Caller preserves it and stops release promotion.
    """
    if current == original:
        return current
    if flavor not in ('brand_a', 'brand_b'):
        raise ValueError('fallback_restore_brand_missing')
    before, now = _asset_block(original), _asset_block(current)
    if before[0] == now[0]:
        return current
    newline = b'\r\n' if b'\r\n' in original else b'\n'
    injected = newline.join([b'    # xboard-fallback-assets:begin',
        f'    - flavors/{flavor}/assets/fallback.bin'.encode(),
        b'    # xboard-fallback-assets:end'])
    if now[0] != injected:
        raise ValueError('fallback_restore_conflict')
    return current[:now.start()] + before[0] + current[now.end():]


def verify(root, flavor, platform, *, packages=(), build_root=None, linux_context=None):
    root = Path(root).resolve()
    if flavor not in ('brand_a','brand_b') or platform not in ('android','windows','macos','linux'):
        raise ValueError('invalid_fallback_target')
    relative = f'flavors/{flavor}/assets/fallback.bin'
    source = root / relative
    if source.is_symlink() or not source.resolve().is_relative_to(root) or not source.is_file() or not source.stat().st_size:
        raise ValueError('missing_fallback_source')
    expected = source.read_bytes()
    checked = []
    if platform == 'android':
        if not packages:
            raise ValueError('no_apks_for_fallback_check')
        for package in packages:
            with ApkArchive(package) as archive:
                names = archive.namelist()
                wanted = 'assets/flutter_assets/'+relative
                fallbacks = [n for n in names if n.startswith('assets/flutter_assets/flavors/') and n.endswith('/fallback.bin')]
                if fallbacks != [wanted] or archive.read(wanted) != expected:
                    raise ValueError('apk_fallback_missing_mixed_or_changed')
                logo = 'assets/flutter_assets/assets/images/icon.png'
                if names.count(logo) != 1 or archive.read(logo) != (root / f'flavors/{flavor}/assets/icons/{flavor}.png').read_bytes():
                    raise ValueError('apk_in_app_logo_missing_or_wrong_brand')
            checked.append(Path(package).name)
    else:
        build = Path(build_root) if build_root else root/'build'
        patterns = {
            'windows':['windows/*/runner/Release/data/flutter_assets'],
            'linux':['linux/*/release/bundle/data/flutter_assets'],
            'macos':['macos/Build/Products/Release/*.app/Contents/Frameworks/App.framework/Resources/flutter_assets',
                     'macos/Build/Products/Release/*.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets'],
        }
        roots = {p.resolve() for pattern in patterns[platform] for p in build.glob(pattern) if p.is_dir()}
        if len(roots) != 1:
            raise ValueError('missing_or_ambiguous_flutter_asset_bundle')
        assets = roots.pop()
        if not assets.is_relative_to(build.resolve()):
            raise ValueError('asset_bundle_outside_build')
        fallbacks = list((assets/'flavors').rglob('fallback.bin'))
        wanted = assets/relative
        if fallbacks != [wanted] or wanted.is_symlink() or not wanted.resolve().is_relative_to(assets) or wanted.read_bytes() != expected:
            raise ValueError('bundle_fallback_missing_mixed_or_changed')
        checked.append('desktop_flutter_bundle')
        if platform == 'linux' and (packages or linux_context is not None):
            import subprocess
            import tarfile
            from verify_linux_packages import PackageError, verify_package_fallback
            if not packages or not linux_context or linux_context.get('flavor') != flavor:
                raise ValueError('invalid_linux_fallback_target')
            arch = {'amd64': 'x64', 'arm64': 'arm64'}[linux_context['arch']]
            if assets != (build/'linux'/arch/'release/bundle/data/flutter_assets').resolve():
                raise ValueError('linux_fallback_bundle_architecture_mismatch')
            for package in map(Path, packages):
                try:
                    verify_package_fallback(package, linux_context, expected)
                except (PackageError, subprocess.SubprocessError, tarfile.TarError) as error:
                    raise ValueError('linux_fallback_missing_mixed_or_changed') from error
                checked.append(package.name)
    return {'passed':True,'flavor':flavor,'platform':platform,'checked':checked,
            'fallback_sha256':hashlib.sha256(expected).hexdigest()}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--context',type=Path,default=Path('build/release-context.json'))
    parser.add_argument('--dist',type=Path,default=Path('dist'))
    args=parser.parse_args()
    from release_pipeline import read_context, verified_files, write_json
    evidence=Path('build/fallback-assets-evidence.json')
    write_json(evidence,{'passed':False})
    c=read_context(args.context)
    packages=verified_files(c,args.dist,Path('build/release-artifacts.json'))
    report=verify(Path.cwd(),c['flavor'],c['platform'],
                  packages=packages if c['platform'] in ('android','linux') else (),
                  linux_context=c if c['platform']=='linux' else None)
    write_json(evidence,report)
    print('Selected fallback matches the packaged Flutter assets')


if __name__=='__main__':
    try:main()
    except (ValueError,OSError,KeyError):
        raise SystemExit('Fallback asset verification failed')
