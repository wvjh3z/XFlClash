/// 返佣记录页（form-a · 原型「返佣记录」屏）。
///
/// 从「邀请返佣」页 →「查看返佣记录」push 进入（需登录）。
///
/// **纯流水**：后端 `invite/details` 只返回**已发放成功**的返佣（order_amount / get_amount /
/// created_at），无逐条状态、无被邀请人账号 —— 故每条仅展示「套餐订单返佣 · 时间 · +金额」。
///
/// **数据**：`commissionRecordsProvider`（autoDispose，进页拉、离页回收）。永不抛
/// （XbResult → AsyncError，由 [XbAsyncView] 分流）。
/// **复用框架**：XbBrandScaffold / XbAsyncView(骨架 list) / XbCard / XbEmptyState。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/xb_invite.dart';
import '../shell/widgets/xb_responsive.dart';
import '../providers/invite_provider.dart';
import '../services/withdraw_eligibility.dart' show commissionPageCents;
import '../util/format.dart';
import 'commission_read_view.dart';
import '../widgets/xb_components.dart';
import '../widgets/xb_theme.dart' show XbTokens;
import '../widgets/xb_ui_kit.dart' show XbBrandScaffold;

class CommissionRecordsPage extends ConsumerWidget {
  const CommissionRecordsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const XbBrandScaffold(
      title: '返佣记录',
      maxContentWidth: 1000,
      body: _RecordsBody(),
    );
  }
}

typedef _LedgerPage = ({List<XbCommissionRecord> rows, int cents});

String _commissionAmount(int cents) =>
    '+¥${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

class _RecordsBody extends ConsumerWidget {
  const _RecordsBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(commissionRecordsProvider).whenData((rows) {
      final cents = commissionPageCents(rows);
      if (cents == null) throw const FormatException('返佣记录异常');
      return (rows: rows, cents: cents);
    });
    return CommissionReadView<_LedgerPage>(
      data: async, errorText: '加载返佣记录失败', skeleton: XbSkeletonKind.list,
      content: _content,
      reload: () async {
        ref.invalidate(commissionRecordsProvider);
        await ref.read(commissionRecordsProvider.future);
      },
    );
  }

  Widget _content(BuildContext context, _LedgerPage page) {
    final records = page.rows;
    if (records.isEmpty) {
      return const XbEmptyState(
        icon: Icons.receipt_long,
        title: '暂无返佣记录',
        description: '邀请好友下载注册并成功购买套餐后，返佣记录会显示在这里。',
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      if (xbIsDesktopWidth(constraints.maxWidth)) {
        return _ledger(context, records, page.cents);
      }
      return _list(context, records);
    });
  }

  Widget _ledger(BuildContext context, List<XbCommissionRecord> records, int cents) {
    final t = XbTokens.of(context);
    final amount = TextStyle(color: t.onOk, fontWeight: FontWeight.w600);
    Widget row(String source, String time, String value, {bool header = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: XbTokens.s4),
        child: Row(children: [
          Expanded(child: Text(source)),
          Expanded(child: Text(time)),
          Expanded(child: Text(value, textAlign: TextAlign.end, style: header ? null : amount)),
        ]),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(XbTokens.s4),
      children: [
        XbCard(child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: XbTokens.s3,
          children: [
            Text('本页返佣 · ${records.length} 条记录'),
            Text(_commissionAmount(cents), style: amount.copyWith(fontSize: 24)),
          ],
        )),
        const SizedBox(height: XbTokens.s4),
        XbCard(child: Column(children: [
          row('返佣来源', '时间', '金额', header: true),
          for (final item in records) ...[
            const XbHairline(margin: 0),
            row('套餐订单返佣', xbDateMinute(item.createdAt), _commissionAmount(item.amountCents)),
          ],
        ])),
      ],
    );
  }

  Widget _list(BuildContext context, List<XbCommissionRecord> records) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        XbCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < records.length; i++) ...[
                if (i != 0)
                  Divider(
                      height: 1,
                      thickness: 1,
                      color: XbTokens.of(context).hair),
                _RecordRow(record: records[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 单条返佣流水行：绿色 redeem 徽标 + 「套餐订单返佣」+ 时间 + 右侧 +金额（绿）。
class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record});
  final XbCommissionRecord record;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: XbTokens.ok.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(Icons.redeem, size: 19, color: XbTokens.ok),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('套餐订单返佣',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: t.on)),
                const SizedBox(height: 3),
                Text(xbDateMinute(record.createdAt),
                    style: TextStyle(fontSize: 11.5, color: t.onv)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _commissionAmount(record.amountCents),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: XbTokens.ok,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
