@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Use the application binding in this standalone test: the widget test
  // binding deliberately skips registration of the bundled NOTICES.Z.
  WidgetsFlutterBinding.ensureInitialized();

  test('the embedded QR encoder has exactly one complete license', () async {
    final source = await File('lib/ui/qr_matrix.dart').readAsString();
    final notice = source
        .split('*/')
        .first
        .substring(2)
        .trim()
        .replaceAll('\r\n', '\n');
    const attribution = 'Copyright 2014, the Dart QR project authors.';
    expect(notice, startsWith(attribution));

    final entries = await LicenseRegistry.licenses.where((entry) {
      return entry.packages.contains('qr') ||
          entry is LicenseEntryWithLineBreaks &&
              entry.text.contains(attribution);
    }).toList();
    expect(entries, hasLength(1));
    final entry = entries.single as LicenseEntryWithLineBreaks;
    expect(entry.packages, contains('qr'));
    expect(entry.text.trim(), notice);
  });
}
