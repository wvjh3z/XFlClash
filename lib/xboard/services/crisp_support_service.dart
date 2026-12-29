/// 在线客服接入（Crisp，D9 / 形态 A「帮助与客服」入口）。
///
/// **平台**（spec：支持 Android + macOS + Windows + Linux，不含 iOS）：
/// - Android：Crisp 3.x 官方 WebView 组件，点击后再由 SDK 合并并持久化待提交资料。
/// - macOS / Windows / Linux：Crisp Web Chat SDK 套 `desktop_webview_window` 嵌入窗口
///   （WebView 不可用时返回失败，不跳转运营后台）。
///
/// **配置**：websiteId 走 `XboardConfig.current.crispWebsiteId`（flavor 注入
/// `XB_CRISP_WEBSITE_ID`，NFR-2 零硬编码）。空串 = 未配置 → [isEnabled] false，
/// 「帮助与客服」入口隐藏（不暴露空会话）。
///
/// **带给客服的上下文**（已登录用户，关联工单）—— 字段对齐 EZ-Xbaord / Crisp_bot 格式：
/// - 邮箱 → `User.email`（身份卡，bot 读顶层 email）；昵称取邮箱前缀（会话列表易读）。
/// - 会话数据（`setSessionString`，Crisp 后台「会话数据」面板可见，bot `_META_FIELDS` 消费）：
///   `Email` / `Plan`(套餐名) / `Expires`(到期) / `Traffic`(剩余流量 GB) / `Source`(来源平台+客户端版本)。
/// - 设备区域（locale 国家码，如 CN/US）→ `GeoLocation.country`。**诚实局限**：app 不采集
///   用户精确城市，city 留空；Crisp 服务端本身会按访客 IP 自动定位，此处仅补设备区域信号。
///
/// > **字段对齐说明**：键名严格用 Crisp_bot `formatters._META_FIELDS` 的大写键（`Plan/Expires/
/// > Traffic/Balance`）+ EZ-Xbaord `CustomerService.vue` 的 `{Email,Plan,Expires,Traffic}`。
/// > `Balance`(余额) 本端无数据源（SDK getSubscribe 不含余额），暂不发；`Source` 是本端附加
/// > （bot 默认不渲染，需在 bot `_META_FIELDS` 加 `Source` 才在 TG 显示，Crisp 后台始终可见）。
///
/// **复用边界**：本服务是 ◇ Xboard 自有代码（不经 FlClash adapter，无风险②）。
/// 游客（无订阅）只带来源平台，不带账号数据（匿名会话）。
///
/// **永不抛**（与 DD-2 一致）：平台调用失败（如桌面缺 WebKitGTK / 测试环境无插件）
/// 全捕获，仅 debugPrint，不让客服入口崩溃波及「我的」页。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:crisp_chat/crisp_chat.dart';
import 'package:flutter/foundation.dart';

import '../config/xboard_config.dart';
import '../models/xb_domain_subscription.dart';
import '../util/app_version.dart' show myClientVersionLabel;
import '../util/format.dart' show xbDate;
import 'crisp_chat_driver.dart';
import 'crisp_navigation.dart';
import 'crisp_appimage_browser.dart';
import 'runtime_evidence.dart';

export 'crisp_chat_driver.dart' show CrispChatFailure;

/// A failure category for UI guidance, without platform exception text or user data.
class CrispOpenResult {
  const CrispOpenResult.opened() : failure = null;
  const CrispOpenResult.failed(CrispChatFailure reason) : failure = reason;

  final CrispChatFailure? failure;
  bool get opened => failure == null;
}

/// Immutable local draft. Preparing it performs no platform or network I/O.
/// The route-dependent IP is deliberately not captured in this snapshot.
class CrispSupportDraft {
  const CrispSupportDraft._(this.user, this.fields, this.hasAccount);
  final User? user;
  final Map<String,String> fields;
  final bool hasAccount;
}

/// Crisp 在线客服服务（静态门面，串行会话生命周期）。
class CrispSupportService {
  CrispSupportService._();

  @visibleForTesting
  static bool? externalBrowserOverride;

  @visibleForTesting
  static Future<bool> Function(Uri)? appImageBrowserOverride;

  static Future<bool> openAppImageBrowser(Uri uri) =>
      (appImageBrowserOverride ?? openCrispAppImageBrowser)(uri);

  static bool get usesExternalBrowser =>
      externalBrowserOverride ?? crispUsesExternalBrowser();

  /// 当前 flavor 是否配置了 Crisp websiteId（决定「帮助与客服」入口是否显示）。
  static bool get isEnabled =>
      XboardConfig.current.crispWebsiteId.trim().isNotEmpty;

  static CrispChatDriver _driver = Platform.isAndroid
      ? AndroidCrispChatDriver()
      : Platform.isIOS ? NativeCrispChatDriver() : DesktopCrispChatDriver();
  static Expando<CrispSupportDraft> _drafts = Expando<CrispSupportDraft>();

  static Future<void> preheatAndroid() async {
    final driver = _driver;
    if (driver is! AndroidCrispChatDriver || !isEnabled) return;
    try {
      await driver.preheat();
    } catch (_) {
      // An unavailable WebView must not block startup or disable a later tap.
    }
  }

  static void prepareAndroidProfile(XbDomainSubscription profile) {
    try {
      if (_driver is AndroidCrispChatDriver && isEnabled) {
        _drafts[profile] = _makeDraft(profile);
      }
    } catch (_) {
      // Optional preparation cannot turn an otherwise valid profile into a failure.
    }
  }

  static Future<void> _queue = Future.value();
  static Future<bool>? _opening;
  static Future<CrispOpenResult>? _resultOpening;
  static int _generation = 0;
  static Completer<void> _cancel = Completer<void>();
  static bool _resetFailed = false;
  static VoidCallback? _stopIpUpdates;

  static void _unbindIp() {
    _stopIpUpdates?.call();
    _stopIpUpdates = null;
  }

  // Serialize optional writes with open/reset. Re-read the signal after the
  // session lookup so a late probe never replays a previous route's result.
  static void _bindIp(ValueListenable<String?> signal, String sid, bool Function() owns) {
    _unbindIp();
    final driver = _driver;
    var bound = true;
    String? sent;
    void changed() {
      unawaited(_serialized(() async {
        try {
          if (!bound || !owns() || await driver.sessionId().timeout(const Duration(seconds: 2)) != sid) return;
          if (!bound || !owns()) return;
          final value = signal.value ?? ''; // Clear obsolete data even on a resumed Crisp session.
          if (sent == value) return;
          if (driver is DesktopCrispChatDriver) {
            if (!await driver.setClientIpForSession(sid, value)) return;
          } else if (driver is AndroidCrispChatDriver) {
            await driver.setClientIpForSession(sid, value);
          } else {
            await driver.setString('client_ip', value);
          }
          sent = value;
        } catch (_) {
          // Optional enrichment must not fail chat or log a raw IP.
        }
      }));
    }
    signal.addListener(changed);
    _stopIpUpdates = () { bound = false; signal.removeListener(changed); };
    changed();
  }

  @visibleForTesting
  static Future<void> setDriverForTest(CrispChatDriver driver) async {
    _drafts = Expando<CrispSupportDraft>();
    _unbindIp();
    _generation++;
    if (!_cancel.isCompleted) _cancel.complete();
    await _queue;
    _driver = driver;
    _opening = null;
    _resultOpening = null;
    _resetFailed = false;
    _cancel = Completer<void>();
  }

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// Coalesce repeated taps, wait for resets and bind all writes to this generation.
  static Future<bool> open({
    XbDomainSubscription? sub,
    bool Function()? isCurrent,
  }) {
    if (_opening != null) return _opening!;
    final future = openWithResult(
      sub: sub,
      isCurrent: isCurrent,
    ).then((result) => result.opened);
    _opening = future;
    unawaited(
      future.then((_) {
        if (identical(_opening, future)) _opening = null;
      }),
    );
    return future;
  }

  static CrispSupportDraft prepare(XbDomainSubscription? sub) {
    if (sub != null && _driver is AndroidCrispChatDriver) {
      return _drafts[sub] ?? _makeDraft(sub);
    }
    return _makeDraft(sub);
  }

  static CrispSupportDraft _makeDraft(XbDomainSubscription? sub) {
    final email = sub?.email.trim();
    return CrispSupportDraft._(
      email == null || email.isEmpty ? null : User(email: email, nickName: email.split('@').first,
        company: Company(geoLocation: GeoLocation(country: _deviceCountry()))),
      Map.unmodifiable({
        'Source': _sourceLabel,
        if (sub != null) ...{
          'Email': sub.email, 'Plan': sub.planName ?? '未订阅套餐',
          'Expires': _expiresText(sub), 'Traffic': '${_remainingGb(sub)} GB',
        },
      }), sub != null,
    );
  }

  /// The same serialized operation with actionable, privacy-safe failure reasons.
  static Future<CrispOpenResult> openWithResult({
    XbDomainSubscription? sub,
    bool Function()? isCurrent,
    ValueListenable<String?>? clientIp,
    bool Function()? ipOwnerCurrent,
  }) {
    return openPrepared(prepare(sub), isCurrent: isCurrent, clientIp: clientIp, ipOwnerCurrent: ipOwnerCurrent);
  }

  static Future<CrispOpenResult> openPrepared(CrispSupportDraft draft, {
    bool Function()? isCurrent,
    ValueListenable<String?>? clientIp,
    bool Function()? ipOwnerCurrent,
  }) {
    if (!isEnabled) {
      return Future.value(
        const CrispOpenResult.failed(CrispChatFailure.notConfigured),
      );
    }
    if (_resultOpening != null) return _resultOpening!;
    final evidence = RuntimeEvidence.android;
    final timing = evidence == null ? null : (Stopwatch()..start());
    int? launchedMs;
    evidence?.action(RuntimeAction.chat);
    _unbindIp();
    final generation = _generation;
    final cancellation = _cancel.future;
    bool current() => generation == _generation && (isCurrent?.call() ?? true);
    const cancelled = CrispOpenResult.failed(CrispChatFailure.cancelled);
    final future = _serialized(() async {
      if (!current()) return cancelled;
      final websiteId = XboardConfig.current.crispWebsiteId.trim();
      StreamSubscription<void>? events;
      var readySignal = Completer<void>();
      var failure = CrispChatFailure.startupFailed;
      var opened = false;
      try {
        if (_resetFailed) {
          failure = CrispChatFailure.resetFailed;
          await _driver.reset(websiteId);
          _resetFailed = false;
        }
        if (!current()) return cancelled;
        failure = CrispChatFailure.startupFailed;
        events = _driver.sessionLoaded.listen((_) {
          if (!readySignal.isCompleted) readySignal.complete();
        }, onError: (Object _) {});
        final config = CrispConfig(
          websiteID: websiteId,
          user: draft.user,
          sessionSegment: sourcePlatform,
          enableNotifications: false,
        );
        final activeDriver = _driver;
        if (activeDriver is AndroidCrispChatDriver) {
          await activeDriver.openWithFields(config, draft.fields, draft.hasAccount);
          launchedMs = timing?.elapsedMilliseconds;
        } else {
          await activeDriver.open(config);
        }
        if (!current()) return cancelled;
        failure = CrispChatFailure.sessionNotReady;
        final deadline = Stopwatch()..start();
        while (current() && deadline.elapsed < const Duration(seconds: 15)) {
          final sid = await _driver.sessionId().timeout(
            const Duration(seconds: 2),
            onTimeout: () => null,
          );
          if (!current()) return cancelled;
          if (sid != null && sid.isNotEmpty) {
            failure = CrispChatFailure.sessionDataFailed;
            if (activeDriver is! AndroidCrispChatDriver) {
              for (final entry in draft.fields.entries) {
                if (!current()) return cancelled;
                await activeDriver.setString(entry.key, entry.value);
              }
            }
            if (!current()) return cancelled;
            final driver = _driver;
            if (driver is DesktopCrispChatDriver) await driver.reveal();
            opened = current();
            if (opened && draft.hasAccount && clientIp != null) {
              _bindIp(clientIp, sid, () => generation == _generation && (ipOwnerCurrent ?? current)());
            }
            return opened ? const CrispOpenResult.opened() : cancelled;
          }
          await Future.any([
            cancellation,
            readySignal.future,
            Future<void>.delayed(const Duration(milliseconds: 500)),
          ]);
          readySignal = Completer<void>();
        }
        debugPrint('[CrispSupport] session_not_ready_or_cancelled');
        return current()
            ? const CrispOpenResult.failed(CrispChatFailure.sessionNotReady)
            : cancelled;
      } catch (error) {
        // Plugin exceptions may contain user email or session details.
        debugPrint(
          '[CrispSupport] open_or_session_data_failed type=${error.runtimeType}',
        );
        if (!current()) return cancelled;
        return CrispOpenResult.failed(
          error is CrispChatException ? error.failure : failure,
        );
      } finally {
        await events?.cancel();
        final driver = _driver;
        // A caller can expire without a reset (e.g. failed guest login).
        // The serialized open still owns the loading window until it returns;
        // a newer service generation leaves closure to the queued reset.
        if (!opened && generation == _generation && driver is DesktopCrispChatDriver) {
          await driver.dismissFailedOpen(cancelled: !current());
        }
        if (!opened && generation == _generation && driver is AndroidCrispChatDriver) {
          try {
            await driver.dismiss();
          } catch (_) {
            // The engine or Activity may already have detached.
          }
        }
      }
    });
    _resultOpening = future;
    unawaited(
      future.then((result) {
        if (identical(_resultOpening, future)) _resultOpening = null;
        final driver = _driver;
        if (evidence != null && identical(evidence, RuntimeEvidence.android) &&
            driver is AndroidCrispChatDriver && generation == _generation &&
            result.failure != CrispChatFailure.cancelled &&
            result.failure != CrispChatFailure.windowClosed) {
          unawaited(evidence.chat(
            elapsedMs: timing!.elapsedMilliseconds,
            launchedMs: launchedMs,
            failure: result.failure,
            readHints: driver.diagnosticHints,
          ));
        }
      }),
    );
    return future;
  }

  /// Invalidate pending work immediately; serialize native reset after in-flight writes.
  static Future<void> reset() {
    _drafts = Expando<CrispSupportDraft>();
    _unbindIp();
    _generation++;
    if (!_cancel.isCompleted) _cancel.complete();
    _cancel = Completer<void>();
    _opening = null;
    _resultOpening = null;
    final websiteId = XboardConfig.current.crispWebsiteId.trim();
    return _serialized(() async {
      try {
        await _driver.reset(websiteId);
        _resetFailed = false;
      } catch (_) {
        _resetFailed = true;
        debugPrint('[CrispSupport] reset_failed');
      }
    });
  }

  /// 来源平台标识（客服一眼看出用户从哪个端来）。
  static String get sourcePlatform {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    return '未知';
  }

  /// 来源标签（会话数据 `Source`）：`平台(v{产品版本}-{buildTag})`，如
  /// `Android(v0.0.1-202606110630)`。客服可一眼看出端 + 客户端版本（排障用）。
  static String get _sourceLabel =>
      '$sourcePlatform(${myClientVersionLabel()})';

  /// 设备区域国家码（locale countryCode，如 CN/US；缺失返 null）。真实设备区域设置，不编造。
  static String? _deviceCountry() {
    final cc = PlatformDispatcher.instance.locale.countryCode?.trim();
    return (cc == null || cc.isEmpty) ? null : cc;
  }

  /// 到期文案（会话数据 `Expires`）：对齐 EZ-Xbaord —— 无到期 → `无限期`；否则 `YYYY-MM-DD`。
  static String _expiresText(XbDomainSubscription sub) {
    final d = sub.expiredAt;
    return d == null ? '无限期' : xbDate(d);
  }

  /// 剩余流量 GB（保留 2 位小数，对齐 EZ-Xbaord `remainingGB.toFixed(2)`）。
  static String _remainingGb(XbDomainSubscription sub) =>
      (sub.remainingBytes / (1024 * 1024 * 1024)).toStringAsFixed(2);
}
