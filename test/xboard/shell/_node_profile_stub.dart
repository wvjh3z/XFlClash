import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';

/// Isolate node UI and transport fixtures from local profile storage and Core
/// application. The shell ownership tests use the real probe instead.
final confirmedNodeProfile = loginProfileKindProvider.overrideWithBuild(
  (_, _) => LoginProfileKind.subscription,
);
