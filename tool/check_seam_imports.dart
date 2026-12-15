// tool/check_seam_imports.dart — 形态 A 适配层铁律机器校验（spec xboard-form-a-ui-revamp / W2.6）。
//
// 规则（design 适配层铁律 / NFR-1.6）：
//   `lib/xboard/shell/**`（外壳 / Tab / widget）**禁止**直接 import/export `package:fl_clash/views/**`
//   或 FlClash internal provider —— 一切 FlClash 内部复用必须经 `lib/xboard/shell/adapters/**` 收口。
//   仅 `adapters/**` 允许 import/export `lib/views/**` + FlClash 内部 provider。
//
// 用法：dart --packages=.dart_tool/package_config.json tool/check_seam_imports.dart
// 退出码：0 = 合规；1 = 发现越界引用（CI gate）。

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

/// 允许引用 lib/views/** 与 FlClash 内部 provider 的目录（收口层）。
const _allowedDir = 'lib/xboard/shell/adapters/';

/// 被守卫的根目录。
const _guardedRoot = 'lib/xboard/shell/';

/// 按本仓库的目录边界判断，不要求目标文件已生成。
bool _isForbidden(String source, String value) {
  final uri = Uri.tryParse(value.replaceAll(r'\', '/'));
  if (uri == null || uri.authority.isNotEmpty) return false;

  final String target;
  if (uri.scheme == 'package') {
    final segments = uri.pathSegments;
    if (segments.isEmpty || segments.first != 'fl_clash') return false;
    target = p.joinAll(['lib', ...segments.skip(1)]);
  } else if (!uri.hasScheme || uri.scheme == 'file') {
    // join 只为相对路径补声明文件的目录，绝对路径保留自身的根。
    target = p.join(p.dirname(source), p.fromUri(uri));
  } else if (Platform.isWindows && p.isAbsolute(value)) {
    // Windows 盘符会被 Uri 解析为 scheme。
    target = value;
  } else {
    return false;
  }
  return p.isWithin('lib/views', target) || p.isWithin('lib/providers', target);
}

void main() {
  final root = Directory(_guardedRoot);
  if (!root.existsSync()) {
    stdout.writeln('[check-seam-imports] $_guardedRoot 不存在，跳过（尚未创建外壳）。');
    exit(0);
  }

  final violations = <String>[];
  for (final entity in root.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    // adapters/ 是唯一允许收口 FlClash 内部的目录。
    final source = entity.path.replaceAll(r'\', '/');
    if (source.startsWith(_allowedDir)) continue;

    final parsed = parseString(
      content: entity.readAsStringSync(),
      path: entity.path,
    );
    for (final directive
        in parsed.unit.directives.whereType<NamespaceDirective>()) {
      // 不按当前主机选分支，所有平台的条件引用都受同一约束。
      for (final literal in [
        directive.uri,
        for (final config in directive.configurations) config.uri,
      ]) {
        final uri = literal.stringValue;
        if (uri != null && _isForbidden(source, uri)) {
          final line = parsed.lineInfo.getLocation(literal.offset).lineNumber;
          violations.add('$source:$line: $uri');
        }
      }
    }
  }

  if (violations.isNotEmpty) {
    stderr.writeln(
      '[check-seam-imports] ✗ 适配层铁律违规（${violations.length} 处）—— '
      '$_guardedRoot 下非 adapters/ 文件不得直接 import/export lib/views/** 或 FlClash provider：',
    );
    for (final v in violations) {
      stderr.writeln('  • $v');
    }
    stderr.writeln(
      '  修复：把对 FlClash 内部的复用挪进 lib/xboard/shell/adapters/，Tab 只认 adapter。',
    );
    exit(1);
  }

  stdout.writeln(
    '[check-seam-imports] ✓ 适配层铁律合规'
    '（$_guardedRoot 下仅 adapters/ 触达 FlClash 内部）。',
  );
  exit(0);
}
