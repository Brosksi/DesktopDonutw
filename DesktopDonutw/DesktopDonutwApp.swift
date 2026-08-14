import SwiftUI
import AppKit

@main
struct DesktopDonutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .background(WindowConfigurer())
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async {
            self.configureWindows()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        savePosition()
    }

    func applicationDidResignActive(_ notification: Notification) {
        savePosition()
    }

    private func savePosition() {
        if let w = NSApplication.shared.windows.first {
            let f = w.frame
            UserDefaults.standard.set(Double(f.origin.x), forKey: "widget_x")
            UserDefaults.standard.set(Double(f.origin.y), forKey: "widget_y")
            UserDefaults.standard.set(true, forKey: "widget_position_saved")
            UserDefaults.standard.synchronize()
        }
    }

    private func configureWindows() {
        for window in NSApplication.shared.windows {
            configureWindow(window)
        }
    }

    private func configureWindow(_ w: NSWindow) {
        w.styleMask = [.borderless, .fullSizeContentView, .titled]
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isOpaque = false
        w.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.88)
        w.hasShadow = true
        w.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        w.ignoresMouseEvents = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.standardWindowButton(.closeButton)?.isHidden = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.contentView?.wantsLayer = true
        w.contentView?.layer?.cornerRadius = 18
        w.contentView?.layer?.masksToBounds = true

        let savedX = UserDefaults.standard.double(forKey: "widget_x")
        let savedY = UserDefaults.standard.double(forKey: "widget_y")
        let hasPosition = UserDefaults.standard.bool(forKey: "widget_position_saved")
        let locked = UserDefaults.standard.bool(forKey: "widget_locked")

        w.setContentSize(NSSize(width: 560, height: 270))
        w.isMovable = !locked

        if hasPosition {
            w.setFrameOrigin(NSPoint(x: savedX, y: savedY))
        } else if let screen = w.screen ?? NSScreen.main {
            let vf = screen.visibleFrame
            w.setFrameOrigin(NSPoint(
                x: vf.midX - 280,
                y: vf.maxY - 300
            ))
        }

        // Retry position restore after window is fully attached
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if hasPosition {
                w.setFrameOrigin(NSPoint(x: savedX, y: savedY))
            }
        }

        // Auto-save position on move
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: w, queue: .main) { _ in
            let f = w.frame
            UserDefaults.standard.set(Double(f.origin.x), forKey: "widget_x")
            UserDefaults.standard.set(Double(f.origin.y), forKey: "widget_y")
            UserDefaults.standard.set(true, forKey: "widget_position_saved")
        }
    }
}

/// Hooks into the SwiftUI view lifecycle to configure the NSWindow.
struct WindowConfigurer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            if !w.styleMask.contains(.borderless) {
                (NSApplication.shared.delegate as? AppDelegate)?.applicationDidFinishLaunching(
                    Notification(name: NSApplication.didFinishLaunchingNotification)
                )
            }
        }
        return v
    }
    func updateNSView(_: NSView, context: Context) {}
}
