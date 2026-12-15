import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'xb_theme.dart' show XbTokens;

/// This screen must work without a ProviderContainer, disk access or account.
class XbStartupScreen extends StatefulWidget {
  const XbStartupScreen({
    super.key,
    required this.name,
    required this.onSlow,
    required this.onExit,
    this.onDispose,
  });
  final String name;
  final VoidCallback onSlow;
  final VoidCallback onExit;
  final VoidCallback? onDispose;

  @override
  State<XbStartupScreen> createState() => _XbStartupScreenState();
}

class _XbStartupScreenState extends State<XbStartupScreen> {
  late Timer _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 5), () {
      setState(() => _slow = true);
      widget.onSlow();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: widget.name,
    debugShowCheckedModeBanner: false,
    theme: ThemeData.light().copyWith(scaffoldBackgroundColor: XbTokens.light.sf),
    darkTheme: ThemeData.dark(),
    home: Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(widget.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      Text(_slow ? '初始化用时较长，可以继续等待或退出。' : '正在启动…'),
      if (_slow) TextButton(onPressed: widget.onExit, child: const Text('退出')),
    ]))),
  );
}

/// A placeholder frame is not the first frame of the real client.
class XbApplicationFrame extends StatelessWidget {
  const XbApplicationFrame({super.key, required this.ready, required this.child});
  final Completer<void> ready;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!ready.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && !ready.isCompleted) ready.complete();
      });
    }
    return child;
  }
}
