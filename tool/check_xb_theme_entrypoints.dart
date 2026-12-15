// tool/check_xb_theme_entrypoints.dart — 形态 A 主题作用域守卫（spec xboard-form-a-ui-revamp）。
//
// 规则（防「背景泛色/逃逸主题」回归）：
//   `lib/xboard/**` 下**禁止裸调** `showModalBottomSheet` / `showDialog` /
//   `Navigator.push(MaterialPageRoute(...))` —— 这些挂根 Navigator（FlClash MaterialApp 下），
//   逃逸 formA 品牌主题 → 徽标/按钮退回 FlClash 灰、白底被 surfaceTint 染粉红。
//
//   必须走自动套主题的统一入口：
//     - 底部 sheet → showXbBottomSheet（sheet_scaffold.dart）
//     - 对话框    → xbShowDialog（xb_theme.dart）
//     - 页面 push → xbPush（xb_theme.dart）
//
// 例外（豁免清单）：helper 自身的定义文件、原生页适配器和 generated 目录。
//
// 用法：dart --packages=.dart_tool/package_config.json tool/check_xb_theme_entrypoints.dart
// 退出码：0 = 合规；1 = 发现裸调（CI gate）。

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';

const _guardedRoot = 'lib/xboard/';

/// 豁免文件（helper 自身定义处，内部必须调原生 API）。
const _exemptFiles = <String>{
  'lib/xboard/shell/sheets/sheet_scaffold.dart', // showXbBottomSheet 定义
  'lib/xboard/widgets/xb_theme.dart', // xbShowDialog / xbPush 定义
  // 原生页适配器：故意 push FlClash 自己的 ToolsView，保留 FlClash 原生外观
  // （不套 formA 主题，"加而不改" 复用上游设置页）。
  'lib/xboard/shell/adapters/xb_native_page_adapter.dart',
};

/// 裸调模式 → 建议的统一入口。
const _forbidden = <String, String>{
  'showModalBottomSheet': 'showXbBottomSheet（sheet_scaffold.dart）',
  'showDialog': 'xbShowDialog（xb_theme.dart）',
  'MaterialPageRoute': 'xbPush（xb_theme.dart）',
};

void main() {
  final root = Directory(_guardedRoot);
  if (!root.existsSync()) {
    stdout.writeln('[check-xb-theme-entrypoints] $_guardedRoot 不存在，跳过。');
    exit(0);
  }

  final violations = <String>[];

  for (final entity in root.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final norm = entity.path.replaceAll(r'\', '/');
    if (_exemptFiles.contains(norm)) continue;
    if (norm.contains('/generated/')) continue;

    final content = entity.readAsStringSync();
    final parsed = parseString(content: content, path: entity.path);
    late final lines = const LineSplitter().convert(content);
    // 保持「标识符 + < 或 (」的规则。token 链跳过空白和注释，
    // 字符串正文不参与匹配，插值表达式中的实际调用仍受检查。
    for (
      var token = parsed.unit.beginToken;
      !token.isEof;
      token = token.next!
    ) {
      if (!token.isIdentifier) continue;
      final helper = _forbidden[token.lexeme];
      if (helper == null) continue;
      final next = token.next?.type;
      if (next != TokenType.LT && next != TokenType.OPEN_PAREN) continue;
      final line = parsed.lineInfo.getLocation(token.offset).lineNumber;
      violations.add(
        '$norm:$line: 裸调 → 改用 $helper\n      ${lines[line - 1].trimLeft()}',
      );
    }
  }

  if (violations.isNotEmpty) {
    stderr.writeln(
      '[check-xb-theme-entrypoints] ✗ 主题逃逸违规（${violations.length} 处）：',
    );
    for (final v in violations) {
      stderr.writeln('  • $v');
    }
    stderr.writeln('\n  原因：裸调挂根 Navigator，逃逸 formA 品牌主题 → 背景泛色/按钮变灰。');
    stderr.writeln(
      '  修复：统一走 showXbBottomSheet / xbShowDialog / xbPush（自动套品牌主题）。',
    );
    exit(1);
  }

  stdout.writeln(
    '[check-xb-theme-entrypoints] ✓ 主题入口合规'
    '（lib/xboard/ 下无裸 showModalBottomSheet/showDialog/MaterialPageRoute）。',
  );
  exit(0);
}
