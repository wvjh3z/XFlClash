/// 结算页面只处理外部跳转、已支付、取消和失败。面板协议在服务层适配。
library;

sealed class CheckoutOutcomeUi {
  const CheckoutOutcomeUi();
}

/// 由系统打开第三方支付页面或支付应用。
final class CheckoutRedirect extends CheckoutOutcomeUi {
  final String url;
  const CheckoutRedirect(this.url);

  /// Never hand opaque payment data or arbitrary OS protocols to the launcher.
  Uri? get destination {
    if (url.contains(RegExp(r'[\s\\\x00-\x1f\x7f]'))) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return switch (uri.scheme) {
      'https' || 'http' || 'alipays' || 'alipay' || 'weixin' => uri,
      _ => null,
    };
  }
}

/// 余额抵扣全额，等价 R8.10 完成。
final class CheckoutPaid extends CheckoutOutcomeUi {
  const CheckoutPaid();
}

/// 用户取消 / 静默回退。
final class CheckoutCanceled extends CheckoutOutcomeUi {
  final String? message;
  const CheckoutCanceled([this.message]);
}

/// checkout 失败。
final class CheckoutFailed extends CheckoutOutcomeUi {
  final String message;
  const CheckoutFailed(this.message);
}
