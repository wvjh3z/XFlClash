/// 应用版本信息（形态 A「我的」Tab「关于」条目展示）。
///
/// **两套版本号，不同来源（用户决策）**：
/// - 设置 → 关于（FlClash 原生 AboutView）：显示**底座版本**（`packageInfo.version` = build-name
///   = FlClash 底座版本），沿用上游不动。
/// - 品牌界面显示 `v{buildTag}`，未注入构建标识时回退产品版本；
///   日志和客服来源保留完整产品版本及构建标识。
library;

/// 编译期注入的 MyClient 产品版本（构建脚本传 `--dart-define=XB_PRODUCT_VERSION=0.0.1`，
/// 取自 `flavors/brand_a/flavor.yaml` 的 versionName）。未注入时回退 0.0.0。
const String kProductVersion = String.fromEnvironment(
  'XB_PRODUCT_VERSION',
  defaultValue: '0.0.0',
);

/// 编译期注入的构建标识（构建脚本传 `--dart-define=XB_BUILD_TAG=202606071230`，构建时间戳）。
const String kBuildTag = String.fromEnvironment('XB_BUILD_TAG');

/// 取展示用版本串：`v{产品版本}-{buildTag}`（如 `v0.0.1-202606072036`）。
/// buildTag 为空（未注入）时退化为 `v{产品版本}`。同步函数（编译期常量，无需异步）。
String myClientVersionLabel() =>
    kBuildTag.isEmpty ? 'v$kProductVersion' : 'v$kProductVersion-$kBuildTag';

/// Compact customer-facing version. Diagnostic callers keep the product version.
String xbDisplayVersionLabel() =>
    kBuildTag.isEmpty ? myClientVersionLabel() : 'v$kBuildTag';
