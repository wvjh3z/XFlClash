import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/xb_apk_downloader.dart';

/// Process-local only. Never retain a download URL, exception or response.
final updateDiagnosticProvider =
    NotifierProvider<UpdateDiagnostic, DownloadResult?>(UpdateDiagnostic.new);

class UpdateDiagnostic extends Notifier<DownloadResult?> {
  ({DownloadResult result, DateTime at})? _lastFailure;
  ({DownloadResult result, DateTime at})? get lastFailure => _lastFailure;

  @override
  DownloadResult? build() => null;

  void record(DownloadResult result) {
    if (result == DownloadResult.busy) return;
    if (result != DownloadResult.success &&
        result != DownloadResult.installerCancelled) {
      _lastFailure = (result: result, at: DateTime.now());
    }
    state = result;
  }
}
