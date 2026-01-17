# Text Editor - Claude Development Notes

A lightweight, native macOS Markdown viewer and text editor. Designed to replace TextEdit for viewing `.md`, `.txt`, `.env`, and other text files.

## Project Structure

```
TextEditor/
├── TextEditor.xcodeproj/          # Xcode project file
├── TextEditor/
│   ├── TextEditorApp.swift        # App entry point, window/tab management, menu commands
│   ├── ContentView.swift          # Main UI: DocumentWindow, WelcomeView, EditorView, MarkdownView
│   ├── TextEditorDocument.swift   # FileDocument type (kept for reference, not actively used)
│   ├── MarkdownRenderer.swift     # Converts Markdown to NSAttributedString
│   ├── Info.plist                 # File type associations (UTI declarations)
│   └── Assets.xcassets/           # App icons and colors
├── test.md                        # Sample markdown file for testing
└── test.env                       # Sample env file for testing
```

## Architecture Decisions

### Why We Abandoned `DocumentGroup`

SwiftUI's `DocumentGroup` is Apple's recommended way to build document-based apps. However, it has a **critical limitation on macOS**: it always shows an Open File panel on launch.

**What we wanted:** App launches with a blank document (like TextEdit)
**What DocumentGroup does:** App launches with "Open File" dialog

We investigated:
- `NSApplicationDelegate` methods (`applicationShouldOpenUntitledFile`, `applicationOpenUntitledFile`) - **ignored by DocumentGroup**
- Info.plist keys - **none exist for this**
- WWDC sessions - iOS 18 got `DocumentGroupLaunchScene`, but **macOS did not**

Apple Developer Forums and blog posts confirm this is a known limitation with no official workaround.

**Decision:** Use `WindowGroup` instead and implement file open/save manually.

### Manual File Handling Implementation

Since we're not using `DocumentGroup`, we handle files ourselves:

| Feature | Implementation |
|---------|----------------|
| Open | `.fileImporter()` modifier (wraps `NSOpenPanel`) |
| Save As | `.fileExporter()` modifier (wraps `NSSavePanel`) |
| Save | Direct `String.write(to:)` to existing URL |
| Menu commands | `NotificationCenter` posts from menu → view handles |

This gives us the **exact same native dialogs** as any Apple app, just with control over when they appear.

### Markdown Rendering: Native NSAttributedString vs WKWebView

**First attempt:** WKWebView with HTML/CSS rendering
- Looked great, full CSS control
- **Failed:** Sandbox permissions crashed WebKit processes
- Errors: "Application does not have permission to communicate with network resources"

**Solution:** Native `NSAttributedString` + `NSTextView`
- No external processes
- Automatic dark mode via system colors
- Much lighter weight

### Performance Optimization

Initial markdown renderer was **extremely slow** (multi-second delays).

**Root cause:** Character-by-character processing in `renderInlineFormatting`:
```swift
// BAD - O(n²) behavior
while !current.isEmpty {
    let char = String(current.prefix(1))  // Allocates string
    result.append(NSAttributedString(...)) // Creates attributed string
    current = String(current.dropFirst(1)) // O(n) copy!
}
```

**Fix:** Batch regular text, only process special characters individually:
```swift
// GOOD - O(n) behavior
if !specialChars.contains(char) {
    // Scan ahead to next special char, emit whole chunk at once
    let startIndex = index
    while index < text.endIndex && !specialChars.contains(text[index]) {
        index = text.index(after: index)
    }
    let chunk = String(text[startIndex..<index])
    result.append(NSAttributedString(string: chunk, attributes: ...))
}
```

Result: Rendering is now instant.

## Gotchas & Learnings

### 1. Security-Scoped Resources (Sandboxing)

When using `.fileImporter()` in a sandboxed app, you **must** explicitly access the URL:

```swift
let didStartAccessing = url.startAccessingSecurityScopedResource()
defer {
    if didStartAccessing {
        url.stopAccessingSecurityScopedResource()
    }
}
// Now you can read/write the file
```

Without this, you get: `Error Domain=NSCocoaErrorDomain Code=257 "couldn't be opened because you don't have permission"`

### 2. SwiftUI Window Creation for Tabs

`NSApp.keyWindow` returns `SwiftUI.AppKitWindow`, which is a wrapper that **doesn't implement `newWindowForTab:`**.

**What doesn't work:**
```swift
NSApp.keyWindow?.newWindowForTab(nil) // Crashes!
```

**What works:**
```swift
let newWindow = createDocumentWindow() // Create NSWindow manually
window.addTabbedWindow(newWindow, ordered: .above)
newWindow.makeKeyAndOrderFront(nil)
```

### 3. Menu Commands → View Communication

SwiftUI's `CommandGroup` can't directly call view methods. Two solutions:

**NotificationCenter** (for actions that should affect all windows, like Open/Save):
```swift
// In App
Button("Save") {
    NotificationCenter.default.post(name: .saveDocument, object: nil)
}

// In View
.onReceive(NotificationCenter.default.publisher(for: .saveDocument)) { _ in
    save()
}
```

**FocusedBinding** (for per-window state like toggle edit mode):
```swift
// In App
@FocusedBinding(\.isEditing) var isEditing
Button("Toggle Edit") { isEditing?.toggle() }

// In View
.focusedSceneValue(\.isEditing, $isEditing)
```

See Gotcha #6 for why `@FocusedBinding` is essential for per-window state.

### 4. Window State Restoration

macOS saves window state between launches. This can interfere with custom launch behavior.

```swift
// Disable in AppDelegate
UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
```

Note: This didn't fully solve our DocumentGroup issues (see "Why We Abandoned DocumentGroup" above).

### 5. String.Index Performance

Swift String indexing is O(1) but **creating substrings is O(n)**:
```swift
String(text.dropFirst(1)) // Creates NEW string, copies everything
```

Instead, use `String.Index` directly and only create strings when emitting output.

### 6. [2026-01] @FocusedBinding vs NotificationCenter for Per-Window State

**Problem:** Toggle edit mode (Cmd+E) was toggling ALL windows simultaneously.

**Root cause:** `NotificationCenter.default.post()` broadcasts globally. Every window receives the notification and toggles its state.

**What didn't work:**
```swift
// In App - broadcasts to ALL windows
Button("Toggle Edit") {
    NotificationCenter.default.post(name: .toggleEditMode, object: nil)
}
```

**Solution:** Use `@FocusedBinding` which targets only the focused window:
```swift
// In App
@FocusedBinding(\.isEditing) var isEditing
Button("Toggle Edit") { isEditing?.toggle() }

// In View - exposes binding to focused value system
.focusedSceneValue(\.isEditing, $isEditing)
```

**Key insight:** SwiftUI's focused value system automatically routes to the correct window. `@FocusedBinding` provides a two-way binding to the focused window's state, while NotificationCenter has no concept of "which window."

**When to use each:**
- **NotificationCenter**: Actions that should broadcast to all windows (rare), or when you need to pass data in the notification
- **@FocusedBinding**: Per-window state changes (toggle mode, settings that are window-specific)
- **@FocusedValue**: Per-window actions (like `OpenDocumentAction` - read-only access to a window's capability)

## File Type Support

Registered in `Info.plist` under `CFBundleDocumentTypes` and `UTImportedTypeDeclarations`:

- Markdown: `.md`, `.markdown`, `.mdown`, `.mkdn`
- Plain text: `.txt`
- Config files: `.env`, `.cfg`, `.conf`, `.ini`, `.toml`, `.yaml`, `.yml`
- Scripts: `.sh`, `.zsh`, `.bash`, `.fish`
- Other: `.json`, `.log`

## Keyboard Shortcuts

| Shortcut | Action |
|----------|--------|
| Cmd+N | New Window |
| Cmd+T | New Tab |
| Cmd+O | Open File |
| Cmd+S | Save |
| Cmd+Shift+S | Save As |
| Cmd+E | Toggle Edit/View Mode |

## Future Improvements

- Syntax highlighting for code blocks
- Recent files menu
- Drag-and-drop file opening
- Print support
- Find/replace (Cmd+F)
