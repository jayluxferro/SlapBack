import AppKit
import SwiftUI

/// Centralized window management. Handles minimized windows, resizable frames, and safe close cleanup.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()
    private var windows: [String: NSWindow] = [:]

    func open(
        id: String,
        title: String,
        width: CGFloat,
        height: CGFloat,
        resizable: Bool = false,
        minSize: NSSize? = nil,
        content: @escaping () -> NSView
    ) {
        if let existing = windows[id] {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        var styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable {
            styleMask.insert(.resizable)
        }

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        w.title = title
        w.center()
        w.animationBehavior = .none
        if let minSize {
            w.minSize = minSize
        } else if resizable {
            w.minSize = NSSize(width: width * 0.85, height: height * 0.85)
        }
        w.delegate = self
        w.contentView = content()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        windows[id] = w
    }

    func openSwiftUI<V: View>(
        id: String,
        title: String,
        width: CGFloat,
        height: CGFloat,
        resizable: Bool = false,
        minSize: NSSize? = nil,
        view: V
    ) {
        open(id: id, title: title, width: width, height: height, resizable: resizable, minSize: minSize) {
            NSHostingView(rootView: view)
        }
    }

    func close(id: String) {
        guard let w = windows[id] else { return }
        w.orderOut(nil)
        w.contentView = nil
        windows.removeValue(forKey: id)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        sender.contentView = nil
        windows = windows.filter { $0.value !== sender }
        return false
    }
}
