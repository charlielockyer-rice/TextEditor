//
//  TextEditorApp.swift
//  Text Editor
//
//  Created by Charlie Lockyer on 1/17/26.
//

import SwiftUI

@main
struct TextEditorApp: App {
    // IMPORTANT: Uses @FocusedBinding (not NotificationCenter) for per-window state.
    // NotificationCenter broadcasts globally, causing ALL windows to toggle simultaneously.
    // @FocusedBinding routes to only the focused window via SwiftUI's focused value system.
    // See CLAUDE.md "Gotcha #6" for full explanation.
    @FocusedBinding(\.isEditing) var isEditing

    var body: some Scene {
        WindowGroup {
            DocumentWindow()
        }
        .defaultSize(width: 800, height: 800)
        .commands {
            // File menu: New, Open
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    openNewWindow()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Tab") {
                    openNewTab()
                }
                .keyboardShortcut("t", modifiers: .command)

                Divider()

                // Uses NotificationCenter because Open/Save affect the window's document,
                // and it's acceptable for multiple windows to show their own Open panel.
                Button("Open...") {
                    NotificationCenter.default.post(name: .openDocument, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            // File menu: Save, Save As, Close
            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    NotificationCenter.default.post(name: .saveDocument, object: nil)
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("Save As...") {
                    NotificationCenter.default.post(name: .saveDocumentAs, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Divider()

                Button("Close") {
                    NSApp.keyWindow?.close()
                }
                .keyboardShortcut("w", modifiers: .command)
            }

            // View menu: Toggle Edit/View mode
            CommandGroup(after: .toolbar) {
                // Uses @FocusedBinding to toggle ONLY the focused window's edit state.
                // Optional chaining (isEditing?.toggle()) safely handles nil when no window is focused.
                Button(isEditing == true ? "Switch to Viewer" : "Switch to Editor") {
                    isEditing?.toggle()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(isEditing == nil)
            }
        }
    }
}

/// Opens a new window by launching the app without creating a new instance.
/// This reuses the existing app process and creates a new WindowGroup scene.
func openNewWindow() {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Bundle.main.bundleIdentifier!) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

/// Opens a new tab in the current window.
/// NOTE: NSApp.keyWindow returns SwiftUI.AppKitWindow which doesn't implement newWindowForTab:,
/// so we must manually create an NSWindow and use addTabbedWindow. See CLAUDE.md "Gotcha #2".
func openNewTab() {
    if let window = NSApp.keyWindow {
        window.tabbingMode = .preferred
        let newWindow = createDocumentWindow()
        window.addTabbedWindow(newWindow, ordered: .above)
        newWindow.makeKeyAndOrderFront(nil)
    }
}

/// Creates a standalone NSWindow hosting a DocumentWindow SwiftUI view.
/// Used for tab creation where we need direct NSWindow access.
func createDocumentWindow() -> NSWindow {
    let contentView = DocumentWindow()
    let hostingController = NSHostingController(rootView: contentView)
    let window = NSWindow(contentViewController: hostingController)
    window.setContentSize(NSSize(width: 800, height: 800))
    window.title = "Untitled"
    window.tabbingMode = .automatic
    return window
}

// MARK: - Notification Names

/// Notification names for menu → view communication.
/// Used for commands where NotificationCenter broadcast behavior is acceptable (file operations).
/// For per-window state changes, use @FocusedBinding instead. See CLAUDE.md "Gotcha #6".
extension Notification.Name {
    static let openDocument = Notification.Name("openDocument")
    static let saveDocument = Notification.Name("saveDocument")
    static let saveDocumentAs = Notification.Name("saveDocumentAs")
}
