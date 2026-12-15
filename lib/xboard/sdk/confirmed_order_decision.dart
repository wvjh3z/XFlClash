part of 'xboard_service_impl.dart';

class _OrderDecisionSession {
  _OrderDecisionSession(this.revision);

  final int? revision;
  final Set<String> writes = {};
  // Keep the original write context even if a later read uses a new service.
  XbFailure<String?>? creationPendingReview;
  ({String tradeNo, int planId, PlanPeriod period})? knownCreation;
  _DecisionOrder? cancellationToVerify;
}

class _DecisionOrder {
  const _DecisionOrder({
    required this.tradeNo,
    this.status,
    this.planId,
    this.period,
    this.payableCents,
    this.balanceCents,
    this.surplusCents,
    this.creditCents,
    this.planName,
  });

  final String tradeNo;
  final OrderStatus? status;
  final int? planId;
  final PlanPeriod? period;
  final int? payableCents;
  final int? balanceCents;
  final int? surplusCents;
  final int? creditCents;
  final String? planName;
  int? get appliedSurplusCents => appliedOrderSurplusCents(
    net: payableCents!, balance: balanceCents ?? 0,
    surplus: surplusCents ?? 0, credit: creditCents,
  );

  bool get complete =>
      status != null &&
      planId != null &&
      period != null &&
      payableCents != null;

  bool matchesKnownFields(_DecisionOrder fresh) =>
      tradeNo == fresh.tradeNo &&
      (status == null || status == fresh.status) &&
      (planId == null || planId == fresh.planId) &&
      (period == null || period == fresh.period) &&
      (payableCents == null || payableCents == fresh.payableCents) &&
      (balanceCents == null || balanceCents == fresh.balanceCents) &&
      (surplusCents == null || surplusCents == fresh.surplusCents) &&
      (creditCents == null || creditCents == fresh.creditCents);

  bool samePendingQuote(_DecisionOrder other) =>
      status == OrderStatus.pending &&
      other.status == OrderStatus.pending &&
      tradeNo == other.tradeNo &&
      planId == other.planId &&
      period == other.period &&
      payableCents == other.payableCents &&
      (balanceCents ?? 0) == (other.balanceCents ?? 0) &&
      (surplusCents ?? 0) == (other.surplusCents ?? 0) &&
      creditCents == other.creditCents;

  bool confirmsCancellationOf(_DecisionOrder old) =>
      tradeNo == old.tradeNo &&
      status == OrderStatus.cancelled &&
      (planId == null || planId == old.planId) &&
      (period == null || period == old.period);
}

class _DecisionOrderSnapshot {
  const _DecisionOrderSnapshot(this.tradeNos, this.pending);

  final Set<String> tradeNos;
  final _DecisionOrder? pending;
}

const _paginationMarkers = {
  'current_page',
  'last_page',
  'per_page',
  'next_page_url',
  'prev_page_url',
  'page',
  'page_size',
  'has_more',
  'cursor',
  'next_cursor',
  'prev_cursor',
  'links',
  'meta',
};

int? _decisionAmount(Object? value) =>
    value is int && value >= 0 && value < 100000000000000 ? value : null;

Never _unknownOrderResponse() =>
    throw EndpointException('订单字段或状态无法确认', 200);

_DecisionOrder _parseDecisionOrder(Object? raw, {bool detail = false}) {
  if (raw is! Map<String, dynamic>) _unknownOrderResponse();
  final tradeNo = validatedOrderTradeNo(raw['trade_no']);
  final rawStatus = raw['status'];
  final status = rawStatus is int ? OrderStatus.fromRaw(rawStatus) : null;
  // Past terminal orders don't need price/plan data. But the identifier and
  // state are always required to establish completeness and uniqueness.
  if (tradeNo == null || (rawStatus != null && status == null)) {
    _unknownOrderResponse();
  }
  final rawPlanId = raw['plan_id'];
  final planId = rawPlanId is int && rawPlanId > 0 ? rawPlanId : null;
  final rawPeriod = raw['period'];
  final period = rawPeriod is String ? PlanPeriod.fromValue(rawPeriod) : null;
  final rawPayable = raw['total_amount'];
  final payableCents = _decisionAmount(rawPayable);
  final rawBalance = raw['balance_amount'];
  final balanceCents = _decisionAmount(rawBalance);
  final rawSurplus = raw['surplus_amount'];
  final surplusCents = _decisionAmount(rawSurplus);
  final rawCredit = raw['surplus_credit'];
  final creditCents = _decisionAmount(rawCredit);
  if ((detail || !(status?.isFinal ?? false)) &&
      ((rawPlanId != null && planId == null) ||
          (rawPeriod != null && period == null) ||
          (rawPayable != null && payableCents == null) ||
          (rawBalance != null && balanceCents == null) ||
          (rawSurplus != null && surplusCents == null) ||
          (rawCredit != null && creditCents == null))) {
    _unknownOrderResponse();
  }
  final rawPlan = raw['plan'];
  final name = rawPlan is Map<String, dynamic> ? rawPlan['name'] : null;
  return _DecisionOrder(
    tradeNo: tradeNo,
    status: status,
    planId: planId,
    period: period,
    payableCents: payableCents,
    balanceCents: balanceCents,
    surplusCents: surplusCents,
    creditCents: creditCents,
    planName: name is String && name.trim().isNotEmpty ? name : null,
  );
}

extension _ConfirmedOrderDecision on XboardServiceImpl {
  Future<T> _withKnownWriteRejection<T>(Future<T> Function() write) async {
    try {
      return await write();
    } on ApiException catch (error) {
      // Unclassified SDK panel parsing failures don't prove a write rejected.
      final code = error.code;
      if (code == null || code < 400 || code >= 500) _unknownOrderResponse();
      rethrow;
    }
  }

  Future<({Map<String, dynamic> raw, _DecisionOrder order})>
  _readOrderDetail(String tradeNo) async {
    if (validatedOrderTradeNo(tradeNo) == null) {
      throw ParameterException('订单号无效');
    }
    final raw = await _readOrderEvidence(
      '/api/v1/user/order/detail?trade_no=${Uri.encodeQueryComponent(tradeNo)}',
    );
    if (raw is! Map<String, dynamic>) _unknownOrderResponse();
    final order = _parseDecisionOrder(raw, detail: true);
    if (order.tradeNo != tradeNo || order.status == null) {
      _unknownOrderResponse();
    }
    return (raw: raw, order: order);
  }

  Future<_DecisionOrder> _decisionOrderDetail(String tradeNo) async =>
      (await _readOrderDetail(tradeNo)).order;

  Future<OrderDetail> _verifiedOrderDetail(String tradeNo) async {
    final result = await _readOrderDetail(tradeNo);
    final order = result.order;
    final raw = result.raw;
    if (!order.complete) _unknownOrderResponse();
    final discount = raw['discount_amount'];
    final fee = raw['handling_amount'];
    if ((discount != null && _decisionAmount(discount) == null) ||
        (fee != null && (fee is! int || _decisionAmount(fee.abs()) == null))) {
      _unknownOrderResponse();
    }
    // Critical fields were validated before the SDK DTO's numeric coercion
    // and the presentation mapping. No additional endpoint per poll.
    final m = OrderModel.fromJson(raw);
    return OrderDetail(
      summary: _mapOrderSummary(m),
      balanceAmountYuan: _centsToYuan(m.balanceAmount),
      surplusAmountYuan: _centsToYuan(m.surplusAmount),
      surplusCreditYuan: _centsToYuan(m.refundAmount),
      discountAmountYuan: _centsToYuan(m.discountAmount),
      handlingAmountYuan: _centsToYuan(m.handlingAmount),
    );
  }

  Future<XbResult<void>> _preflightOrderWrite(
    String tradeNo,
    String operation,
  ) async {
    final detail = await getOrder(tradeNo);
    if (detail.errorOrNull case final XbUnauthorized error) {
      return XbFailure(error);
    }
    if (detail.dataOrNull?.summary.status != XbOrderStatus.pending) {
      // No write was sent. Still request a status refresh in existing
      // consumers, rather than letting their last known display authorize it.
      return XbFailure(
        XbUnconfirmed(operation, '无法确认订单仍待支付，本次未发送请求，请核对订单状态。'),
      );
    }
    return const XbSuccess(null);
  }

  Future<_DecisionOrderSnapshot> _decisionOrderSnapshot() async {
    // This Xboard endpoint returns the whole history. The SDK pages only its
    // local cache of that response, and its DTO truncates numeric plan/status
    // fields. Read the same endpoint via the existing authenticated SDK HTTP
    // service to keep the wire fields and the single complete snapshot.
    final rows = await _readOrderEvidence('/api/v1/user/order/fetch');
    if (rows is! List) _unknownOrderResponse();
    final seen = <String>{};
    _DecisionOrder? pending;
    for (final raw in rows) {
      final row = _parseDecisionOrder(raw);
      if (!seen.add(row.tradeNo)) _unknownOrderResponse();
      if (row.status == OrderStatus.processing) _unknownOrderResponse();
      if (row.status?.isFinal ?? false) continue;

      // A candidate is always checked by its own order number. Missing list
      // fields may be filled in, but changed known fields require a new intent.
      final detail = await _decisionOrderDetail(row.tradeNo);
      if (!row.matchesKnownFields(detail)) _unknownOrderResponse();
      if (detail.status?.isFinal ?? false) continue;
      if (detail.status != OrderStatus.pending ||
          !detail.complete ||
          pending != null) {
        _unknownOrderResponse();
      }
      pending = detail;
    }
    return _DecisionOrderSnapshot(seen, pending);
  }

  Future<CouponInfo?> _replacementCoupon(
    ConfirmedOrderQuote quote,
    String code,
    PlanPeriod period,
  ) async {
    if (code.trim().isEmpty) return null;
    // The display adapter can return data from a failed envelope and coerce
    // fractional amounts. Neither is evidence for cancelling an existing order.
    final response = await _sdk.httpService.postRequest(
      '/api/v1/user/coupon/check',
      {'code': code, 'plan_id': quote.planId, 'period': period.value},
      extra: const {'_preserve_envelope': true, '_skip_retry': true},
    );
    final data = response['data'];
    if ((!response.containsKey('status') && !response.containsKey('success')) ||
        (response.containsKey('status') && response['status'] != 'success') ||
        (response.containsKey('success') && response['success'] != true) ||
        response['error'] != null ||
        response['errors'] != null ||
        data is! Map<String, dynamic> ||
        data['code'] != code) {
      return null;
    }

    // CouponResource returns plan IDs as strings and periods in legacy form.
    // A successful check doesn't reserve a use; reject contradictory evidence.
    final plans = data['limit_plan_ids'];
    final periods = data['limit_period'];
    final show = data['show'];
    if ((plans != null && (plans is! List || !plans.contains('${quote.planId}'))) ||
        (periods != null && (periods is! List || !periods.contains(period.value))) ||
        (show != null && show != true && show != 1)) {
      return null;
    }
    for (final limit in [data['limit_use'], data['limit_use_with_user']]) {
      if (limit != null && (limit is! int || limit <= 0)) return null;
    }
    final start = data['started_at'];
    final end = data['ended_at'];
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if ((start != null && (start is! int || start < 0 || start > now)) ||
        (end == null && quote.couponEndsAt != null) ||
        (end != null && (end is! int || end < 0 || end > 8640000000000))) {
      return null;
    }

    final type = data['type'];
    final value = _decisionAmount(data['value']);
    if (type is! int || value == null || (type != 1 && type != 2) ||
        (type == 2 && value > 100)) {
      return null;
    }
    final coupon = CouponInfo(
      code: code,
      type: type,
      value: value,
      endedAt: end is int ? DateTime.fromMillisecondsSinceEpoch(end * 1000) : null,
    );
    final discount = coupon.estimatedDiscountCents(quote.catalogCents);
    return quote.catalogCents - discount == quote.estimatedCents ? coupon : null;
  }

  Future<XbResult<String?>> _decideConfirmedOrder(
    _OrderDecisionSession session,
    ConfirmedOrderQuote quote,
    bool Function() current,
    Future<bool> Function(ConfirmedOrderConflict) confirm,
    void Function(ConfirmedOrderStage stage)? onStage,
  ) async {
    // Keep only this decision's own expiry, including either of the parallel
    // evidence reads. The outer boundary rechecks the caller and session.
    XbResult<String?> stopped = const XbSuccess(null);
    Future<XbResult<T>> run<T>(String operation, Future<T> Function() body) async {
      final result = await _runGuarded(operation, body);
      if (_ownsExpiry(result.errorOrNull)) stopped = XbFailure(result.errorOrNull!);
      return result;
    }

    Future<bool> matchesExpectedSubscription() async {
      final expected = quote.expectedSubscription;
      if (expected == null) return true;
      // The display DTO truncates fractional numbers and cannot distinguish
      // a missing expiry from an explicitly non-expiring subscription.
      final read = await run('getSubscription', () async {
        final data = await _readOrderEvidence('/api/v1/user/getSubscribe');
        if (data case {
          'plan_id': final int? planId,
          'transfer_enable': final int bytes,
          'expired_at': final int? seconds,
        }) {
          // Check Dart's DateTime range before multiplying seconds by 1000.
          if ((planId != null && planId < 0) || bytes < 0 ||
              (seconds != null && (seconds < 0 || seconds > 8640000000000))) {
            return false;
          }
          return expected.matches(
            planId,
            bytes,
            seconds == null ? null : DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
          );
        }
        return false;
      });
      return read.dataOrNull == true;
    }

    const review = XbFailure<String?>(
      XbUnconfirmed('confirmOrder', '订单状态发生变化或无法确认，请先前往“我的订单”核对。'),
    );
    const cancelUnknown = XbFailure<String?>(
      XbUnconfirmed('cancelOrder', '未能确认旧单已取消，本次没有创建新订单，请核对“我的订单”。'),
    );
    const cancelledWithoutReplacement = XbFailure<String?>(
      XbUnconfirmed('cancelOrder', '旧单已取消，本次没有创建新订单，请核对“我的订单”。'),
    );
    const expiredCoupon = XbFailure<String?>(
      XbBusiness(BusinessErrorKind.generic, '优惠码已过期，请重新验证。', null),
    );
    const changedSubscription = XbFailure<String?>(
      XbBusiness(BusinessErrorKind.generic, '当前套餐状态已变化或无法核对，请返回重试。', null),
    );
    if (quote.planId <= 0 || _decisionAmount(quote.estimatedCents) == null) {
      return const XbFailure(
        XbBusiness(BusinessErrorKind.generic, '无法确认套餐价格，请返回重选。', null),
      );
    }
    DateTime? recheckedCouponEnd;
    bool couponCurrent() =>
        (quote.couponEndsAt?.isAfter(DateTime.now()) ?? true) &&
        (recheckedCouponEnd?.isAfter(DateTime.now()) ?? true);
    if (!couponCurrent()) return expiredCoupon;
    onStage?.call(ConfirmedOrderStage.checking);

    // A coupon changes the estimate, not the catalog price the user selected.
    // Reset eligibility is independent of renewal permission: re-read the same
    // catalog the reset dialog used rather than the renewal-only ID lookup.
    Future<bool> quoteStillAvailable() async {
      final reset = quote.period == XbPlanPeriod.resetTraffic;
      final lookup = await run('getPlan', () => _readOrderEvidence(
        reset ? '/api/v1/user/plan/fetch' : '/api/v1/user/plan/fetch?id=${quote.planId}',
      ));
      Object? plan = lookup.dataOrNull;
      if (reset) {
        if (plan is! List || quote.expectedSubscription?.planId != quote.planId) return false;
        if (plan.any((p) => p is! Map || p['id'] is! int)) return false;
        final matches = plan.whereType<Map>().where((p) => p['id'] == quote.planId);
        if (matches.length != 1) return false;
        plan = matches.single;
      }
      if (plan is! Map || plan['id'] is! int || plan['id'] != quote.planId) return false;
      if (!reset && quote.expectedSubscription?.planId == quote.planId &&
          plan['renew'] != true && plan['renew'] != 1) {
        return false;
      }
      final raw = plan[_toSdkPeriod(quote.period).value];
      final cents = raw is num ? raw : raw is String ? num.tryParse(raw) : null;
      return cents != null && cents.isFinite && cents >= 0 && cents < 1e14 &&
          (reset || quote.catalogCents > 0) && (cents - quote.catalogCents).abs() <= 0.000001;
    }
    const changedQuote = XbFailure<String?>(XbBusiness(BusinessErrorKind.generic,
        '套餐、所选周期或价格已变化，或暂时无法核实，请返回重新选择。', null));

    // If the old response was lost, only read. A cancelled detail is not
    // permission to continue a previous replacement on a later tap.
    if (session.creationPendingReview case final pendingReview?) {
      if (session.knownCreation case final prior?) {
        final checked = await run(
          'getOrder',
          () => _decisionOrderDetail(prior.tradeNo),
        );
        if (!current()) return stopped;
        final order = checked.dataOrNull;
        if (order != null &&
            order.complete &&
            order.planId == prior.planId &&
            order.period == prior.period) {
          session.creationPendingReview = null;
          session.knownCreation = null;
          return review;
        }
      } else {
        await run('getOrders', _decisionOrderSnapshot);
      }
      return current() ? pendingReview : stopped;
    }
    if (session.cancellationToVerify case final old?) {
      final checked = await run(
        'getOrder',
        () => _decisionOrderDetail(old.tradeNo),
      );
      if (!current()) return stopped;
      if (checked.dataOrNull case final known?) {
        if (known.confirmsCancellationOf(old)) {
          session.cancellationToVerify = null;
          return cancelledWithoutReplacement;
        }
        if (known.status == OrderStatus.completed ||
            known.status == OrderStatus.discounted ||
            old.samePendingQuote(known)) {
          session.cancellationToVerify = null;
        }
      }
      return cancelUnknown;
    }

    // These are independent authenticated reads in the same request-validity
    // scope. Never reuse their evidence across user consent or a write.
    Future<(bool, XbResult<_DecisionOrderSnapshot>)> readIntentEvidence() => (
      matchesExpectedSubscription(),
      run('getOrders', _decisionOrderSnapshot),
    ).wait;

    final (subscriptionMatches, first) = await readIntentEvidence();
    if (!current()) return stopped;
    if (!subscriptionMatches) return changedSubscription;
    final initial = first.dataOrNull;
    if (initial == null) return review;
    if (!couponCurrent()) return expiredCoupon;
    final snapshotTrades = initial.tradeNos;
    final existing = initial.pending;
    final period = _toSdkPeriod(quote.period);
    var replaced = false;
    if (existing != null) {
      final sameProduct =
          existing.planId == quote.planId && existing.period == period;
      onStage?.call(ConfirmedOrderStage.awaitingConfirmation);
      final consent = await confirm(
        ConfirmedOrderConflict(
          sameSelection: sameProduct,
          quote: quote,
          existingTradeNo: existing.tradeNo,
          existingPlanName: existing.planName ?? '套餐 #${existing.planId}',
          existingPeriod: _toXbPeriod(existing.period!),
          existingPayableCents: existing.payableCents!,
          existingBalanceCents: existing.balanceCents ?? 0,
          existingAppliedSurplusCents: existing.appliedSurplusCents,
        ),
      );
      if (!current() || !consent) return stopped;
      onStage?.call(ConfirmedOrderStage.checking);
      final (subscriptionStillMatches, second) = await readIntentEvidence();
      if (!current()) return stopped;
      if (!subscriptionStillMatches) return changedSubscription;
      final checkedAgain = second.dataOrNull;
      final latest = checkedAgain?.pending;
      if (latest == null || !existing.samePendingQuote(latest)) return review;
      snapshotTrades.addAll(checkedAgain!.tradeNos);
      if (!couponCurrent()) return expiredCoupon;

      final available = await quoteStillAvailable();
      if (!current()) return stopped;
      if (!available) return changedQuote;
      if (!couponCurrent()) return expiredCoupon;
      if (quote.couponCode case final code?) {
        final check = await run(
          'checkCoupon',
          () => _replacementCoupon(quote, code, period),
        );
        if (!current()) return stopped;
        final coupon = check.dataOrNull;
        if (coupon == null) {
          return const XbFailure(
            XbBusiness(BusinessErrorKind.generic, '优惠码已变化或无法核实，请重新验证。', null),
          );
        }
        recheckedCouponEnd = coupon.endedAt;
        if (!couponCurrent()) return expiredCoupon;
      }
      session.cancellationToVerify = existing;
      final cancel = await run(
        'cancelOrder',
        () {
          onStage?.call(ConfirmedOrderStage.cancelling);
          return _sdk.order.cancelOrder(existing.tradeNo);
        },
      );
      if (cancel.errorOrNull case final XbRateLimit limit) {
        // A rejected cancel does not authorize creation or need readback.
        session.cancellationToVerify = null;
        return current() ? XbFailure(limit) : stopped;
      }
      if (!current()) return stopped;
      onStage?.call(ConfirmedOrderStage.checkingCancellation);
      final cancelled = await run(
        'getOrder',
        () => _decisionOrderDetail(existing.tradeNo),
      );
      if (!current()) return stopped;
      if (cancelled.dataOrNull?.confirmsCancellationOf(existing) != true) {
        return cancelUnknown;
      }
      session.cancellationToVerify = null;
      if (cancel.dataOrNull != true) return cancelledWithoutReplacement;
      replaced = true;

      onStage?.call(ConfirmedOrderStage.checking);
      final (subscriptionAfterCancel, afterCancel) = await readIntentEvidence();
      if (!current()) return stopped;
      final after = afterCancel.dataOrNull;
      if (!subscriptionAfterCancel ||
          after == null ||
          after.pending != null ||
          !couponCurrent()) {
        return cancelledWithoutReplacement;
      }
      snapshotTrades.addAll(after.tradeNos);
    }

    if (!current()) return stopped;
    final expiryBeforeCreate = replaced ? cancelledWithoutReplacement : expiredCoupon;
    if (!couponCurrent()) return expiryBeforeCreate;
    final available = await quoteStillAvailable();
    if (!current()) return stopped;
    if (!available) {
      return replaced ? cancelledWithoutReplacement : changedQuote;
    }
    if (!couponCurrent()) return expiryBeforeCreate;
    final createUnknown = replaced
        ? const XbFailure<String?>(
            XbUnconfirmed('createOrder', '旧单已取消，新单结果尚未确认，请核对“我的订单”，不要重复下单。'),
          )
        : const XbFailure<String?>(
            XbUnconfirmed('createOrder', '下单结果尚未确认，请核对“我的订单”，不要重复下单。'),
          );
    session.creationPendingReview = createUnknown;
    final creation = await run('createOrder', () async {
      final no = await _withKnownWriteRejection(
        () {
          onStage?.call(ConfirmedOrderStage.creating);
          return _sdk.order.createOrder(
            quote.planId,
            period.value,
            couponCode: quote.couponCode,
          );
        },
      );
      if (snapshotTrades.contains(no)) _unknownOrderResponse();
      return validatedOrderTradeNo(no) ?? _unknownOrderResponse();
    });
    if (creation case XbSuccess<String>(:final data)) {
      session.knownCreation = (
        tradeNo: data,
        planId: quote.planId,
        period: period,
      );
    }
    if (creation case XbFailure<String>(:final error)
        when error is XbBusiness ||
            error is XbRateLimit ||
            error is XbUnauthorized ||
            error is XbNetwork && error.kind == NetworkErrorKind.cancelled) {
      session.creationPendingReview = null;
      if (!current()) return stopped;
      if (replaced) {
        if (error is XbRateLimit) {
          return XbFailure(XbRateLimit.afterOrderCancellation(error));
        }
        return XbFailure(
          XbUnconfirmed('createOrder', '旧单已取消，新单未创建。${error.message}'),
        );
      }
      return XbFailure(error);
    }
    if (!current()) return stopped;
    onStage?.call(ConfirmedOrderStage.verifying);
    if (creation case XbSuccess<String>(:final data)) {
      final checked = await run(
        'getOrder',
        () => _decisionOrderDetail(data),
      );
      if (!current()) return stopped;
      final created = checked.dataOrNull;
      if (created != null &&
          created.complete &&
          created.planId == quote.planId &&
          created.period == period) {
        session.creationPendingReview = null;
        session.knownCreation = null;
        return created.status == OrderStatus.pending
            ? XbSuccess(data)
            : const XbFailure(
                XbUnconfirmed('createOrder', '新订单已记录，请核对它的最新状态。'),
              );
      }
    } else {
      // No identifier was returned. Refresh without selecting by date, plan,
      // or amount; do not infer failure from an empty response.
      await run('getOrders', _decisionOrderSnapshot);
    }
    return current() ? createUnknown : stopped;
  }
}
