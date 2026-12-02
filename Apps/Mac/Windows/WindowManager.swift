import AppKit
import SwiftUI

/// The windows of Locky for Mac (pairing assistant, password update, About and its hidden video),
/// created on demand.
///
/// Locky is a menu bar app with a native status menu (AppKit), so its windows are AppKit windows
/// hosting SwiftUI views.
@MainActor
final class WindowManager: NSObject {
    enum Kind {
        case pairing
        case password
        case animation
        case releaseNotes
        case about
        /// The video of the first Locky, opened from About.
        case story
        /// The measurements of the waves around.
        case waves
    }

    private let model: MacAppModel
    private var windows: [Kind: NSWindow] = [:]

    init(model: MacAppModel) {
        self.model = model
        super.init()
    }

    /// Shows a window in front of everything, the other apps included, and gives it the keyboard.
    /// It is an ordinary window: it goes behind whatever the user brings forward afterwards.
    func show(_ kind: Kind) {
        present(kind, takesKeyboard: true)
    }

    /// Shows a window nobody asked for on this Mac (a measurement of the waves started on the
    /// iPhone): in front of the other apps too, and of the other windows of Locky, without taking
    /// the keyboard from the app in use.
    func showUnasked(_ kind: Kind) {
        present(kind, takesKeyboard: false)
    }

    /// Puts a window back in front if it is open, and only then (the setup, once the permission it
    /// waited for is granted in System Settings, which came in front of it).
    func bringBack(_ kind: Kind) {
        guard windows[kind] != nil else { return }
        show(kind)
    }

    private func present(_ kind: Kind, takesKeyboard: Bool) {
        let window: NSWindow = windows[kind] ?? makeWindow(kind)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        // The one Locky comes forward with, whenever it does: over its other windows.
        window.makeKeyAndOrderFront(nil)
        if takesKeyboard {
            NSApp.activate()
        }
        // macOS lets an app come forward by itself only while it is the one in use, which a menu
        // bar app rarely is (opened at login, woken by the iPhone): the window is put in front of
        // the other apps anyway.
        window.orderFrontRegardless()
    }

    private func makeWindow(_ kind: Kind) -> NSWindow {
        let close: CloseWindowAction = .init { [weak self] in self?.close(kind) }
        let controller: NSViewController
        let window: NSWindow
        switch kind {
        case .pairing:
            controller = NSHostingController(
                rootView: PairingWindowView()
                    .environment(model)
                    .environment(\.closeWindow, close)
            )
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.title = "Locky"
        case .password:
            controller = NSHostingController(
                rootView: UpdatePasswordView()
                    .environment(model)
                    .environment(\.closeWindow, close)
            )
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "Update session password")
        case .animation:
            controller = NSHostingController(
                rootView: AnimationSettingsView()
                    .environment(model)
                    .environment(\.closeWindow, close)
            )
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "Lock animation")
        case .releaseNotes:
            controller = NSHostingController(
                rootView: ReleaseNotesView()
                    .environment(\.closeWindow, close)
            )
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "Release notes")
        case .about:
            controller = NSHostingController(
                rootView: AboutWindowView(
                    openReleaseNotes: { [weak self] in self?.show(.releaseNotes) },
                    openStory: { [weak self] in
                        self?.close(.about)
                        self?.show(.story)
                    }
                )
            )
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.title = String(localized: "About Locky")
        case .waves:
            controller = NSHostingController(rootView: WavesWindowView().environment(model))
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.title = String(localized: "Waves around")
            window.setContentSize(NSSize(width: 980, height: 720))
        case .story:
            controller = NSHostingController(rootView: StoryWindowView())
            window = .init(contentViewController: controller)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "Locky"
        }
        window.isReleasedWhenClosed = false
        window.delegate = self
        // Ordinary windows all: in front when they open (`present`), never stuck there.
        window.level = .normal
        switch kind {
        case .waves:
            // Comes to the Space in use when a measurement starts, rather than staying on the one
            // it was left on.
            window.collectionBehavior = [.moveToActiveSpace]
        case .about, .story:
            break
        case .pairing, .password, .animation, .releaseNotes:
            // Come to the Space in use too, a full screen app included.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        }
        window.hidesOnDeactivate = false
        window.center()
        windows[kind] = window
        return window
    }

    func close(_ kind: Kind) {
        windows[kind]?.close()
    }
}

extension WindowManager: NSWindowDelegate {
    /// The setup window stays open until the mandatory first try succeeded.
    nonisolated func windowShouldClose(_ sender: NSWindow) -> Bool {
        MainActor.assumeIsolated {
            guard windows[.pairing] == sender, model.isSetupPending else { return true }
            NSSound.beep()
            return false
        }
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        let closing: NSWindow? = notification.object as? NSWindow
        MainActor.assumeIsolated {
            guard let closing else { return }
            for (kind, window) in windows where window == closing {
                windows[kind] = nil
                if kind == .pairing {
                    model.setupWindowDidClose()
                }
            }
        }
    }
}
