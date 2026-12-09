import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:rust_api/window.dart';

/// This screen must work without a ProviderContainer, disk access or account.
class XbStartupScreen extends StatefulWidget {
  const XbStartupScreen({super.key, required this.name, required this.revealIfNeeded, required this.onExit, this.activate});
  final Future<bool> Function()? activate;
  final String name;
  /// True when visible or when this launch should no longer reveal a window.
  final Future<bool> Function() revealIfNeeded;
  final VoidCallback onExit;

  @override
  State<XbStartupScreen> createState() => _XbStartupScreenState();
}

class _XbStartupScreenState extends State<XbStartupScreen> with WindowListener {
  late Timer _timer;
  Timer? _retry;
  bool _revealing = false;
  bool _activationPending = false;
  bool _slow = false;
  bool _exiting = false;
  int _retrySeconds = 1;

  @override
  void initState() {
    super.initState();
    if (widget.activate != null) desktopWindow.addListener(this);
    _timer = Timer(const Duration(seconds: 5), () {
      setState(() => _slow = true);
      unawaited(_reveal());
    });
  }

  Future<void> _reveal() async {
    if (_revealing || _exiting || !mounted) return;
    _retry?.cancel();
    final activate = _activationPending;
    _activationPending = false;
    _revealing = true;
    late bool done;
    try {
      done = await (activate ? widget.activate!() : widget.revealIfNeeded());
    } finally {
      _revealing = false;
    }
    if (!mounted || _exiting) return;
    if (_activationPending) {
      unawaited(_reveal());
      return;
    }
    if (done) return;
    _activationPending = activate;
    _retry = Timer(Duration(seconds: _retrySeconds), _reveal);
    if (_retrySeconds < 8) _retrySeconds *= 2;
  }

  @override
  void onWindowActivate() {
    _activationPending = true;
    unawaited(_reveal());
  }

  @override
  void onWindowShouldTerminate() => _exit();

  void _exit() {
    if (_exiting) return;
    _exiting = true;
    _timer.cancel();
    _retry?.cancel();
    widget.onExit();
  }

  @override
  void dispose() {
    if (widget.activate != null) desktopWindow.removeListener(this);
    _retry?.cancel();
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: widget.name,
    debugShowCheckedModeBanner: false,
    theme: ThemeData.light(),
    darkTheme: ThemeData.dark(),
    home: Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(widget.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      Text(_slow ? '初始化用时较长，可以继续等待或退出。' : '正在启动…'),
      if (_slow) TextButton(onPressed: _exit, child: const Text('退出')),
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
