/// Native tutorial view; SDK authentication stays outside this component.
library;

import 'package:fl_clash/xboard/storage/brand_paths.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../util/html_link.dart';
import '../services/tutorial_webview_environment.dart';
import '../services/xboard_release_dio.dart';
import 'tutorial_html_fallback.dart';
import 'tutorial_download_dialog.dart';
import '../models/tutorial_package.dart';
import '../models/xb_tutorial.dart';
import 'xb_theme.dart' show xbDialogRoute;
import 'xb_feedback.dart' show xbBrandColor, xbRefreshFailure;
import 'xb_components.dart';
import 'xb_network_read_recovery.dart';

final tutorialBrowserProvider = Provider<Future<bool> Function(Uri)>(
  (_) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// A successful manifest can itself switch the API mirror. Recreate the
/// endpoint-specific article without cancelling that same page's download.
class TutorialDownloadHost extends StatefulWidget {
  const TutorialDownloadHost({
    super.key,
    required this.endpoint,
    required this.document,
    required this.pending,
    required this.canLaunch,
    required this.child,
  });
  final String endpoint;
  final XbTutorialDetail? document;
  final bool pending;
  final bool Function() canLaunch;
  final Widget child;

  @override
  State<TutorialDownloadHost> createState() => _TutorialDownloadHostState();
}

class _TutorialDownloadHostState extends State<TutorialDownloadHost> {
  final owner = _DownloadOwner();

  @override
  void didUpdateWidget(TutorialDownloadHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (owner.route == null) return;
    final next = widget.document;
    final original = owner.document;
    // The raw body determines the official package slots; the resource base
    // and fresh CSP nonce belong to the reader, not the download intent.
    if (original == null ||
        (next != null &&
            (next.id != original.id ||
                next.body != original.body ||
                next.requiresIpPlan != original.requiresIpPlan))) {
      owner.close();
      return;
    }
    if (widget.endpoint != oldWidget.endpoint ||
        next?.resourceBase != oldWidget.document?.resourceBase) {
      owner.reader = null;
    }
    if (next == null && !widget.pending) {
      owner.close();
    } else if (widget.pending) {
      unawaited(owner.pause());
    } else {
      owner.resume();
    }
  }

  XbTutorialDetail? get document => widget.document;

  bool get ready => mounted && owner.reader != null && !widget.pending &&
      widget.document != null && widget.canLaunch();

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: ValueKey(widget.endpoint), child: widget.child);

  @override
  void dispose() {
    owner.close();
    super.dispose();
  }
}

class _DownloadOwner {
  _TutorialWebViewState? reader;
  DialogRoute<void>? route;
  XbTutorialDetail? document;
  Completer<void>? _pending;
  Timer? _deadline;

  // The detail GET has no page-level deadline. Bound the handoff even if
  // neither a reader nor an error ever arrives, and wake waiters on dismissal.
  Future<void> pause() {
    _deadline ??= Timer(const Duration(seconds: 30), close);
    return (_pending ??= Completer<void>()).future;
  }

  void resume() {
    _deadline?.cancel();
    _deadline = null;
    _pending?.complete();
    _pending = null;
  }

  void clear() {
    reader = null;
    route = null;
    document = null;
    resume();
  }

  void close() {
    final old = route;
    clear();
    if (old == null) return;
    // Replacement/disposal can run during build. Never pop a newer dialog.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (old.isActive) old.navigator?.removeRoute(old);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

class TutorialWebView extends ConsumerStatefulWidget {
  const TutorialWebView({
    super.key,
    required this.html,
    required this.resourceBase,
    required this.onOpenTutorial,
    required this.articleUrl,
  });
  final String html;
  final Uri resourceBase;
  final Future<void> Function(int id) onOpenTutorial;
  final Uri articleUrl;

  @override
  ConsumerState<TutorialWebView> createState() => _TutorialWebViewState();
}

class _TutorialWebViewState extends ConsumerState<TutorialWebView> {
  WebViewEnvironment? _environment;
  Directory? _profile;
  bool _ready = false;
  bool _missingRuntime = false;
  String? _error;
  bool _resourceFailed = false;
  bool _retryOnRecovery = false;
  int _generation = 0;
  _DownloadOwner? _download;
  int _progress = 0;
  Key _nativeKey = UniqueKey();
  Timer? _loadDeadline;

  bool get _supported =>
      !kIsWeb &&
      const {
        TargetPlatform.android,
        TargetPlatform.windows,
        TargetPlatform.macOS,
      }.contains(defaultTargetPlatform);

  @override
  void initState() {
    super.initState();
    // Debug events may contain article content, copy values or private links.
    PlatformInAppWebViewController.debugLoggingSettings.enabled = false;
    PlatformWebViewEnvironment.debugLoggingSettings.enabled = false;
    if (_supported) unawaited(_initialize());
    // A mirror replacement can hand an in-progress dialog to this reader.
    // Subsequent ordinary document replacement must retire it as usual.
    final owner = context.findAncestorStateOfType<_TutorialDownloadHostState>()?.owner;
    if (owner != null && owner.route != null && owner.reader == null) {
      _download = owner;
      owner.reader = this;
    }
  }

  @override
  void didUpdateWidget(covariant TutorialWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Linux keeps a Flutter reader mounted across document replacements.
    // Captured callbacks from its old document must not use the new document.
    if (!_supported &&
        (oldWidget.html != widget.html ||
            oldWidget.resourceBase != widget.resourceBase ||
            oldWidget.articleUrl != widget.articleUrl ||
            oldWidget.onOpenTutorial != widget.onOpenTutorial)) {
      _nextGeneration();
    }
  }

  bool _current(int generation) => mounted && generation == _generation;

  int _nextGeneration() {
    final owner = _download;
    _download = null;
    if (owner != null && owner.reader == this) owner.close();
    return ++_generation;
  }

  Future<void> _initialize() async {
    final generation = _nextGeneration();
    WebViewEnvironment? environment;
    Directory? profile;
    try {
      if (defaultTargetPlatform == TargetPlatform.windows &&
          utf8.encode(widget.html).length >= 2 * 1024 * 1024) {
        setState(() => _error = '教程正文较大，请在浏览器中查看。');
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final version = await WebViewEnvironment.getAvailableVersion().timeout(
          const Duration(seconds: 5),
        );
        if (!_current(generation)) return;
        if (version == null || version.isEmpty) {
          setState(() {
            _missingRuntime = true;
            _error = '需要安装 Microsoft Edge WebView2 才能查看教程。';
          });
          return;
        }
        final cache = await brandCacheDirectory();
        final root = Directory(p.join(cache.path, 'tutorial', 'webview2'));
        await root.create(recursive: true);
        profile = await root.createTemp('reader-');
        final probe = File(p.join(profile.path, '.write-check'));
        await probe.writeAsString('ok', flush: true);
        await probe.delete();
        final creating =
            WebViewEnvironment.create(
              settings: WebViewEnvironmentSettings(
                userDataFolder: profile.path,
                // The pinned Windows plugin does not forward server trust
                // challenges; apply the shared policy to this reader process.
                additionalBrowserArguments:
                    XboardReleaseHttp.allowBadCertificate
                    ? '--ignore-certificate-errors'
                    : null,
              ),
            ).then((value) {
              repairTutorialWebViewEnvironment(value);
              return value;
            });
        // A timed-out native creation may still finish. Retire that late result.
        unawaited(
          creating
              .then((value) async {
                if (!_current(generation)) await _release(value, profile);
              })
              .catchError((Object _) {}),
        );
        environment = await creating.timeout(const Duration(seconds: 10));
      }
      if (!_current(generation)) {
        await _release(environment, profile);
        return;
      }
      setState(() {
        _environment = environment;
        _profile = profile;
        _ready = true;
      });
      _loadDeadline = Timer(const Duration(seconds: 20), () {
        if (_current(generation) && _progress < 100) {
          _nextGeneration();
          _retryOnRecovery = true;
          setState(() => _error = '教程阅读器加载超时，请重试。');
        }
      });
    } catch (_) {
      final current = _current(generation);
      if (current) _nextGeneration();
      await _release(environment, profile);
      if (mounted && current) {
        setState(() => _error = '无法打开教程阅读器，请重试。');
      }
    }
  }

  Future<void> _release(
    WebViewEnvironment? environment,
    Directory? profile,
  ) async {
    try {
      await environment?.dispose().timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (profile != null) {
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          if (await profile.exists()) await profile.delete(recursive: true);
          return;
        } catch (_) {
          // Browser processes can hold files briefly after controller disposal.
          if (attempt < 2) {
            await Future<void>.delayed(const Duration(milliseconds: 150));
          }
        }
      }
      // Never reuse a private folder that is still held by native processes.
    }
  }

  void _retry() {
    _loadDeadline?.cancel();
    final environment = _environment;
    final profile = _profile;
    _nextGeneration();
    setState(() {
      _environment = null;
      _profile = null;
      _ready = false;
      _missingRuntime = false;
      _error = null;
      _resourceFailed = false;
      _retryOnRecovery = false;
      _progress = 0;
      _nativeKey = UniqueKey();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _release(environment, profile);
      if (mounted) unawaited(_initialize());
    });
  }

  Future<bool> _open(String raw, int generation) async {
    if (!_current(generation)) return false;
    final uri = resolveHtmlLink(raw, base: widget.resourceBase.toString());
    if (uri == null || uri.userInfo.isNotEmpty) return false;
    if (uri.toString().startsWith(TutorialPackage.linkPrefix)) {
      if (ModalRoute.of(context)?.isCurrent != true) return false;
      final host = context.findAncestorStateOfType<_TutorialDownloadHostState>();
      final owner = host?.owner ?? _download ?? _DownloadOwner();
      if (owner.route != null) return false;
      final slot = uri.toString().substring(TutorialPackage.linkPrefix.length);
      late final DialogRoute<void> route;
      route = xbDialogRoute<void>(
        context: context,
        brandColor: xbBrandColor(),
        builder: (_) => TutorialDownloadDialog(
          package: TutorialPackage.values.where((p) => p.slot == slot).firstOrNull,
          ownerActive: () => identical(owner.route, route),
          waitForReader: host == null ? null : () {
            if (!identical(owner.route, route) || host.ready) return null;
            return owner.pause();
          },
        ),
      );
      _download = owner;
      owner.document = host?.document;
      owner.reader = this;
      owner.route = route;
      try {
        await Navigator.of(context, rootNavigator: true).push(route);
        return identical(owner.route, route);
      } finally {
        if (identical(owner.route, route)) owner.clear();
      }
    }
    if (uri.host == widget.resourceBase.host &&
        uri.scheme == widget.resourceBase.scheme &&
        uri.port == widget.resourceBase.port) {
      final match = RegExp(r'^/docs/(\d+)$').firstMatch(uri.fragment);
      if (match != null) {
        final id = int.tryParse(match.group(1)!);
        if (id != null && id > 0) {
          try {
            await widget.onOpenTutorial(id);
            return _current(generation);
          } catch (_) {
            return false;
          }
        }
      }
    }
    try {
      return await ref.read(tutorialBrowserProvider)(uri);
    } catch (_) {
      return false;
    }
  }

  Future<void> _openInBrowser(Uri uri) async {
    final generation = _generation;
    try {
      if (await ref.read(tutorialBrowserProvider)(uri)) return;
    } catch (_) {
      // Rejection and a missing platform handler have the same recovery.
    }
    if (mounted && generation == _generation) {
      xbRefreshFailure(context, '无法打开浏览器，请检查默认浏览器设置后重试');
    }
  }

  @override
  void dispose() {
    _loadDeadline?.cancel();
    _nextGeneration();
    unawaited(_release(_environment, _profile));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    xbListenForReadRecovery(context, ref, () {
      if (_retryOnRecovery && _error != null) _retry();
    });
    if (!_supported) {
      final generation = _generation;
      return TutorialHtmlFallback(
        html: widget.html,
        resourceBase: widget.resourceBase,
        onOpenLink: (raw) => _open(raw, generation),
      );
    }
    final error = _error;
    if (error != null) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          XbErrorRetry(message: error, onRetry: _retry),
          if (_missingRuntime)
            TextButton(
              onPressed: () => _openInBrowser(
                Uri.parse('https://developer.microsoft.com/microsoft-edge/webview2/'),
              ),
              child: const Text('下载 WebView2'),
            ),
          TextButton(
            onPressed: () => _openInBrowser(widget.articleUrl),
            child: const Text('在浏览器中查看'),
          ),
        ],
      );
    }
    if (!_ready) return const Center(child: CircularProgressIndicator());
    final generation = _generation;
    return Column(
      children: [
        if (_resourceFailed)
          TextButton(onPressed: _retry, child: const Text('部分图片或样式未能加载 · 重新加载')),
        if (_progress < 100)
          LinearProgressIndicator(
            value: _progress > 0 ? _progress / 100 : null,
          ),
        Expanded(
          child: InAppWebView(
            key: _nativeKey,
            webViewEnvironment: _environment,
            initialData: InAppWebViewInitialData(
              data: widget.html,
              baseUrl: WebUri('about:blank'),
              mimeType: 'text/html',
              encoding: 'utf-8',
            ),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              // Android incognito clears cookies shared by other WebViews.
              incognito: defaultTargetPlatform != TargetPlatform.android,
              cacheEnabled: false,
              domStorageEnabled: false,
              useShouldOverrideUrlLoading: true,
              useOnDownloadStart: true,
              supportMultipleWindows: true,
              javaScriptCanOpenWindowsAutomatically: false,
              allowFileAccessFromFileURLs: false,
              allowUniversalAccessFromFileURLs: false,
              allowFileAccess: false,
              disableContextMenu: false,
            ),
            onReceivedServerTrustAuthRequest: (_, _) async =>
                ServerTrustAuthResponse(
                  action:
                      _current(generation) &&
                          XboardReleaseHttp.allowBadCertificate
                      ? ServerTrustAuthResponseAction.PROCEED
                      : ServerTrustAuthResponseAction.CANCEL,
                ),
            onWebViewCreated: (controller) {
              controller.addJavaScriptHandler(
                handlerName: 'tutorialCopy',
                callback: (arguments) async {
                  if (!_current(generation) ||
                      arguments.length != 1 ||
                      arguments.first is! String) {
                    return false;
                  }
                  try {
                    await Clipboard.setData(
                      ClipboardData(text: arguments.first as String),
                    );
                    return _current(generation);
                  } catch (_) {
                    return false;
                  }
                },
              );
              controller.addJavaScriptHandler(
                handlerName: 'tutorialLink',
                callback: (arguments) async =>
                    arguments.length == 1 && arguments.first is String
                    ? _open(arguments.first as String, generation)
                    : false,
              );
            },
            onProgressChanged: (_, progress) {
              if (_current(generation)) setState(() => _progress = progress);
            },
            onLoadStop: (_, _) {
              if (_current(generation)) {
                _loadDeadline?.cancel();
                setState(() => _progress = 100);
              }
            },
            onConsoleMessage: (_, message) {
              // This fixed marker confirms the prepared DOM/reader script,
              // without waiting for every image or logging page content.
              if (_current(generation) &&
                  message.message == '__xb_tutorial_ready__') {
                _loadDeadline?.cancel();
                setState(() => _progress = 100);
              }
            },
            onReceivedError: (_, request, _) {
              if (!_current(generation)) return;
              if (request.isForMainFrame == true) {
                _loadDeadline?.cancel();
                _retryOnRecovery = true;
                setState(() => _error = '教程加载失败，请重试。');
              } else if (request.isForMainFrame == false && !_resourceFailed &&
                  const {'http', 'https'}.contains(request.url.scheme)) {
                setState(() => _resourceFailed = true);
              }
            },
            onReceivedHttpError: (_, request, response) {
              if (_current(generation) && request.isForMainFrame == false &&
                  (response.statusCode ?? 0) >= 400 && !_resourceFailed) {
                setState(() => _resourceFailed = true);
              }
            },
            shouldOverrideUrlLoading: (_, action) async {
              final raw = action.request.url?.toString() ?? '';
              if (_current(generation) &&
                  ((raw.isEmpty && _progress == 0) ||
                      raw == 'about:blank' ||
                      raw.startsWith('about:blank#') ||
                      raw.startsWith('data:text/html'))) {
                return NavigationActionPolicy.ALLOW;
              }
              if (action.isForMainFrame) await _open(raw, generation);
              return NavigationActionPolicy.CANCEL;
            },
            onCreateWindow: (_, action) async {
              await _open(action.request.url?.toString() ?? '', generation);
              return false;
            },
            onDownloadStartRequest: (_, request) =>
                _open(request.url.toString(), generation),
            onPermissionRequest: (_, request) async => PermissionResponse(
              resources: request.resources,
              action: PermissionResponseAction.DENY,
            ),
          ),
        ),
      ],
    );
  }
}
