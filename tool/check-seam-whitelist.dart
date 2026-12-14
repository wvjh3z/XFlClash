// tool/check-seam-whitelist.dart — 接缝点白名单完整性 CI 校验。
//
// ignore_for_file: file_names
// （连字符命名与 check-line-anchors.dart / setup-hooks.sh 同款 CLI 脚本约定；非 import library。）
//
// 关联：Docs/CONVENTIONS.md / 持续维护的 PATCHES.md 登记 / W1.7。
//
// **为什么存在（与 check-line-anchors.dart 互补）**：
//   - check-line-anchors.dart 管「已登记接缝点的行号是否漂移」
//   - 本脚本管「改了 FlClash 既有文件却没登记 PATCHES.md」—— 防白名单被静默突破
//
// 行为：
//   1. 相对真实上游检查索引、工作树及未忽略的未跟踪文件，改名按删除和新增检查。
//   2. 新增物规则仅适用于真正新增，文件名精确匹配，目录以 / 结尾。
//   3. 登记按 A/M/D 分开；历史记录、注入前模板不放行源码变更。
//   4. 有任何「改了但没登记」→ exit 1
//
// 用法：
//   dart run tool/check-seam-whitelist.dart                  # 默认 baseline=upstream/main
//   dart run tool/check-seam-whitelist.dart --baseline <ref>
//   dart run tool/check-seam-whitelist.dart --patches <path>
//
// 退出码：0 = 全部已登记；1 = 有未登记改动；2 = 用法/环境错误。
//
// 纯 Dart（dart:io + Process git）；不 import Flutter/SDK，dart run 独立可跑。

import 'dart:io';

const _defaultBaseline = 'upstream/main';

/// 当前 Docs 布局优先，兼容旧工作区；可用 --patches 显式指定。
const _defaultPatchesPaths = <String>[
  '../Docs/PATCHES.md',
  '../Docs/Multi-platform-client-spec/.kiro/PATCHES.md',
  '../.kiro/PATCHES.md',
];

/// 我们新增物的路径前缀（「加而不改」，不占接缝点配额，diff 时排除）。
const _ourAdditions = <String>[
  'lib/xboard/',
  'test/',
  'integration_test/',
  'test_driver/native_upgrade_chain.dart',
  // Self-owned Native Assets helpers/tests; the upstream hook calls stay registered.
  'plugins/rust_api/hook/xboard_symbols.dart',
  'plugins/rust_api/test/xboard_symbols_test.dart',
  'plugins/setup/setup_hooks/lib/src/xboard_symbols.dart',
  'plugins/setup/setup_hooks/test/xboard_symbols_test.dart',
  'plugins/setup/setup_hooks/test/xboard_encoding_test.dart',
  'tool/',
  'flavors/',
  '.githooks/',
  'scripts/', // 形态 A 本地构建脚本（新增「加而不改」，build_local.sh 等）
  '.github/workflows/xboard-ci.yml', // W9.8 Xboard 专属 CI（新增文件，不改 upstream workflow）
  '.github/BUILD_AND_RELEASE.md', // 构建/版本管理规范文档（新增）
  '.github/UPDATE_MECHANISM.md', // 更新机制说明文档（新增,屏蔽上游更新+自更新系统设计参考）
  '.github/UI_FRAMEWORK.md', // 形态 A UI 框架参考文档（新增,token/组件/mixin 速查）
  'CHANGELOG_XBOARD.md',
  'SECURITY.md', // Xboard 模块安全说明（新增根级文档，记录 TLS 全放行等风险决策）
  // W8.4（θ-10）新增的 backup 规则资源（新增文件，非改 upstream；AndroidManifest 引用已登记 #4.bis）。
  'android/app/src/main/res/xml/no_backup.xml',
  'android/app/src/main/res/xml/data_extraction_rules.xml',
  // W8.5.4 品牌图标/标签 flavor sourceSet（新增「加而不改」，不触碰上游 main/debug，PATCHES.md #4.ter 已登记）。
  'android/app/src/brand_a/',
  'android/app/src/brand_aDebug/',
  // brand_b 品牌 flavor sourceSet（新增「加而不改」，与 brand_a 对称；PATCHES.md #4.quinquies 登记）。
  'android/app/src/brand_b/',
];

/// pub get 机械衍生文件（seam #3 连带，PATCHES.md「seam #3 衍生改动」已登记，不单列接缝点）。
const _pubGetDerivatives = <String>[
  'pubspec.lock',
  'linux/flutter/generated_plugin_registrant.cc',
  'linux/flutter/generated_plugins.cmake',
  'macos/Flutter/GeneratedPluginRegistrant.swift',
  'windows/flutter/generated_plugin_registrant.cc',
  'windows/flutter/generated_plugins.cmake',
];

bool _allowedAddition(String file) => _ourAdditions.any(
  (entry) => entry.endsWith('/') ? file.startsWith(entry) : file == entry,
);

List<String> _git(List<String> args) {
  final result = Process.runSync('git', args);
  if (result.exitCode != 0) {
    stderr.writeln('[check-seam] git ${args.first} 失败：${result.stderr}');
    exit(2);
  }
  return (result.stdout as String).split('\x00')..removeLast();
}

// Keep both statuses when a worktree edit masks a staged deletion (or vice
// versa). A dirty submodule checkout is not a gitlink change.
Map<String, Set<String>> _changes(String baseline) {
  final result = <String, Set<String>>{};
  for (final cached in [false, true]) {
    final pairs = _git([
      'diff', '--name-status', '--no-renames', '--ignore-submodules=dirty',
      '-z', if (cached) '--cached', '--end-of-options', baseline, '--',
    ]);
    for (var i = 0; i < pairs.length; i += 2) {
      (result[pairs[i + 1]] ??= {}).add(pairs[i]);
    }
  }
  for (final file in _git(['ls-files', '-z', '--others', '--exclude-standard'])) {
    (result[file] ??= {}).add('A');
  }
  return result;
}

void main(List<String> argv) {
  var baseline = _defaultBaseline;
  var patchesPath = _defaultPatchesPaths.firstWhere(
    (path) => File(path).existsSync(),
    orElse: () => _defaultPatchesPaths.first,
  );
  for (var i = 0; i < argv.length; i++) {
    if (argv[i] == '--baseline' && i + 1 < argv.length) {
      baseline = argv[++i];
    } else if (argv[i] == '--patches' && i + 1 < argv.length) {
      patchesPath = argv[++i];
    } else if (argv[i] == '-h' || argv[i] == '--help') {
      stdout.writeln('用法：dart run tool/check-seam-whitelist.dart '
          '[--baseline <ref>] [--patches <path>]');
      exit(0);
    }
  }

  // 1. 解析 PATCHES.md 登记的接缝点文件
  final patchesFile = File(patchesPath);
  if (!patchesFile.existsSync()) {
    stderr.writeln('[check-seam] ✗ 找不到 PATCHES.md：$patchesPath');
    exit(2);
  }
  final registered = _parseRegisteredSeams(patchesFile.readAsStringSync());
  if (!registered.values.any((status) => status != '-')) {
    stderr.writeln('[check-seam] ✗ PATCHES.md 未解析到任何接缝点文件（**文件**：`XFlClash/...`）');
    exit(2);
  }

  final changed = _changes(baseline);

  // 3. 分类
  final unregistered = <String>[];
  var registeredHits = 0;
  var derivativeHits = 0;
  var ourAdditionHits = 0;

  for (final entry in changed.entries) {
    final f = entry.key;
    final statuses = entry.value;
    if (statuses.length != 1) {
      unregistered.add('$f (${statuses.join("/")}: 索引与工作树变更类型不一致)');
      continue;
    }
    final status = statuses.single;
    if (registered[f] == status) {
      registeredHits++;
    } else if (status == 'A' && !registered.containsKey(f) && _allowedAddition(f)) {
      ourAdditionHits++;
    } else if (status == 'M' && _pubGetDerivatives.contains(f)) {
      derivativeHits++;
    } else {
      unregistered.add('$f ($status)');
    }
  }

  stdout.writeln('[check-seam] baseline=$baseline：'
      '改动 ${changed.length} 文件 → 接缝点登记 $registeredHits / '
      'pub-get 衍生 $derivativeHits / 新增物 $ourAdditionHits / '
      '✗ 未登记 ${unregistered.length}');

  if (unregistered.isNotEmpty) {
    stderr.writeln('\n--- ✗ 改了 FlClash 既有文件但未登记 PATCHES.md ---');
    for (final f in unregistered) {
      stderr.writeln('  • $f');
    }
    stderr.writeln('\n修复（Docs/CONVENTIONS.md）：');
    stderr.writeln('  - 有意接缝点 → 核对任务授权，未授权时确认范围 → 登记 PATCHES.md（含 diff + 锚点）');
    stderr.writeln('  - 核对真实上游、索引和工作树；历史路径与注入前模板不授权修改。');
    exit(1);
  }

  stdout.writeln('[check-seam] ✓ 路径和变更类型匹配；仍需核对具体改动和授权范围。');
  exit(0);
}

/// 未带状态的旧文件标记只允许修改；历史与模板即使位于新增物目录也不授权。
Map<String, String> _parseRegisteredSeams(String md) {
  final result = <String, String>{};
  final re = RegExp(
    r'^(?:- )?\*\*(文件|历史文件|注入模板|子模块对照)\*\*：`XFlClash/([^`]+)`(?: \[([AMD])\])?',
    multiLine: true,
  );
  for (final m in re.allMatches(md)) {
    final file = m[2]!;
    final status = m[1] == '文件' ? m[3] ?? 'M' : '-';
    if (result.containsKey(file) && result[file] != status) {
      stderr.writeln('[check-seam] 登记类型冲突：$file');
      exit(2);
    }
    result[file] = status;
  }
  return result;
}
