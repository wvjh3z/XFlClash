import Cocoa
import FlutterMacOS

public final class XboardDesktopPlugin: NSObject, FlutterPlugin {
    private weak var registrar: FlutterPluginRegistrar?
    private var startup: FlutterMethodChannel?
    private var listening = false
    private var pending: String?
    private static let reopen = Notification.Name("FlClashApplicationReopen")
    private static let terminate = Notification.Name("FlClashApplicationShouldTerminate")

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "xboard/desktop", binaryMessenger: registrar.messenger)
        let plugin = XboardDesktopPlugin()
        plugin.registrar = registrar
        registrar.addMethodCallDelegate(plugin, channel: channel)
        let startup = FlutterMethodChannel(name: "xboard/desktop/startup", binaryMessenger: registrar.messenger)
        plugin.startup = startup
        startup.setMethodCallHandler { [weak plugin] call, result in
            DispatchQueue.main.async {
                guard let plugin else { return result(FlutterMethodNotImplemented) }
                switch call.method {
                case "listen":
                    plugin.listening = true
                    if let event = plugin.pending {
                        plugin.pending = nil
                        plugin.startup?.invokeMethod(event, arguments: nil)
                    }
                    // The Rust observer is installed asynchronously after listen.
                    return result(true)
                case "cancel":
                    NotificationCenter.default.removeObserver(plugin)
                    plugin.pending = nil
                    plugin.listening = false
                    plugin.startup = nil
                default:
                    return result(FlutterMethodNotImplemented)
                }
                result(nil)
            }
        }
        // The runner posts both notifications synchronously on the AppKit
        // thread. Capture them from registration, before Dart mounts a page.
        for name in [reopen, terminate] {
            NotificationCenter.default.addObserver(
                plugin, selector: #selector(XboardDesktopPlugin.startupNotification(_:)),
                name: name, object: nil
            )
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func startupNotification(_ notification: Notification) {
        guard Thread.isMainThread else { return }
        let event = notification.name == Self.terminate ? "terminate" : "reopen"
        if listening {
            startup?.invokeMethod(event, arguments: nil)
        } else if pending != "terminate" {
            pending = event
        }
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        // Let nib loading and generated plugin registration finish before touching AppKit.
        DispatchQueue.main.async {
            switch call.method {
            case "showStartupWindow":
                guard let activate = call.arguments as? NSNumber,
                      CFGetTypeID(activate) == CFBooleanGetTypeID() else {
                    result(FlutterError(code: "invalid_argument", message: "Expected a Boolean.", details: nil))
                    return
                }
                result(self.showStartupWindow(activate: activate.boolValue))
            case "focusBorrowedWindow":
                // StandardMessageCodec sends signed Int32 or Int64. NSNumber casts
                // alone would also accept Booleans and integral doubles.
                guard let number = call.arguments as? NSNumber,
                      ["i", "q"].contains(String(cString: number.objCType)),
                      let handle = Int(exactly: number), handle > 0 else {
                    result(FlutterError(code: "invalid_argument", message: "Expected a window handle.", details: nil))
                    return
                }
                self.focusBorrowedWindow(handle, result: result)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    @MainActor
    private func showStartupWindow(activate: Bool) -> Bool {
        // Resolve this engine's window at call time, never the current key window.
        guard let window = registrar?.view?.window else { return false }
        if activate && window.isMiniaturized { window.deminiaturize(nil) }
        func reveal() {
            if activate { window.makeKeyAndOrderFront(nil) }
            else { window.orderFront(nil) }
        }
        reveal()
        // Upstream MainFlutterWindow.order hides its first order synchronously.
        // If this request was that first order, the one-shot hide is now spent.
        if !window.isVisible { reveal() }
        if activate { activateApplication() }
        return window.isVisible
    }

    @MainActor
    private func focusBorrowedWindow(_ handle: Int, result: @escaping FlutterResult) {
        // Compare addresses of live AppKit objects; never turn an input into a pointer.
        guard let mainWindow = registrar?.view?.window,
              let window = NSApp.windows.first(where: {
                  Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) == handle
              }), window !== mainWindow, window.contentView != nil, window.canBecomeKey else {
            result(FlutterError(code: "window_unavailable", message: "Borrowed window unavailable.", details: nil))
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        activateApplication()
        // AppKit may defer or deny activation. Do not retire a live session
        // just because another application retains keyboard focus.
        result(true)
    }

    @MainActor
    private func activateApplication() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
