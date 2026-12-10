import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Brand builds use the FlClash base version as the platform build-name.
class XbBaseVersionLabel extends StatefulWidget {
  const XbBaseVersionLabel({super.key, required this.style});
  final TextStyle style;

  @override
  State<XbBaseVersionLabel> createState() => _XbBaseVersionLabelState();
}

class _XbBaseVersionLabelState extends State<XbBaseVersionLabel> {
  late final version = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
    future: version,
    builder: (_, result) =>
        Text('内核 ${result.data?.version ?? '—'}', style: widget.style),
  );
}
