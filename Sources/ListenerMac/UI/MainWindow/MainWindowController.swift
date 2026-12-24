import AppKit
import ListenerCore
import SwiftUI

/// Listener's main window: past calls, call types, the dictionary and settings. Unlike
/// the floating window it is an ordinary window that takes the keyboard, so while it is
/// open Listener is an ordinary app too, in the Dock and the app switcher, unless
/// settings.json's window.showDockIcon says never.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private static let frameName = "MainWindow"
    private static let defaultSize = NSSize(width: 1200, height: 760)

    let model: MainWindowModel
    let window: NSWindow
    private var focusReturn: Task<Void, Never>?

    init(model: MainWindowModel) {
        self.model = model
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        super.init()
        window.title = "Listener"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty unified toolbar makes the title bar as tall as the window's own bars,
        // with the window buttons centred in it.
        window.toolbar = NSToolbar(identifier: "MainWindow")
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(Theme.frame)
        // SwiftUI sets the window's smallest size, from this frame alone: a frame with a
        // largest size as well leaves out what the page on screen would like.
        let host = NSHostingView(
            rootView: MainWindowView(model: model)
                .frame(minWidth: 980, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity))
        host.safeAreaRegions = []
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.delegate = self
        if !window.setFrameUsingName(Self.frameName) {
            window.center()
        }
        window.setFrameAutosaveName(Self.frameName)
    }

    func show(_ section: MainWindowModel.Section? = nil) {
        if let section {
            model.section = section
        }
        model.windowWillShow()
        let opening = !window.isVisible
        NSApp.setInDock(dockIcon.isShown(mainWindowOpen: true))
        bringToFront()
        // SwiftUI puts the cursor in the first text field it finds, which would make a
        // search field look in use. Nothing is focused until something is clicked.
        if opening {
            DispatchQueue.main.async { [window] in
                window.makeFirstResponder(nil)
            }
        }
    }

    /// The setting is changed from this window. When Listener leaves the Dock, macOS hands
    /// the keyboard to another app within a moment, so the window takes it back then.
    func dockIconChanged() {
        let wasInDock = NSApp.activationPolicy() == .regular
        NSApp.setInDock(dockIcon.isShown(mainWindowOpen: window.isVisible))
        guard window.isVisible, NSApp.isActive, wasInDock, NSApp.activationPolicy() == .accessory else {
            return
        }
        focusReturn?.cancel()
        focusReturn = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else {
                    return
                }
                if !NSApp.isActive {
                    self.bringToFront()
                    return
                }
            }
        }
    }

    /// A shortcut is recorded only while the keys come here. The hotkeys are off meanwhile.
    func windowDidResignKey(_ notification: Notification) {
        model.settings.stopRecording()
    }

    func windowWillClose(_ notification: Notification) {
        focusReturn?.cancel()
        model.windowDidClose()
        NSApp.setInDock(dockIcon.isShown(mainWindowOpen: false))
    }

    private var dockIcon: DockIcon { model.store.settings.window.showDockIcon }

    /// A plain `activate()` is refused while another app has the keyboard, and the window
    /// would open behind that app's. The keyboard has to be asked for from that app.
    private func bringToFront() {
        window.makeKeyAndOrderFront(nil)
        if let front = NSWorkspace.shared.frontmostApplication, front != .current {
            NSRunningApplication.current.activate(from: front, options: [])
        } else {
            NSApp.activate()
        }
    }
}

extension NSApplication {
    /// In the Dock and the app switcher, or in neither. The menu bar icon stays either way.
    func setInDock(_ inDock: Bool) {
        let policy: ActivationPolicy = inDock ? .regular : .accessory
        if activationPolicy() != policy {
            setActivationPolicy(policy)
        }
    }
}
