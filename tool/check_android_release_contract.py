#!/usr/bin/env python3
"""Read actual APK metadata and enforce cross-entry Android release contracts."""
from dataclasses import dataclass
from functools import cached_property
import hashlib
import json
import itertools
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import subprocess
import xml.etree.ElementTree as ET
from apk_archive import ApkArchive

ROOT = Path(__file__).resolve().parents[1]
POLICY = json.loads((ROOT / 'tool/android_version_policy.json').read_text(encoding='utf-8'))
BRANDS = json.loads((ROOT / 'tool/identity/brands.json').read_text(encoding='utf-8'))
OFFICIAL_MIN_SDK = 24  # android/gradle/libs.versions.toml and the supported device floor.
# SHA-256 of the DER signer, verified independently against both APKs from
# A62 (#243) and B63 (#238). Never derive these pins from the active keystore.
SIGNER_SHA256 = {
    'brand_a': '7e46139d6239bfda3d5ccd413d87db56512772a0e6845836d287e51f41c4a33b',
    'brand_b': '1d5a4a106ea909421db90465be63e264eb0c53b937455e1f5d47aa0d425a544d',
}


def historical_signer(flavor, certificate):
    digest = hashlib.sha256(certificate).hexdigest()
    if not certificate or SIGNER_SHA256.get(flavor) != digest:
        raise ValueError('Keystore does not match historical Android brand certificate')
    return digest


def validate_crisp_contract(contract):
    if contract.get('schema_version') != 3 or not isinstance(contract.get('resources'), dict) or not contract['resources']:
        raise ValueError('Invalid Crisp resource mapping schema')
    assets = contract.get('web_assets')
    if (not isinstance(assets, list) or not assets
            or any(not isinstance(path, str) or not path.startswith('assets/crisp-client/')
                   or '..' in path.split('/') for path in assets)
            or len(set(assets)) != len(assets)
            or not all('assets/crisp-client/' + name in assets for name in ('index.html', 'crisp-client.js', 'crisp-client.css'))):
        raise ValueError('Invalid Crisp web asset inventory')
    for identifier, runtime in contract['resources'].items():
        if not re.fullmatch(r'[a-z]+/[A-Za-z0-9_]+', identifier) or not isinstance(runtime, str) or not re.fullmatch(r'[A-Za-z0-9_.]+', runtime):
            raise ValueError('Invalid Crisp resource name')
        if identifier.split('/', 1)[1] != runtime.replace('.', '_'):
            raise ValueError('Crisp runtime name does not match its R identifier')
    return contract


CRISP_CONTRACT = validate_crisp_contract(json.loads((ROOT / 'tool/crisp_resource_contract.json').read_text(encoding='utf-8')))
CHANNELS = ('service', 'core', 'app', 'battery', 'battery/optimization', 'tile')
OFFICIAL_ABIS = ('armeabi-v7a', 'arm64-v8a')
REQUIRED_LIBRARIES = ('libapp.so', 'libflutter.so', 'libclash.so', 'librust_api.so')
ELF_LAYOUTS = {'armeabi-v7a': (1, 40), 'arm64-v8a': (2, 183), 'x86_64': (2, 62)}
INSTALLER_CHANNEL = 'com.follow.clash/apk_installer'
UPDATE_PROVIDER = 'com.follow.clash.xboard.UpdateFileProvider'
REGISTRANT = 'Lio/flutter/plugins/GeneratedPluginRegistrant;'
FLUTTER_ENGINE = 'Lio/flutter/embedding/engine/FlutterEngine;'
PLUGIN_REGISTRY = 'Lio/flutter/embedding/engine/plugins/PluginRegistry;'
FLUTTER_PLUGIN = 'Lio/flutter/embedding/engine/plugins/FlutterPlugin;'
METHOD_CHANNEL = 'Lio/flutter/plugin/common/MethodChannel;'
HANDLER = 'Lio/flutter/plugin/common/MethodChannel$MethodCallHandler;'
METHOD_CALL = 'Lio/flutter/plugin/common/MethodCall;'
RESULT = 'Lio/flutter/plugin/common/MethodChannel$Result;'
ATTACH = '(Lio/flutter/embedding/engine/plugins/FlutterPlugin$FlutterPluginBinding;)V'
ON_CALL = f'({METHOD_CALL}{RESULT})V'
INSTALL = 'installApk:(Ljava/lang/String;)V'
CONFIG_HEADER = re.compile(r'\s*config ([^:]+?)(?: flags=0x[\da-fA-F]+(?: \[[^]]+\])*)?:\s*')


def version_code(build):
    if type(build) is not int or not 0 < build <= POLICY['maximum'] - POLICY['offset']:
        raise ValueError('Invalid Android product build number')
    return POLICY['offset'] + build


def resource_value_is_usable(value):
    if value.strip() == '<bag>':
        return True
    scalar = re.match(r't=0x([0-9a-fA-F]+)\s+d=0x([0-9a-fA-F]+)\b', value)
    if not scalar:
        return False
    kind, data = (int(part, 16) for part in scalar.groups())
    # TYPE_NULL (including @empty) and zero reference/attribute targets are
    # unusable. Scalar zero remains valid: false, integer 0, transparent color.
    return kind != 0 and not (kind in (1, 2, 7, 8) and data == 0)


class ResourceConfigurationUncertain(ValueError):
    """A qualifier changes reference flow but its selection is not modeled."""


_CONFIG_AXES = {'ldltr': ('direction', 'ltr'), 'ldrtl': ('direction', 'rtl'),
                'port': ('orientation', 'port'), 'land': ('orientation', 'land'),
                'notnight': ('night', False), 'night': ('night', True)}


def parse_resource_configuration(label):
    result = {'version': 0}
    if label == '(default)':
        return result
    for token in label.split('-'):
        if token in _CONFIG_AXES:
            key, value = _CONFIG_AXES[token]
        elif re.fullmatch(r'v[0-9]+', token):
            key, value = 'version', int(token[1:])
        else:
            return None
        if key in result and key != 'version':
            return None
        result[key] = value
    return result


def resource_flow(value):
    if not resource_value_is_usable(value):
        return ('invalid', 0)
    if value.strip() == '<bag>':
        return ('leaf', 0)
    scalar = re.match(r't=0x([0-9a-fA-F]+)\s+d=0x([0-9a-fA-F]+)\b', value)
    kind, data = (int(part, 16) for part in scalar.groups())
    return ('reference', data) if kind in (1, 7) else ('leaf', 0)


def select_resource_value(values, context):
    # Configuration-invariant valid terminals or identical references need no
    # qualifier emulation (e.g. translated strings or density-specific images).
    flows = {resource_flow(value) for value in values.values()}
    if len(flows) == 1 and next(iter(flows))[0] != 'invalid':
        if '(default)' in values:
            return values['(default)']
        # Density variants can legitimately omit default resources. Collapse
        # only identical flows and only if the API level has an available entry.
        density = r'(?:ldpi|mdpi|tvdpi|hdpi|xhdpi|xxhdpi|xxxhdpi|anydpi|nodpi|[0-9]+dpi)(?:-v([0-9]+))?'
        densities = [(re.fullmatch(density, label), value) for label, value in values.items()]
        if all(match for match, value in densities):
            available = [value for match, value in densities if int(match[1] or 0) <= context['version']]
            return available[0] if available else None
    candidates = []
    for label, value in values.items():
        config = parse_resource_configuration(label)
        if config is None:
            raise ResourceConfigurationUncertain('Unsupported resource configuration: ' + label)
        if config['version'] > context['version']:
            continue
        if any(key in config and config[key] != context[key] for key in ('direction', 'orientation', 'night')):
            continue
        # Android qualifier priority: layout direction, orientation, UI/night,
        # then API level. Do not rank only by number of qualifier tokens.
        rank = tuple(int(key in config) for key in ('direction', 'orientation', 'night')) + (config['version'],)
        candidates.append((rank, value))
    if not candidates:
        return None
    rank = max(rank for rank, value in candidates)
    winners = [value for candidate_rank, value in candidates if candidate_rank == rank]
    if len({resource_flow(value) for value in winners}) != 1:
        raise ResourceConfigurationUncertain('Ambiguous resource configuration selection')
    return winners[0]


def verify_crisp_resources(dump, package, *, min_sdk=24):
    expected = {identifier.split('/', 1)[0] + '/' + runtime
                for identifier, runtime in CRISP_CONTRACT['resources'].items()}
    entries, names, roots = {}, {}, {}
    invalid = set()
    configuration = '(default)'
    pattern = r'^\s*resource (0x[0-9a-fA-F]+) ([\w.]+):([\w]+)/([\w.]+):\s*(.*)$'
    for line in dump.splitlines():
        header = CONFIG_HEADER.fullmatch(line)
        if header:
            configuration = header[1]
            continue
        match = re.match(pattern, line)
        if not match:
            continue
        identifier, owner, kind, name, value = match.groups()
        identifier = int(identifier, 16)
        if identifier == 0 or owner != package:
            continue
        resource = kind + '/' + name
        if identifier in names and names[identifier] != resource:
            invalid.add(identifier)
        names[identifier] = resource
        values = entries.setdefault(identifier, {})
        if configuration in values and values[configuration] != value:
            invalid.add(identifier)
        values[configuration] = value
        if resource in expected:
            roots.setdefault(resource, set()).add(identifier)


    missing = {resource for resource in expected if len(roots.get(resource, ())) != 1}
    ambiguous_ids = invalid
    # Qualifier transitions partition the supported device space. API values
    # between boundaries have identical selection, so no per-version loop.
    versions = {min_sdk}
    axes = {'direction': ['ltr'], 'orientation': ['port'], 'night': [False]}
    for values in entries.values():
        for label in values:
            api = re.search(r'(?:^|-)v([0-9]+)$', label)
            if api and int(api[1]) >= min_sdk: versions.add(int(api[1]))
            config = parse_resource_configuration(label)
            if config is None:
                continue
            if config['version'] >= min_sdk:
                versions.add(config['version'])
            if 'direction' in config: axes['direction'] = ['ltr', 'rtl']
            if 'orientation' in config: axes['orientation'] = ['port', 'land']
            if 'night' in config: axes['night'] = [False, True]
    uncertain = set()
    for direction, orientation, night, version in itertools.product(axes['direction'], axes['orientation'], axes['night'], sorted(versions)):
        context = dict(direction=direction, orientation=orientation, night=night, version=version)
        pending = [identifier for ids in roots.values() for identifier in ids]
        dependencies, parents = {}, {}
        invalid, unknown = set(ambiguous_ids), set()
        while pending:
            identifier = pending.pop()
            if identifier in dependencies:
                continue
            dependencies[identifier] = set()
            if identifier not in entries:
                invalid.add(identifier)
                continue
            try:
                value = select_resource_value(entries[identifier], context)
            except ResourceConfigurationUncertain:
                unknown.add(identifier)
                continue
            if value is None or not resource_value_is_usable(value):
                invalid.add(identifier)
                continue
            flow, target = resource_flow(value)
            if flow != 'reference' or target >> 24 == 0x01:
                continue
            dependencies[identifier].add(target)
            parents.setdefault(target, set()).add(identifier)
            pending.append(target)
        remaining = {identifier: len(targets) for identifier, targets in dependencies.items()}
        ready = [identifier for identifier, count in remaining.items() if count == 0]
        resolved = set()
        while ready:
            identifier = ready.pop()
            resolved.add(identifier)
            for parent in parents.get(identifier, ()):
                if identifier in invalid: invalid.add(parent)
                if identifier in unknown: unknown.add(parent)
                remaining[parent] -= 1
                if remaining[parent] == 0: ready.append(parent)
        invalid.update(set(dependencies) - resolved)
        for resource, identifiers in roots.items():
            if identifiers & invalid: missing.add(resource)
            if identifiers & unknown: uncertain.add(resource)
    if missing:
        names = sorted(missing)
        raise ValueError('APK Crisp runtime resources missing or unusable (' + str(len(names)) + '): ' + ', '.join(names[:8]))
    if uncertain:
        raise ResourceConfigurationUncertain('Crisp reference configurations require explicit review: ' + ', '.join(sorted(uncertain)[:8]))
    return len(CRISP_CONTRACT['resources'])


def named_abi(apk):
    stem = Path(apk).stem
    return next((abi for abi in ELF_LAYOUTS if stem == abi or stem.endswith('-' + abi)), None)


def verify_native_elf(data, abi):
    if (abi not in ELF_LAYOUTS or len(data) < 64 or
            data[:7] != b'\x7fELF' + bytes([ELF_LAYOUTS[abi][0], 1, 1]) or
            struct.unpack_from('<HH', data, 16) != (3, ELF_LAYOUTS[abi][1])):
        raise ValueError('APK native ELF does not match ABI: ' + abi)


def verify_installer_aot(data, abi, package):
    """Only count literals in allocated Dart data, not ZIP/ELF metadata or debug strings."""
    verify_native_elf(data, abi)
    wide = data[4] == 2
    header = struct.unpack_from('<HHIQQQIHHHHHH' if wide else '<HHIIIIIHHHHHH', data, 16)
    start = header[5]
    stride, count, strings = header[-3:]
    section = struct.Struct('<IIQQQQIIQQ' if wide else '<10I')
    if (stride != section.size or
            start + count * stride > len(data) or not 0 < strings < count):
        raise ValueError('APK installer invalid Dart ELF section table')
    sections = [section.unpack_from(data, start + i * stride) for i in range(count)]
    offset, size = sections[strings][4:6]
    if sections[strings][1] != 3 or offset + size > len(data):
        raise ValueError('APK installer invalid Dart ELF names')
    names = data[offset:offset + size]
    found = {}
    for name, kind, flags, _, offset, size, *_ in sections:
        key = names[name:names.find(b'\0', name)]
        if key not in (b'.rodata', b'.text'):
            continue
        if (key in found or kind != 1 or flags & 6 != (6 if key == b'.text' else 2)
                or not size or offset + size > len(data)):
            raise ValueError('APK installer invalid Dart ELF section')
        found[key] = (offset, offset + size)
    if len(found) != 2:
        raise ValueError('APK installer Dart ELF sections missing')
    start, end = found[b'.rodata']
    if data.find((package + '/apk_installer').encode(), start, end) >= 0:
        raise ValueError('APK Dart uses branded native channel: apk_installer')
    for literal in (INSTALLER_CHANNEL, 'installApk'):
        # Dart clustered snapshots pack short Latin-1 strings back to back.
        # The final varint byte marks the end (0x80); bit 0 selects width.
        raw = literal.encode('ascii')
        if len(raw) < 64 and data.find(bytes([0x80 | (len(raw) << 1)]) + raw, start, end) >= 0:
            continue
        # Also accept aligned, zero-padded strings.
        pattern = re.compile(re.escape(raw) + rb'(?![A-Za-z0-9_./])')
        if not any(match.start() == start or data[match.start() - 1] == 0
                   for match in pattern.finditer(data, start, end)):
            raise ValueError('APK Dart installer literal missing: ' + literal)


def update_aliases(values, op):
    """Track object moves, and forget a register when it is overwritten."""
    move = re.fullmatch(r'move-object(?:/\w+)? (v\d+), (v\d+)', op)
    if move:
        values[move[1]] = values.get(move[2])
    elif not op.startswith(('invoke-', 'iput', 'sput', 'aput', 'check-cast', 'if-', 'return', 'throw')):
        dest = re.match(r'\S+ (v\d+)\b', op)
        if dest:
            values.pop(dest[1], None)


def registered_plugins(instructions, parameter):
    """Follow registerWith's normal path to the kept PluginRegistry.add API."""
    offsets = {pc: index for index, (pc, _) in enumerate(instructions)}
    if len(offsets) != len(instructions) or offsets.get(0) != 0:
        return set()
    values, plugins = {parameter: 'engine'}, set()
    getter = False
    visited, index = set(), 0
    while index is not None and index < len(instructions) and index not in visited:
        visited.add(index)
        _, op = instructions[index]
        index += 1
        if op == 'return-void':
            return plugins
        # D8/R8 may jump over per-plugin catch blocks. Preserve live registers
        # across the jump, but move-result must immediately follow its invoke.
        jump = re.fullmatch(r'goto(?:/16|/32)? ([0-9a-f]+)', op)
        if jump:
            index = offsets.get(int(jump[1], 16))
            getter = False
            continue
        if op.startswith(('goto', 'if-', 'return', 'throw', 'packed-switch', 'sparse-switch', 'move-exception')):
            break
        # R8 can inline FlutterEngine.getPlugins() into a field load.
        field = re.fullmatch(r'iget-object (v\d+), (v\d+), (L[^;]+;)\.[^:]+:' + PLUGIN_REGISTRY, op)
        result = re.fullmatch(r'move-result-object (v\d+)', op)
        from_engine = (field and field[3] == FLUTTER_ENGINE and values.get(field[2]) == 'engine') or (result and getter)
        call = re.fullmatch(r'invoke-virtual(?:/range)? \{(v\d+)\}, (L[^;]+;)\.getPlugins:\(\)' + PLUGIN_REGISTRY, op)
        getter = call and call[2] == FLUTTER_ENGINE and values.get(call[1]) == 'engine'
        if from_engine:
            values[(field or result)[1]] = 'registry'
            continue
        new = re.fullmatch(r'new-instance (v\d+), (L[^;]+;)', op)
        if new:
            values[new[1]] = (new[2], False)
            continue
        invoke = re.fullmatch(r'invoke-(direct|virtual|interface)(?:/range)? \{([^}]*)\}, (L[^;]+;)\.([^:]+):(\(.*\)V)', op)
        if invoke:
            kind, args, owner, method, signature = invoke.groups()
            registers = re.findall(r'v\d+', args)
            if not registers:
                continue
            if kind == 'direct' and method == '<init>' and values.get(registers[0]) == (owner, False):
                values[registers[0]] = (owner, True)
            elif (kind == 'interface' and owner == PLUGIN_REGISTRY and method == 'add'
                  and signature == f'({FLUTTER_PLUGIN})V' and len(registers) == 2
                  and values.get(registers[0]) == 'registry'):
                instance = values.get(registers[1])
                if isinstance(instance, tuple) and instance[1]:
                    plugins.add((instance[0], FLUTTER_PLUGIN))
            continue
        update_aliases(values, op)
    # A missing target, loop or unresolved branch cannot prove registration.
    return set()


def binds_installer(ops, owner, this):
    """Require the named MethodChannel instance to receive this plugin as handler."""
    values, fields = {this: 'this'}, {}
    bound = False
    for _, op in ops:
        if op == 'return-void':
            return bound
        new = re.fullmatch(r'new-instance (v\d+), (L[^;]+;)', op)
        literal = re.fullmatch(r'const-string(?:/jumbo)? (v\d+), "([^"]+)"', op)
        field = re.fullmatch(r'i(put|get)-object (v\d+), (v\d+), (L[^;]+;)\.([^:]+):(L[^;]+;)', op)
        invoke = re.fullmatch(r'invoke-(direct|virtual)(?:/range)? \{([^}]*)\}, (L[^;]+;)\.(.+)', op)
        if new and new[2] == METHOD_CHANNEL:
            values[new[1]] = 'new'
        elif literal and literal[2] == INSTALLER_CHANNEL:
            values[literal[1]] = 'name'
        elif field and field[4] == owner and field[6] == METHOD_CHANNEL and values.get(field[3]) == 'this':
            if field[1] == 'put':
                fields[field[5]] = values.get(field[2])
            else:
                values[field[2]] = fields.get(field[5])
        elif invoke and invoke[3] == METHOD_CHANNEL:
            args = re.findall(r'v\d+', invoke[2])
            if (invoke[1] == 'direct' and invoke[4].startswith('<init>:(Lio/flutter/plugin/common/BinaryMessenger;Ljava/lang/String;')
                    and len(args) >= 3 and values.get(args[0]) == 'new' and values.get(args[2]) == 'name'):
                values[args[0]] = 'installer'
            elif (invoke[1] == 'virtual' and invoke[4] == f'setMethodCallHandler:({HANDLER})V'
                  and len(args) == 2 and values.get(args[0]) == 'installer'):
                # Registration is only effective if it survives attachment.
                bound = values.get(args[1]) == 'this'
        elif op.startswith('if-'):
            # Only a null check on the just-constructed channel is known to
            # fall through. Never scan past a branch that can skip binding.
            guard = re.fullmatch(r'if-eqz (v\d+), [0-9a-f]+', op)
            if not guard or values.get(guard[1]) != 'installer':
                return False
        elif op.startswith(('return', 'throw', 'goto', 'packed-switch', 'sparse-switch')):
            return False
        else:
            update_aliases(values, op)
    return False


def dispatch_path(ops, offsets, owner, first, *, matches):
    """Follow one normal path through the kept Kotlin handler, with a non-null path argument.

    Run with both comparison outcomes. Unknown branches, missing targets and loops
    are not evidence of dispatch. DEX move-result must immediately follow its invoke.
    """
    values = {f'v{first}': 'this', f'v{first + 1}': 'call', f'v{first + 2}': 'result'}
    pending, index = None, 0
    visited, events = set(), []
    while index is not None and index < len(ops) and index not in visited:
        visited.add(index)
        _, op = ops[index]
        index += 1
        previous, pending = pending, None
        if op == 'return-void':
            return events == (['install', 'success'] if matches else ['notImplemented'])
        branch = re.fullmatch(r'if-(eqz|nez) (v\d+), ([0-9a-f]+)', op)
        jump = re.fullmatch(r'goto(?:/\d+)? ([0-9a-f]+)', op)
        if branch:
            condition = values.get(branch[2])
            if condition not in ('comparison', 'path'):
                return False
            nonzero = matches if condition == 'comparison' else True
            if nonzero == (branch[1] == 'nez'):
                index = offsets.get(int(branch[3], 16))
            continue
        if jump:
            index = offsets.get(int(jump[1], 16))
            continue
        if op.startswith(('if-', 'goto', 'throw', 'return', 'packed-switch', 'sparse-switch')):
            return False

        field = re.fullmatch(r'iget-object (v\d+), (v\d+), Lio/flutter/plugin/common/MethodCall;\.method:Ljava/lang/String;', op)
        literal = re.fullmatch(r'const-string(?:/jumbo)? (v\d+), "(installApk|path)"', op)
        move = re.fullmatch(r'move-result(-object)? (v\d+)', op)
        invoke = re.fullmatch(r'invoke-(\w+)(?:/range)? \{([^}]*)\}, (.+)', op)
        if field and values.get(field[2]) == 'call':
            values[field[1]] = 'method'
        elif literal:
            values[literal[1]] = 'literal:' + literal[2]
        elif move and previous:
            if bool(move[1]) != (previous == 'path'):
                return False
            values[move[2]] = previous
        elif invoke:
            kind, registers, target = invoke.groups()
            args = [values.get(reg) for reg in re.findall(r'v\d+', registers)]
            if (kind == 'virtual' and target == 'Ljava/lang/String;.equals:(Ljava/lang/Object;)Z'
                    and len(args) == 2 and set(args) == {'method', 'literal:installApk'}):
                pending = 'comparison'
            elif (kind == 'virtual' and target == METHOD_CALL + '.argument:(Ljava/lang/String;)Ljava/lang/Object;'
                  and args == ['call', 'literal:path']):
                pending = 'path'
            elif kind == 'direct' and target == owner + '.' + INSTALL and args == ['this', 'path']:
                events.append('install')
            elif target.startswith(RESULT + '.'):
                if kind != 'interface' or not args or args[0] != 'result':
                    return False
                if target == RESULT + '.notImplemented:()V' and len(args) == 1:
                    events.append('notImplemented')
                elif target == RESULT + '.success:(Ljava/lang/Object;)V' and len(args) == 2:
                    events.append('success')
                else:
                    return False
        else:
            update_aliases(values, op)
    return False


def launches_installer(ops, throwing_helpers=()):
    """No normal exit may bypass startActivity. Invalid context/file paths throw."""
    offsets = {pc: index for index, (pc, _) in enumerate(ops)}
    if len(offsets) != len(ops):
        return False
    pending, visited, launched = [0], set(), False
    while pending:
        index = pending.pop()
        if index in visited:
            continue
        if index >= len(ops):
            return False
        visited.add(index)
        _, op = ops[index]
        if re.fullmatch(r'invoke-virtual(?:/range)? \{v\d+, v\d+\}, '
                        r'Landroid/content/Context;\.startActivity:\(Landroid/content/Intent;\)V', op):
            launched = True
            continue
        if op.startswith('throw '):
            continue
        helper = re.fullmatch(r'invoke-static(?:/range)? \{v\d+\}, (L[^;]+;\.[^:]+:\(Ljava/lang/String;\)V)', op)
        if helper and helper[1] in throwing_helpers:
            continue
        if op.startswith(('return', 'packed-switch', 'sparse-switch')):
            return False
        if op.startswith(('if-', 'goto')):
            target = re.search(r' ([0-9a-f]+)$', op)
            if not target or int(target[1], 16) not in offsets:
                return False
            pending.append(offsets[int(target[1], 16)])
            if op.startswith('goto'):
                continue
        pending.append(index + 1)
    return launched


def throws_install_error(ops):
    """Recognize only straight-line R8 outlines constructing and throwing the same exception."""
    if len(ops) != 3 or ops[0][0] != 0:
        return False
    new = re.fullmatch(r'new-instance (v\d+), Ljava/lang/IllegalStateException;', ops[0][1])
    return bool(new and re.fullmatch(
        rf'invoke-direct(?:/range)? \{{{new[1]}, v\d+\}}, Ljava/lang/IllegalStateException;\.<init>:\(Ljava/lang/String;\)V',
        ops[1][1]) and ops[2][1] == 'throw ' + new[1])


def installer_methods(lines, definitions):
    """Stream dexdump, retaining only one relevant method at a time."""
    owner, name, interfaces, header, ops, candidate = '', '', set(), {}, [], ''
    for line in itertools.chain(lines, [b'  Class descriptor']):
        if line.startswith((b'  Class descriptor', b'      name ')):
            if ops:
                yield owner, interfaces, name, header, ops
            name, header, ops, candidate = '', {}, [], ''
            value = line.partition(b"'")[2].partition(b"'")[0].decode('utf-8', 'replace')
            if line.startswith(b'  Class descriptor'):
                owner, interfaces = value, set()
                if owner in definitions:
                    definitions[owner] += 1
            elif (owner == REGISTRANT and value == 'registerWith' or
                  HANDLER in interfaces and value in ('onAttachedToEngine', 'onMethodCall', 'installApk')):
                name = value
            else:
                candidate = value
        elif candidate and line.startswith(b'      type '):
            if line.partition(b"'")[2].partition(b"'")[0] == b'(Ljava/lang/String;)V':
                name = candidate
                header['type'] = '(Ljava/lang/String;)V'
            candidate = ''
        elif line.startswith(b'    #'):
            interface = re.fullmatch(rb"    #\d+\s+: '(L[^;]+;)'\s*", line)
            if interface:
                interfaces.add(interface[1].decode('utf-8', 'replace'))
        elif name:
            attr = re.match(rb'      (type|access|registers|ins)\s+: (.+)', line)
            if attr:
                header[attr[1].decode()] = attr[2].decode('utf-8', 'replace').strip("'\r")
            instruction = re.match(rb'^[0-9a-f]+:\s+[0-9a-f ]+\|([0-9a-f]+): (.+)', line)
            if instruction:
                op = instruction[2].split(b' // ', 1)[0].decode('utf-8', 'replace').rstrip()
                ops.append((int(instruction[1], 16), op))


def verify_installer_disassembly(lines, package):
    provider = 'L' + UPDATE_PROVIDER.replace('.', '/') + ';'
    definitions = {provider: 0, REGISTRANT: 0}
    registered, bound, handlers = set(), set(), set()
    install_methods, throwing_helpers = {}, set()
    for owner, interfaces, name, header, ops in installer_methods(lines, definitions):
        access, signature = header.get('access', ''), header.get('type', '')
        if 'STATIC' in access and signature == '(Ljava/lang/String;)V' and throws_install_error(ops):
            throwing_helpers.add(f'{owner}.{name}:{signature}')
            continue
        if name == 'installApk':
            if 'PRIVATE' in access and 'STATIC' not in access and name + ':' + signature == INSTALL:
                install_methods[owner] = ops
            continue
        if 'PUBLIC' not in access or ('STATIC' in access) != (name == 'registerWith'):
            continue
        # DEX places incoming parameters in the last registers. For a virtual
        # method the first of those is this; registerWith has one engine input.
        inputs = int(header.get('ins', 0))
        first = int(header.get('registers', 0)) - inputs
        if first < 0:
            continue
        if name == 'registerWith' and inputs == 1 and signature == f'({FLUTTER_ENGINE})V':
            registered.update(registered_plugins(ops, f'v{first}'))
        elif name == 'onAttachedToEngine' and inputs == 2 and signature == ATTACH:
            if (not any(f'"{package}/apk_installer"' in op for _, op in ops)
                    and binds_installer(ops, owner, f'v{first}')):
                bound.update((owner, interface) for interface in interfaces - {HANDLER})
        elif name == 'onMethodCall' and inputs == 3 and signature == ON_CALL:
            offsets = {pc: index for index, (pc, _) in enumerate(ops)}
            if len(offsets) == len(ops) and all(dispatch_path(ops, offsets, owner, first, matches=match)
                                                for match in (True, False)):
                handlers.add(owner)
    if definitions[provider] != 1:
        raise ValueError('APK update provider DEX class missing or duplicated')
    if definitions[REGISTRANT] != 1 or not registered:
        raise ValueError('APK Flutter generated plugin registration missing or ambiguous')
    installers = {owner for owner, ops in install_methods.items() if launches_installer(ops, throwing_helpers)}
    attached = {owner for owner, _ in registered & bound}
    if len(attached & handlers & installers) != 1:
        raise ValueError('APK registered installer MethodChannel binding or handler implementation missing: '
                         f'bound={len(attached)}, dispatched={len(attached & handlers)}, '
                         f'launched={len(attached & installers)}')


def verify_installer_dex(apk, aapt, package):
    # SDK validates/disassembles the actual multidex APK. Never capture the
    # complete listing (hundreds of MB, including unrelated private literals).
    tool = Path(aapt).with_name('dexdump.exe' if os.name == 'nt' else 'dexdump')
    with subprocess.Popen([str(tool), '-d', '-n', str(apk)], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL) as process:
        try:
            verify_installer_disassembly(process.stdout, package)
        except BaseException:
            process.kill()
            raise
        if process.wait():
            raise ValueError('APK DEX disassembly failed')


def apk_xml(aapt, apk, entry):
    """Build the element hierarchy from compiled binary XML, not source files."""
    result = subprocess.run([str(aapt), 'dump', 'xmltree', str(apk), entry],
                            capture_output=True, check=True, timeout=60)
    document = ET.Element('document')
    stack = [(-1, document)]
    for line in result.stdout.decode('utf-8').splitlines():
        text = line.lstrip()
        depth = len(line) - len(text)
        if text.startswith('N: ') or not text:
            continue
        while stack[-1][0] >= depth:
            stack.pop()
        parent = stack[-1][1]
        element = re.fullmatch(r'E: (\S+)(?: \(line=\d+\))?', text)
        if element:
            stack.append((depth, ET.SubElement(parent, element[1])))
            continue
        attr = re.fullmatch(r'A: ([^=(]+)(?:\(0x[\da-fA-F]+\))?=(.*)', text)
        if not attr or attr[1] in parent.attrib:
            raise ValueError('APK installer XML structure not recognized')
        raw = attr[2]
        string = re.fullmatch(r'"([^"]*)"(?: \(Raw: ".*"\))?', raw)
        boolean = re.fullmatch(r'\(type 0x12\)0x([0-9a-fA-F]+)', raw)
        parent.set(attr[1], string[1] if string else
                   ('true' if int(boolean[1], 16) else 'false') if boolean else raw)
    if len(document) != 1:
        raise ValueError('APK installer XML root missing or ambiguous')
    return document[0]


def verify_update_provider(apk, aapt, package, entries):
    if entries.count('AndroidManifest.xml') != 1 or entries.count('resources.arsc') != 1:
        raise ValueError('APK manifest or resources missing or duplicated')
    manifest = apk_xml(aapt, apk, 'AndroidManifest.xml')
    apps = manifest.findall('application')
    if (manifest.tag != 'manifest' or manifest.get('package') != package or len(apps) != 1
            or apps[0].get('android:enabled', 'true') != 'true'):
        raise ValueError('APK installer application missing, disabled or mismatched')
    if not any(node.attrib == {'android:name': 'android.permission.REQUEST_INSTALL_PACKAGES'}
               for node in manifest.findall('uses-permission')):
        raise ValueError('APK unrestricted REQUEST_INSTALL_PACKAGES missing')
    authority = package + '.update_provider'
    providers = [p for p in apps[0].findall('provider') if p.get('android:name') == UPDATE_PROVIDER
                 or authority in p.get('android:authorities', '').split(';')]
    required = {'android:name': UPDATE_PROVIDER, 'android:authorities': authority,
                'android:exported': 'false', 'android:grantUriPermissions': 'true'}
    if (len(providers) != 1 or any(providers[0].get(k) != v for k, v in required.items())
            or providers[0].get('android:enabled', 'true') != 'true'
            or set(providers[0].attrib) - required.keys() - {'android:enabled'}):
        raise ValueError('APK installer provider identity, authority or access mismatch')
    provider = providers[0]
    if (len(provider) != 1 or provider[0].tag != 'meta-data' or
            provider[0].get('android:name') != 'android.support.FILE_PROVIDER_PATHS' or
            'android:value' in provider[0].attrib):
        raise ValueError('APK installer provider paths metadata mismatch')
    reference = provider[0].get('android:resource', '')
    if not re.fullmatch(r'@0x[0-9a-fA-F]{8}', reference):
        raise ValueError('APK installer paths resource reference missing')
    # AGP can shorten res/xml/... to res/a.xml. Resolve the actual numeric
    # reference, including every qualified variant, not a guessed ZIP path.
    dump = subprocess.run([str(aapt), 'dump', '--values', 'resources', str(apk)],
                          capture_output=True, check=True, timeout=60)
    config, paths = None, {}
    lines = iter(dump.stdout.decode('utf-8').splitlines())
    for line in lines:
        header = CONFIG_HEADER.fullmatch(line)
        if header:
            config = header[1]
        if not line.lstrip().startswith('resource ' + reference[1:] + ' '):
            continue
        item = re.fullmatch(r'\s*\(string(?:8|16)?\) "(res/[\w./-]+\.xml)"\s*', next(lines, ''))
        if (not item or not config or config in paths or
                not line.split()[2].startswith(package + ':xml/') or 't=0x03 ' not in line):
            raise ValueError('APK installer paths resource invalid or ambiguous')
        paths[config] = item[1]
    if '(default)' not in paths:
        raise ValueError('APK installer default paths resource missing')
    for path in set(paths.values()):
        if entries.count(path) != 1:
            raise ValueError('APK installer paths XML missing or duplicated')
        tree = apk_xml(aapt, apk, path)
        expected = {'external-cache-path': 'update', 'cache-path': 'internal_update'}
        if (tree.tag != 'paths' or tree.attrib or len(tree) != 2 or {e.tag for e in tree} != expected.keys()
                or any(len(e) or e.attrib != {'name': expected[e.tag], 'path': 'update/'} for e in tree)):
            raise ValueError('APK installer provider must share only cache update/ paths')
    return authority


@dataclass(frozen=True)
class OfficialRelease:
    package: str
    version: str
    label: str
    flavor: str

    @classmethod
    def from_inputs(cls, context, defines):
        flavor = context.get('flavor')
        version = context.get('base_version')
        label = defines.get('XB_APP_NAME')
        if (context.get('platform') != 'android' or not isinstance(version, str)
                or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version)):
            raise ValueError('Invalid Android release context or base_version')
        if (flavor not in ('brand_a', 'brand_b') or flavor != defines.get('XB_FLAVOR_ID')
                or defines.get('XB_NATIVE_ID') != BRANDS[flavor]['id']
                or not isinstance(label, str) or not label.strip()):
            raise ValueError('Android release brand identity mismatch')
        return cls(BRANDS[flavor]['id'], version, label, flavor)

    @cached_property
    def certificate(self):
        # prepare_flavor --android-signing installs the selected original store.
        # Both APKs must match this one reference, never a signer from either APK.
        try:
            lines = (ROOT / 'android/local.properties').read_text(encoding='utf-8').splitlines()
            properties = dict(line.split('=', 1) for line in lines if line.startswith(('keyAlias=', 'storePassword=')))
            if not properties.get('keyAlias') or not properties.get('storePassword'):
                raise ValueError
            certificate = subprocess.run(
                ['keytool', '-exportcert', '-keystore', str(ROOT / 'android/app/keystore.jks'),
                 '-alias', properties['keyAlias'], '-storepass:env', 'XB_VERIFY_STORE_PASS'],
                env={**os.environ, 'XB_VERIFY_STORE_PASS': properties['storePassword']},
                capture_output=True, check=True, timeout=120).stdout
            if not certificate:
                raise ValueError
        except (OSError, ValueError, subprocess.SubprocessError):
            # Even the command in CalledProcessError would expose the alias.
            raise ValueError('Original Android brand certificate unavailable') from None
        return historical_signer(self.flavor, certificate)


def verify_signature(apk, aapt, expected):
    from build_android_local import ReleaseError, apk_certificate_sha256

    tools = Path(aapt).parent
    signer = (['java', '-jar', str(tools / 'lib/apksigner.jar')] if os.name == 'nt'
              else [str(tools / 'apksigner')])
    try:
        output = subprocess.run(signer + ['verify', '--print-certs', '--print-certs-pem', str(apk)],
                                capture_output=True, check=True, timeout=120).stdout
        actual = apk_certificate_sha256(output.decode('utf-8'))
    except (OSError, subprocess.SubprocessError, UnicodeError, ReleaseError):
        raise ValueError('APK signature verification failed') from None
    if actual != expected:
        raise ValueError('APK signer does not match the original brand certificate')


def verify_crisp_web_assets(archive):
    assets = [path for path in archive.namelist() if path.startswith('assets/crisp-client/')]
    if (len(assets) != len(set(assets)) or
            not set(CRISP_CONTRACT['web_assets']).issubset(assets) or
            any(not archive.read(path) for path in CRISP_CONTRACT['web_assets'])):
        raise ValueError('APK Crisp web assets missing, duplicated or empty')


def _verify(apk, build, package, aapt, *, min_sdk, resources_dump):
    with ApkArchive(apk) as archive:
        entries = archive.namelist()
        dex_paths = [n for n in entries if re.fullmatch(r'classes\d*\.dex', n)]
        if set(dex_paths) != {'classes' + (str(i) if i > 1 else '') + '.dex' for i in range(1, len(dex_paths) + 1)}:
            raise ValueError('APK non-contiguous or duplicate DEX entries')
        dex = b'\0'.join(archive.read(n) for n in dex_paths)
        aot_paths = [n for n in entries if re.fullmatch(r'lib/[^/]+/libapp\.so', n)]
        if not aot_paths:
            raise ValueError('APK Dart AOT library missing')
        if len(aot_paths) != 1:
            raise ValueError('APK requires exactly one Dart AOT library')
        abi = aot_paths[0].split('/')[1]
        if named_abi(apk) not in (None, abi):
            raise ValueError('APK filename ABI does not match Dart AOT directory')
        native = [n for n in entries if n.startswith('lib/') and n.endswith('.so')]
        if len(set(native)) != len(native) or any(not n.startswith(f'lib/{abi}/') for n in native):
            raise ValueError('APK contains duplicate libraries or mixed native ABIs')
        for library in REQUIRED_LIBRARIES:
            if f'lib/{abi}/{library}' not in native:
                raise ValueError('APK missing mandatory native library: ' + library)
        for name in native:
            if name != aot_paths[0]:
                verify_native_elf(archive.read(name), abi)
        aot = archive.read(aot_paths[0])
        for suffix in CHANNELS:
            if (package + '/' + suffix).encode() in aot:
                raise ValueError('APK Dart uses branded native channel: ' + suffix)
        verify_installer_aot(aot, abi, package)
        verify_crisp_web_assets(archive)
    for suffix in CHANNELS:
        if ('com.follow.clash/' + suffix).encode() + b'\0' not in dex:
            raise ValueError('APK native channel missing: ' + suffix)
    if resources_dump is None:
        result = subprocess.run([str(aapt), 'dump', 'resources', str(apk)], capture_output=True, check=True, timeout=60)
        resources_dump = result.stdout.decode('utf-8')
    resource_count = verify_crisp_resources(resources_dump, package, min_sdk=min_sdk)
    verify_installer_dex(apk, aapt, package)
    authority = verify_update_provider(apk, aapt, package, entries)
    return {'file': Path(apk).name, 'versionCode': version_code(build), 'package': package, 'abi': abi,
            'installerChannel': INSTALLER_CHANNEL, 'installerRegistrationVerified': True,
            'installerProviderAuthority': authority, 'installerCachePathsVerified': True,
            'crispResourcesVerified': True, 'crispResourceCount': resource_count}



def verify(apk, build, package, aapt, *, badging=None, resources_dump=None, diagnostic_path=None,
           allowed_abis=None, release=None):
    """Persist only safe metadata, including failure evidence for either entrypoint."""
    report = {'schema_version': 1, 'scope': 'android-contract', 'file': Path(apk).name, 'passed': False,
              'expected': {'package': package, 'productBuild': build}, 'actual': None}
    try:
        report['expected']['versionCode'] = version_code(build)
        if release is not None:
            report['expected'].update(versionName=release.version, minSdk=OFFICIAL_MIN_SDK)
        if badging is None:
            result = subprocess.run([str(aapt), 'dump', 'badging', str(apk)],
                                    capture_output=True, check=True, timeout=60)
            badging = result.stdout.decode('utf-8')
        lines = badging.splitlines()
        packages = [line for line in lines if line.startswith('package: ')]
        fields = {}
        if len(packages) == 1:
            for key, value in re.findall(r"\s(name|versionCode|versionName)='([^']*)'(?=\s|$)", packages[0]):
                if key in fields:
                    raise ValueError('APK metadata is ambiguous')
                fields[key] = value
        minimums = [line for line in lines if line.startswith('sdkVersion:')]
        minimum = re.fullmatch(r"sdkVersion:'([0-9]+)'", minimums[0]) if len(minimums) == 1 else None
        report['actual'] = {key: fields.get(key, '<missing>')[:128]
                            for key in ('name', 'versionCode', 'versionName')}
        report['actual']['minSdk'] = int(minimum[1]) if minimum else None
        if allowed_abis is not None and named_abi(apk) not in allowed_abis:
            raise ValueError('APK requires a unique official ARM32 or ARM64 filename suffix')
        if (fields.get('name') != package or fields.get('versionCode') != str(report['expected']['versionCode'])
                or (release is not None and (fields.get('versionName') != release.version
                                             or report['actual']['minSdk'] != OFFICIAL_MIN_SDK))):
            raise ValueError('APK metadata mismatch: ' + json.dumps({
                'file': report['file'], 'expected': report['expected'], 'actual': report['actual'],
            }, ensure_ascii=True))
        if release is not None:
            labels = [line for line in lines if line.startswith('application-label:')]
            if (package != release.package or labels != [f"application-label:'{release.label}'"]
                    or 'application-debuggable' in lines):
                raise ValueError('APK brand label or release identity mismatch')
            verify_signature(apk, aapt, release.certificate)
        result = _verify(apk, build, package, aapt, resources_dump=resources_dump,
                         min_sdk=int(minimum[1]) if minimum else OFFICIAL_MIN_SDK)
        if release is not None:
            result.update(versionName=fields['versionName'], minSdk=report['actual']['minSdk'],
                          signatureVerified=True, originalBrandCertificateMatched=True)
        report.update(passed=True, result=result)
        return result
    except Exception as error:
        report['failureType'] = type(error).__name__
        report['inconclusive'] = isinstance(error, ResourceConfigurationUncertain)
        raise
    finally:
        if diagnostic_path is not None:
            write_diagnostic(diagnostic_path, report)


def write_diagnostic(path, report):
    """Replace evidence atomically; callers supply only safe structured fields."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_text(json.dumps(report, ensure_ascii=True, indent=2) + '\n', encoding='utf-8')
    temporary.replace(path)


def find_aapt():
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    if sdk:
        candidates = list((Path(sdk) / 'build-tools').glob('*/aapt'))
        if candidates:
            return sorted(candidates, key=lambda p: tuple(int(x) for x in re.findall(r'\d+', p.parent.name)))[-1]
    found = shutil.which('aapt')
    if not found:
        raise RuntimeError('Android aapt is required for final artifact verification')
    return found


def main():
    context = json.loads((ROOT / 'build/release-context.json').read_text(encoding='utf-8'))
    defines = json.loads((ROOT / 'flavor_defines.json').read_text(encoding='utf-8'))
    release = OfficialRelease.from_inputs(context, defines)
    apks = list((ROOT / 'dist').glob('*.apk'))
    if len(apks) != 2:
        raise ValueError('Expected both official ARM32 and ARM64 APKs')
    # Normalize has already assigned the release names. Check each label against
    # its own payload, even when swapping the two files leaves the union intact.
    labels = [named_abi(p) for p in apks]
    allowed_abis = {abi for abi in OFFICIAL_ABIS if labels.count(abi) == 1}
    reports, failures = [], []
    for p in sorted(apks):
        try:
            reports.append(verify(p, context['build_number'], release.package, find_aapt(),
                                  allowed_abis=allowed_abis, release=release,
                                  diagnostic_path=ROOT / 'build/android-release-contract' / (p.name + '.json')))
        except (ValueError, OSError, subprocess.SubprocessError) as error:
            failures.append(error)
            print(str(error) if isinstance(error, ValueError) else type(error).__name__, file=sys.stderr)
    if failures:
        # A definite bad artifact takes precedence over uncertain resource analysis.
        raise next((e for e in failures if not isinstance(e, ResourceConfigurationUncertain)), failures[0])
    print(json.dumps(reports))


if __name__ == '__main__':
    try:
        main()
    except ResourceConfigurationUncertain as error:
        print('INCONCLUSIVE: ' + str(error), file=sys.stderr)
        raise SystemExit(2)
