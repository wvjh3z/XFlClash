# The final APK check follows the actual registration, channel binding and
# method dispatch. Keep these boundaries inspectable, not the entire engine.
-keep,includedescriptorclasses class com.follow.clash.xboard.ApkInstallerPlugin {
    public <init>();
    public void onAttachedToEngine(...);
    public void onMethodCall(...);
    private void installApk(java.lang.String);
}
-keepclassmembers class io.flutter.plugin.common.MethodCall {
    public java.lang.String method;
    public java.lang.Object argument(java.lang.String);
}
-keepclassmembers interface io.flutter.plugin.common.MethodChannel$Result {
    public void success(java.lang.Object);
    public void notImplemented();
}
-keep,includedescriptorclasses class io.flutter.plugin.common.MethodChannel {
    public <init>(io.flutter.plugin.common.BinaryMessenger, java.lang.String);
    public void setMethodCallHandler(io.flutter.plugin.common.MethodChannel$MethodCallHandler);
}
-keep,includedescriptorclasses interface io.flutter.embedding.engine.plugins.PluginRegistry {
    public void add(io.flutter.embedding.engine.plugins.FlutterPlugin);
}
-keepclassmembers class io.flutter.embedding.engine.FlutterEngine {
    public io.flutter.embedding.engine.plugins.PluginRegistry getPlugins();
}
-keep,includedescriptorclasses class io.flutter.plugins.GeneratedPluginRegistrant {
    public static void registerWith(io.flutter.embedding.engine.FlutterEngine);
}
