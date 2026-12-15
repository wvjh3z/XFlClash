/// Authenticated tutorial reader. Article headings belong to the HTML itself.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_state_provider.dart';
import '../providers/catalog_read_cache.dart' show shopPanelScopeProvider;
import '../providers/tutorial_provider.dart';
import '../providers/xboard_providers.dart';
import '../util/tutorial_html.dart';
import '../util/tutorial_resource_base.dart';
import '../widgets/tutorial_webview.dart';
import '../widgets/xb_async_view.dart';
import '../models/xb_tutorial.dart';
import '../widgets/xb_network_read_recovery.dart';
import '../widgets/xb_components.dart';
import '../widgets/xb_feedback.dart' show xbBrandColor;
import '../widgets/xb_theme.dart' show xbPush;
import '../widgets/xb_ui_kit.dart' show XbBrandScaffold;

class TutorialReaderContent {
  const TutorialReaderContent({
    required this.html,
    required this.resourceBase,
    required this.openTutorial,
    required this.articleId,
  });
  final String html;
  final Uri resourceBase;
  final Future<void> Function(int id) openTutorial;
  final int articleId;
}

typedef TutorialReaderBuilder =
    Widget Function(BuildContext context, TutorialReaderContent content);

/// Native views are replaceable for page-state tests, without faking DOM tests.
final tutorialReaderBuilderProvider = Provider<TutorialReaderBuilder>(
  (ref) =>
      (context, content) => TutorialWebView(
        html: content.html,
        resourceBase: content.resourceBase,
        onOpenTutorial: content.openTutorial,
        articleUrl: content.resourceBase.replace(
          fragment: '/docs/${content.articleId}',
        ),
      ),
);

class TutorialDetailPage extends ConsumerWidget {
  const TutorialDetailPage({super.key, required this.id});
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authenticated =
        ref.watch(authStateProvider) == AuthState.authenticated;
    return XbBrandScaffold(
      title: '教程详情',
      // Tutorial content manages its own spacing and should fill the reader.
      maxContentWidth: double.infinity,
      actions: [
        if (authenticated)
          IconButton(
            tooltip: '刷新教程',
            icon: const Icon(Icons.refresh),
            onPressed: ref.watch(tutorialDetailProvider(id)).isLoading
                ? null
                : () => ref.invalidate(tutorialDetailProvider(id)),
          ),
      ],
      // Do not animate the old native document into the guest state.
      body: authenticated
          ? _DetailBody(
              key: ValueKey((
                id,
                ref.read(authStateProvider.notifier).sessionRevision,
                ref.watch(shopPanelScopeProvider),
              )),
              id: id,
            )
          : const XbEmptyState(
              icon: Icons.lock_outline,
              title: '请先登录',
              description: '登录后查看使用教程。',
            ),
    );
  }
}

class _DetailBody extends ConsumerStatefulWidget {
  const _DetailBody({super.key, required this.id});
  final int id;
  @override
  ConsumerState<_DetailBody> createState() => _DetailBodyState();
}

class _DetailBodyState extends ConsumerState<_DetailBody> {
  _Article? _article;
  String? _endpoint;
  bool _requiresIpPlan = false;
  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final endpoint = ref.watch(apiEndpointProvider);
    if (_endpoint != endpoint) {
      _endpoint = endpoint;
      _article = null;
    }
    final async = ref.watch(tutorialDetailProvider(id));
    xbListenForPendingReadRecovery(context, ref,
      state: () => ref.read(tutorialDetailProvider(id)),
      future: () => ref.read(tutorialDetailProvider(id).future),
      current: () => _article == null && widget.id == id,
      retry: () => ref.invalidate(tutorialDetailProvider(id)),
    );
    if (async is AsyncData<XbTutorialDetail>) {
      final next = async.value;
      final previous = _article?.detail;
      // Revalidating a snapshot produces a new model even for the same document.
      // Keep the mounted reader (including its download) until a reader input changes.
      if (previous == null || previous.body != next.body ||
          previous.resourceBase != next.resourceBase ||
          previous.requiresIpPlan != next.requiresIpPlan) {
        _article = next.body.trim().isEmpty ? null : _Article(id: id, detail: next);
      }
    } else if (async.hasError && !xbIsRecoverableReadError(async.error)) {
      _article = null;
    }
    final detail = _article?.detail;
    // Keep observing access to the initiating article during a mirror gap.
    _requiresIpPlan = detail?.requiresIpPlan ?? (async.isLoading && _requiresIpPlan);
    final denied = _requiresIpPlan && !ref.watch(ipTutorialPlanAccessProvider);
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final panel = ref.read(shopPanelScopeProvider);
    return TutorialDownloadHost(
      endpoint: endpoint,
      document: denied ? null : detail,
      pending: !denied && async.isLoading,
      // Provider changes can precede the next frame (including a manifest
      // selecting another endpoint just before a fast probe completes).
      canLaunch: () =>
          mounted &&
          detail != null &&
          ref.read(authStateProvider) == AuthState.authenticated &&
          ref.read(authStateProvider.notifier).sessionRevision == revision &&
          ref.read(shopPanelScopeProvider) == panel &&
          ref.read(apiEndpointProvider) == endpoint &&
          identical(ref.read(tutorialDetailProvider(id)), async) &&
          (!detail.requiresIpPlan || ref.read(ipTutorialPlanAccessProvider)),
      child: _content(id, async, denied: denied && detail != null),
    );
  }

  Widget _content(int id, AsyncValue<XbTutorialDetail> async, {required bool denied}) {
    if (denied) {
      return const XbEmptyState(icon: Icons.lock_outline, title: '当前套餐无法查看这篇教程');
    }
    final article = _article;
    if (article != null) {
      return Column(children: [
        Expanded(child: article),
        if (async.hasError && !async.isLoading)
          TextButton(onPressed: () => ref.invalidate(tutorialDetailProvider(id)),
              child: const Text('刷新失败，保留当前正文 · 重试')),
      ]);
    }
    return XbAsyncView(
      loading: async.isLoading,
      loadingWidget: const _ArticleSkeleton(),
      error: async.hasError ? async.error : null,
      errorFallback: '加载教程失败',
      onRetry: () => ref.invalidate(tutorialDetailProvider(id)),
      builder: (_) => const XbEmptyState(
            icon: Icons.menu_book_outlined,
            title: '教程暂无内容',
            description: '请稍后刷新重试。',
          ),
    );
  }
}

class _Article extends ConsumerWidget {
  const _Article({required this.id, required this.detail});
  final int id;
  final XbTutorialDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resourceBase =
        tutorialResourceBase(detail.resourceBase) ??
        tutorialResourceBase(ref.read(apiEndpointProvider)) ??
        Uri.parse('https://invalid.example/');
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return _Document(
      key: ValueKey((id, revision, ObjectKey(detail), dark)),
      id: id,
      body: detail.body,
      resourceBase: resourceBase,
      dark: dark,
      revision: revision,
    );
  }
}

// Generate the HTML (including its random CSP nonce) once per mounted document.
// Refreshing an identical snapshot must not invalidate an in-flight download.
class _Document extends ConsumerStatefulWidget {
  const _Document({
    required super.key, required this.id, required this.body,
    required this.resourceBase, required this.dark, required this.revision,
  });
  final int id;
  final String body;
  final Uri resourceBase;
  final bool dark;
  final int revision;

  @override
  ConsumerState<_Document> createState() => _DocumentState();
}

class _DocumentState extends ConsumerState<_Document> {
  late final _content = TutorialReaderContent(
    articleId: widget.id,
    html: buildTutorialHtml(widget.body, resourceBase: widget.resourceBase, isDark: widget.dark),
    resourceBase: widget.resourceBase,
    openTutorial: (nextId) async {
      if (!mounted || ref.read(authStateProvider) != AuthState.authenticated ||
          ref.read(authStateProvider.notifier).sessionRevision != widget.revision) {
        return;
      }
      await xbPush(context, TutorialDetailPage(id: nextId), brandColor: xbBrandColor());
    },
  );

  @override
  Widget build(BuildContext context) => ref.watch(tutorialReaderBuilderProvider)(context, _content);
}

/// 只在等待正文时使用；收到正文后由阅读器显示文章自己的标题和排版。
class _ArticleSkeleton extends StatelessWidget {
  const _ArticleSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        children: const [
          XbLoadingLabel('正在加载教程正文'),
          XbSkeletonBar(widthFactor: 0.68, height: 22),
          SizedBox(height: 12),
          XbSkeletonBar(widthFactor: 0.42, height: 12),
          Divider(height: 33, thickness: 1),
          XbSkeletonBar(),
          SizedBox(height: 10),
          XbSkeletonBar(widthFactor: 0.96),
          SizedBox(height: 22),
          XbSkeletonBar(widthFactor: 0.38, height: 15),
          SizedBox(height: 12),
          XbSkeletonBar(),
          SizedBox(height: 10),
          XbSkeletonBar(widthFactor: 0.92),
          SizedBox(height: 10),
          XbSkeletonBar(widthFactor: 0.97),
          SizedBox(height: 10),
          XbSkeletonBar(widthFactor: 0.60),
        ],
    );
  }
}
