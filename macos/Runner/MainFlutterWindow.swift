import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
    private var hiddenAtLaunch = false

    override func awakeFromNib() {
        let flutterViewController = FlutterViewController()
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)
        
        RegisterGeneratedPlugins(registry: flutterViewController)
        let channel = FlutterMethodChannel(name: "xboard/startup-window",
                                          binaryMessenger: flutterViewController.engine.binaryMessenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard call.method == "show" else { result(FlutterMethodNotImplemented); return }
            guard let self else { result(false); return }
            self.hiddenAtLaunch = true
            if self.isMiniaturized { self.deminiaturize(nil) }
            self.makeKeyAndOrderFront(nil)
            if call.arguments as? Bool == true { NSApp.activate(ignoringOtherApps: true) }
            result(self.isVisible)
        }
        super.awakeFromNib()
    }
    override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        // Only the first order hides the window, which Dart shows once it is configured.
        if !hiddenAtLaunch {
            hiddenAtLaunch = true
            setIsVisible(false)
        }
    }
}
